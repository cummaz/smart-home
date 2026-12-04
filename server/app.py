import asyncio
from contextlib import asynccontextmanager, suppress
import json
import os
from pathlib import Path
from threading import RLock

from fastapi import FastAPI, HTTPException
import paho.mqtt.client as mqtt
from pydantic import BaseModel, ConfigDict, Field, StrictBool, StringConstraints
from typing import Annotated

from relay import Busy, Relay, Status, Unavailable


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


class RegisterDevice(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: str = Field(pattern=r"^[a-z0-9][a-z0-9_-]{0,31}$")
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=60)]


def handle_message(relay, msg):
    if msg.retain or len(msg.payload) > 2048:
        return
    try:
        data = json.loads(msg.payload)
    except (ValueError, UnicodeError, RecursionError):
        return
    if (not isinstance(data, dict) or data.get("device_id") != relay.id
            or type(data.get("state")) is not bool):
        return
    if msg.topic == f"home/{relay.id}/presence" and isinstance(data.get("boot_id"), str):
        relay.heartbeat(data["state"], data["boot_id"])
    elif msg.topic == f"home/{relay.id}/report" and isinstance(data.get("command_id"), str):
        relay.report(data["command_id"], data["state"])


def create_app(relay=None, publisher=None, registry_path=None):
    relay = relay or Relay()
    relays = {relay.id: relay}
    registry_lock = RLock()
    if registry_path and registry_path.exists():
        for item in json.loads(registry_path.read_text(encoding="utf-8")):
            device = RegisterDevice.model_validate(item)
            if device.id not in relays:
                relays[device.id] = Relay(device_id=device.id, name=device.name)

    def snapshot():
        with registry_lock:
            return list(relays.values())

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    if username := os.getenv("MQTT_USERNAME"):
        client.username_pw_set(username, os.getenv("MQTT_PASSWORD"))
    if os.getenv("MQTT_TLS") == "1":
        client.tls_set()

    def on_connect(client, userdata, flags, reason, properties):
        if not reason.is_failure:
            client.subscribe([("home/+/presence", 0), ("home/+/report", 0)])

    client.on_connect = on_connect
    def on_message(client, userdata, msg):
        parts = msg.topic.split("/")
        if len(parts) != 3:
            return
        with registry_lock:
            target = relays.get(parts[1])
        if target is not None:
            handle_message(target, msg)

    def on_disconnect(*args):
        for device in snapshot():
            device.disconnected()

    client.on_message = on_message
    client.on_disconnect = on_disconnect

    def publish(device_id, cmd):
        payload = {"device_id": device_id, "command_id": cmd.id, "state": cmd.requested}
        return client.publish(f"home/{device_id}/command", json.dumps(payload)).rc == mqtt.MQTT_ERR_SUCCESS

    async def watch_timeouts():
        while True:
            await asyncio.sleep(0.1)
            for device in snapshot():
                device.tick()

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
        return [device.device() for device in snapshot()]

    @api.post("/devices", response_model=DeviceView, status_code=201)
    def register_device(request: RegisterDevice):
        with registry_lock:
            if request.id in relays:
                raise HTTPException(409, "Устройство с таким ID уже добавлено")
            device = Relay(device_id=request.id, name=request.name)
            if registry_path is not None:
                entries = [
                    {"id": item.id, "name": item.name}
                    for item in (*relays.values(), device) if item is not relay
                ]
                registry_path.parent.mkdir(parents=True, exist_ok=True)
                temporary = registry_path.with_suffix(".tmp")
                temporary.write_text(json.dumps(entries, ensure_ascii=False), encoding="utf-8")
                temporary.replace(registry_path)
            relays[device.id] = device
            return device.device()

    @api.post("/devices/{device_id}/commands", response_model=CommandView, status_code=202)
    def command(device_id: str, request: SetState):
        with registry_lock:
            device = relays.get(device_id)
        if device is None:
            raise HTTPException(404, "Устройство не найдено")
        try:
            return device.submit(request.state, publisher or (lambda cmd: publish(device_id, cmd)))
        except Busy as exc:
            raise HTTPException(409, str(exc)) from exc
        except Unavailable as exc:
            raise HTTPException(503, str(exc)) from exc

    @api.get("/commands/{command_id}", response_model=CommandView)
    def command_status(command_id: str):
        for device in snapshot():
            result = device.command(command_id)
            if result is not None:
                return result
        raise HTTPException(404, "Команда не найдена")

    return api


app = create_app(registry_path=Path(os.getenv("DEVICE_REGISTRY_PATH", "device-registry.json")))
