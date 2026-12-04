"""Single-process relay controller. MQTT and HTTP share this state under one lock."""
from dataclasses import dataclass
import logging
from threading import RLock
from time import monotonic
from typing import Literal
from uuid import uuid4

DEVICE = "light-1"
TOPIC = f"home/{DEVICE}"
TIMEOUT = 5
PRESENCE_TTL = 30
Status = Literal["pending", "succeeded", "failed", "timed_out"]
logger = logging.getLogger("uvicorn.error")


@dataclass
class Command:
    id: str
    requested: bool
    sent_at: float
    boot_id: str
    status: Status = "pending"

    def summary(self):
        return {"id": self.id, "status": self.status}


class Unavailable(Exception):
    pass


class Busy(Exception):
    pass


class Relay:
    def __init__(self, clock=monotonic, *, device_id=DEVICE, name="Свет в комнате"):
        self.lock = RLock()
        self.clock = clock
        self.id = device_id
        self.name = name
        self.last_seen = None
        self.state = False
        self.boot_id = None
        self.pending_id = None
        self.commands = {}

    def heartbeat(self, state, boot_id):
        with self.lock:
            if self.boot_id != boot_id:
                if self.pending_id:
                    self._finish(self.commands[self.pending_id], "failed")
                self.state = state
                self.boot_id = boot_id
            self.last_seen = self.clock()

    def disconnected(self):
        with self.lock:
            self.last_seen = None

    def _online(self):
        return self.last_seen is not None and self.clock() - self.last_seen < PRESENCE_TTL

    def _finish(self, command, status):
        command.status = status
        self.pending_id = None
        logger.info("device=%s command=%s status=%s", self.id, command.id, status)

    def tick(self):
        with self.lock:
            if self.pending_id:
                cmd = self.commands[self.pending_id]
                if self.clock() - cmd.sent_at > TIMEOUT:
                    self._finish(cmd, "timed_out")

    def device(self):
        with self.lock:
            self.tick()
            return {"id": self.id, "name": self.name, "online": self._online(),
                    "state": self.state, "pending_command_id": self.pending_id}

    def submit(self, state, publish):
        with self.lock:
            self.tick()
            if not self._online():
                raise Unavailable("Устройство офлайн")
            if self.pending_id:
                raise Busy("Устройство ожидает подтверждения предыдущей команды")
            cmd = Command(uuid4().hex, state, self.clock(), self.boot_id)
            if not publish(cmd):
                raise Unavailable("Брокер MQTT недоступен")
            self.commands[cmd.id] = cmd
            self.pending_id = cmd.id
            if len(self.commands) > 1024:
                del self.commands[next(iter(self.commands))]
            logger.info("device=%s command=%s status=pending", self.id, cmd.id)
            return cmd.summary()

    def command(self, command_id):
        with self.lock:
            self.tick()
            cmd = self.commands.get(command_id)
            return cmd.summary() if cmd else None

    def report(self, command_id, state):
        with self.lock:
            self.tick()
            cmd = self.commands.get(command_id)
            if cmd is None or cmd.boot_id != self.boot_id:
                return
            if cmd.status == "pending":
                if not self._online():
                    return
                self.state = state
                self._finish(cmd, "succeeded" if state == cmd.requested else "failed")
            elif cmd.status == "timed_out" and command_id == next(reversed(self.commands)):
                self.state = state
