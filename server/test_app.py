import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

from fastapi.testclient import TestClient

from app import create_app, handle_message
from relay import DEVICE, Relay, TOPIC


class RelayApiTest(unittest.TestCase):
    def test_registration_survives_restart_and_requires_presence(self):
        body = {"id": "hall-light", "name": "  Свет в прихожей  "}
        with TemporaryDirectory() as directory:
            path = Path(directory) / "devices.json"
            with TestClient(create_app(publisher=lambda command: True, registry_path=path)) as client:
                created = client.post("/devices", json=body)
                self.assertEqual(created.status_code, 201)
                self.assertEqual(created.json()["name"], "Свет в прихожей")
                self.assertFalse(created.json()["online"])
                self.assertEqual(client.post("/devices", json=body).status_code, 409)
                self.assertEqual(client.post("/devices", json={**body, "id": "a/+"}).status_code, 422)
                self.assertEqual(client.post("/devices/hall-light/commands", json={"state": True}).status_code, 503)
            with TestClient(create_app(publisher=lambda command: True, registry_path=path)) as client:
                self.assertEqual([device["id"] for device in client.get("/devices").json()], [DEVICE, "hall-light"])

    def setUp(self):
        self.time = 0
        self.relay = Relay(lambda: self.time)
        self.accept = True
        self.sent = []

        def publish(command):
            self.sent.append(command)
            return self.accept

        self.client = TestClient(create_app(self.relay, publish))
        self.client.__enter__()
        self.addCleanup(self.client.__exit__, None, None, None)
        self.relay.heartbeat(False, "first-boot")

    def start(self):
        response = self.client.post(f"/devices/{DEVICE}/commands", json={"state": True})
        self.assertEqual(response.status_code, 202)
        self.assertEqual(response.json()["status"], "pending")
        return response.json()["id"]

    def device(self):
        return self.client.get("/devices").json()[0]

    def status(self, cid):
        return self.client.get(f"/commands/{cid}").json()["status"]

    def message(self, cid, state=True, device=DEVICE, retain=False):
        payload = json.dumps({"device_id": device, "command_id": cid, "state": state})
        handle_message(self.relay, SimpleNamespace(
            topic=f"{TOPIC}/report", payload=payload.encode(), retain=retain))

    def test_only_matching_live_report_completes_command(self):
        cid = self.start()
        self.message("other")
        self.message(cid, device="other")
        self.message(cid, retain=True)
        self.relay.heartbeat(True, "first-boot")
        self.assertEqual(self.device()["pending_command_id"], cid)
        self.assertFalse(self.device()["state"])
        self.time = 3
        self.message(cid)
        self.assertEqual(self.status(cid), "succeeded")
        self.assertTrue(self.device()["state"])

    def test_timeout_and_late_report(self):
        cid = self.start()
        self.time = 5.01
        self.assertEqual(self.status(cid), "timed_out")
        self.assertFalse(self.device()["state"])
        self.message(cid)
        self.assertEqual(self.status(cid), "timed_out")
        self.assertTrue(self.device()["state"])
        self.relay.heartbeat(False, "second-boot")
        self.message(cid)
        self.assertFalse(self.device()["state"])

    def test_mismatch_and_restart(self):
        cid = self.start()
        self.message(cid, state=False)
        self.assertEqual(self.status(cid), "failed")
        cid = self.start()
        self.message(cid)
        self.relay.heartbeat(False, "second-boot")
        self.assertFalse(self.device()["state"])

    def test_exclusion_and_offline(self):
        self.start()
        post = lambda: self.client.post(f"/devices/{DEVICE}/commands", json={"state": False})
        self.assertEqual(post().status_code, 409)
        self.assertEqual(len(self.sent), 1)
        self.time = 30
        self.assertFalse(self.device()["online"])
        self.assertEqual(post().status_code, 503)

    def test_publish_failure_validation_and_absent_ids(self):
        self.accept = False
        self.assertEqual(self.client.post(f"/devices/{DEVICE}/commands", json={"state": True}).status_code, 503)
        self.assertIsNone(self.device()["pending_command_id"])
        self.assertEqual(self.client.post(f"/devices/{DEVICE}/commands", json={"state": "true"}).status_code, 422)
        self.assertEqual(self.client.post("/devices/missing/commands", json={"state": True}).status_code, 404)
        self.assertEqual(self.client.get("/commands/missing").status_code, 404)


if __name__ == "__main__":
    unittest.main()
