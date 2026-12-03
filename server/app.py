import asyncio
from contextlib import asynccontextmanager, suppress
import json
import os

from fastapi import FastAPI, HTTPException
import paho.mqtt.client as mqtt
from pydantic import BaseModel, ConfigDict, StrictBool

from relay import Busy, DEVICE, Relay, Status, TOPIC, Unavailable


class DeviceView(BaseModel):
    id: str
    name: str
    online: bool
    state: bool
    pending_command_id: str | None


class SetState(BaseModel):
    model_config = ConfigDict(extra="forbid")
    state: StrictBool


class CommandView(BaseModel):
    id: str
    status: Status


def handle_message(relay, msg):
    if msg.retain or len(msg.payload) > 2048:
        return
    try:
        data = json.loads(msg.payload)
    except (ValueError, UnicodeError, RecursionError):
        return
    if (not isinstance(data, dict) or data.get("device_id") != DEVICE
            or type(data.get("state")) is not bool):
        return
    if msg.topic == f"{TOPIC}/presence" and isinstance(data.get("boot_id"), str):
        relay.heartbeat(data["state"], data["boot_id"])
    elif msg.topic == f"{TOPIC}/report" and isinstance(data.get("command_id"), str):
        relay.report(data["command_id"], data["state"])


def create_app(relay=None, publisher=None):
    relay = relay or Relay()
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)

    def on_connect(client, userdata, flags, reason, properties):
        if not reason.is_failure:
            client.subscribe([(f"{TOPIC}/presence", 0), (f"{TOPIC}/report", 0)])

    client.on_connect = on_connect
    client.on_message = lambda c, u, msg: handle_message(relay, msg)
    client.on_disconnect = lambda *args: relay.disconnected()

    def publish(cmd):
        payload = {"device_id": DEVICE, "command_id": cmd.id, "state": cmd.requested}
        return client.publish(f"{TOPIC}/command", json.dumps(payload)).rc == mqtt.MQTT_ERR_SUCCESS

    async def watch_timeouts():
        while True:
            await asyncio.sleep(0.1)
            relay.tick()

    @asynccontextmanager
    async def lifespan(app):
        if publisher is None:
            client.connect_async(os.getenv("MQTT_HOST", "localhost"), int(os.getenv("MQTT_PORT", 1883)))
            client.loop_start()
        watcher = asyncio.create_task(watch_timeouts())
        try:
            yield
        finally:
            watcher.cancel()
            with suppress(asyncio.CancelledError):
                await watcher
            if publisher is None:
                client.disconnect()
                await asyncio.to_thread(client.loop_stop)

    api = FastAPI(title="Т41 · Умный дом", lifespan=lifespan)

    @api.get("/devices", response_model=list[DeviceView])
    def devices():
        return [relay.device()]

    @api.post("/devices/{device_id}/commands", response_model=CommandView, status_code=202)
    def command(device_id: str, request: SetState):
        if device_id != DEVICE:
            raise HTTPException(404, "Устройство не найдено")
        try:
            return relay.submit(request.state, publisher or publish)
        except Busy as exc:
            raise HTTPException(409, str(exc)) from exc
        except Unavailable as exc:
            raise HTTPException(503, str(exc)) from exc

    @api.get("/commands/{command_id}", response_model=CommandView)
    def command_status(command_id: str):
        result = relay.command(command_id)
        if result is None:
            raise HTTPException(404, "Команда не найдена")
        return result

    return api


app = create_app()
