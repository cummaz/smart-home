"""MQTT relay for the local demo. The main thread owns simulated relay state."""
import json
import os
from queue import Empty, Queue
from time import monotonic
from uuid import uuid4

import paho.mqtt.client as mqtt

from relay import DEVICE

DELAYS = {"normal": 0.1, "slow": 3.0, "late": 6.0, "silent": 0, "wrong_id": 0.1}


def main():
    device_id = os.getenv("SIM_DEVICE_ID", DEVICE)
    topic = f"home/{device_id}"
    mode = os.getenv("SIM_MODE", "normal")
    if mode not in DELAYS:
        raise SystemExit(f"Unknown SIM_MODE: {mode}")
    delay = float(os.getenv("SIM_DELAY_SECONDS") or DELAYS[mode])
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    events = Queue()
    boot_id = uuid4().hex

    def on_connect(client, userdata, flags, reason, properties):
        if not reason.is_failure:
            client.subscribe(f"{topic}/command")

    def on_message(client, userdata, msg):
        if msg.retain or len(msg.payload) > 2048:
            return
        try:
            data = json.loads(msg.payload)
        except (ValueError, UnicodeError, RecursionError):
            return
        if (isinstance(data, dict) and data.get("device_id") == device_id
                and isinstance(data.get("command_id"), str) and type(data.get("state")) is bool):
            events.put(data)

    client.on_connect = on_connect
    client.on_subscribe = lambda *args: events.put(None)
    client.on_message = on_message
    client.connect_async(os.getenv("MQTT_HOST", "localhost"), int(os.getenv("MQTT_PORT", 1883)))
    client.loop_start()
    state = False
    subscribed = False
    next_heartbeat = 0.0
    reports = []
    try:
        while True:
            try:
                event = events.get(timeout=0.05)
                if event is None:
                    subscribed = True
                    next_heartbeat = 0
                elif mode != "silent":
                    reports.append((monotonic() + delay, event))
            except Empty:
                pass
            now = monotonic()
            while reports and reports[0][0] <= now:
                _, report = reports.pop(0)
                if mode == "wrong_id":
                    report["command_id"] = "foreign-" + report["command_id"]
                    report["state"] = state
                else:
                    state = report["state"]
                client.publish(f"{topic}/report", json.dumps(report))
            if subscribed and now >= next_heartbeat:
                payload = {"device_id": device_id, "boot_id": boot_id, "state": state}
                client.publish(f"{topic}/presence", json.dumps(payload))
                next_heartbeat = now + 2
    finally:
        client.disconnect()
        client.loop_stop()


if __name__ == "__main__":
    main()
