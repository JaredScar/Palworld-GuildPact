#!/usr/bin/env python3
"""
GuildPact RCON Bridge
Watches UE4SS.log for [MSG] lines from the GuildPact mod and forwards
them to all players in-game via Palworld's RCON Broadcast command.

Requirements : Python 3.7+  (no external libraries)
Usage        : python bridge.py
               — or double-click start.bat
"""

import configparser
import os
import re
import socket
import struct
import sys
import time
from pathlib import Path

# ── RCON client (Source Engine / Palworld protocol) ──────────────────────────

class RconError(Exception):
    pass


class RconClient:
    TYPE_AUTH    = 3
    TYPE_COMMAND = 2

    def __init__(self, host: str, port: int, password: str):
        self.host     = host
        self.port     = int(port)
        self.password = password
        self._sock    = None
        self._req_id  = 1

    # ── packet helpers ────────────────────────────────────────────────────────

    def _pack(self, req_id: int, ptype: int, body: str) -> bytes:
        payload = body.encode("utf-8") + b"\x00\x00"
        size    = 4 + 4 + len(payload)
        return struct.pack("<iii", size, req_id, ptype) + payload

    def _recv_n(self, n: int) -> bytes:
        # Guard against malformed/malicious packets claiming huge sizes.
        # Largest legitimate RCON response is well under 4 KB.
        if n > 4096:
            raise RconError(f"Packet size {n} exceeds 4096-byte safety limit")
        buf = b""
        while len(buf) < n:
            chunk = self._sock.recv(n - len(buf))
            if not chunk:
                raise RconError("Connection closed by server")
            buf += chunk
        return buf

    def _recv_packet(self):
        size   = struct.unpack("<i", self._recv_n(4))[0]
        data   = self._recv_n(size)
        req_id = struct.unpack("<i", data[0:4])[0]
        ptype  = struct.unpack("<i", data[4:8])[0]
        body   = data[8:-2].decode("utf-8", errors="replace")
        return req_id, ptype, body

    # ── connection lifecycle ──────────────────────────────────────────────────

    def connect(self) -> "RconClient":
        self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._sock.settimeout(10)
        self._sock.connect((self.host, self.port))

        req_id = self._req_id
        self._req_id += 1
        self._sock.sendall(self._pack(req_id, self.TYPE_AUTH, self.password))

        # Palworld sends two response packets on auth
        for _ in range(2):
            rid, _, _ = self._recv_packet()
            if rid == -1:
                self.close()
                raise RconError(
                    "RCON auth failed — check AdminPassword in PalWorldSettings.ini "
                    "and make sure RCONEnabled=True"
                )

        self._sock.settimeout(5)
        return self

    def close(self):
        if self._sock:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None

    # ── command ───────────────────────────────────────────────────────────────

    def run(self, command: str) -> str:
        req_id = self._req_id
        self._req_id += 1
        self._sock.sendall(self._pack(req_id, self.TYPE_COMMAND, command))
        _, _, body = self._recv_packet()
        return body


# ── Log tailer ────────────────────────────────────────────────────────────────
#
# Reads new lines appended to UE4SS.log in real time.
# Handles server restarts: if the file shrinks (log was recreated), it
# reopens and starts from the new end so history is not replayed.

MSG_RE = re.compile(r"\[GuildPact\] \[MSG\] (.+)")


def tail(log_path: str):
    """Yield GuildPact [MSG] text indefinitely, surviving server restarts."""
    path = Path(log_path)
    print(f"[Bridge] Watching  : {path}")

    fh       = None
    last_pos = 0

    while True:
        if not path.exists():
            if fh:
                fh.close()
                fh = None
            time.sleep(2)
            continue

        try:
            current_size = path.stat().st_size
        except OSError:
            time.sleep(1)
            continue

        # File was truncated or recreated — reopen
        if fh is not None and current_size < last_pos:
            fh.close()
            fh       = None
            last_pos = 0

        if fh is None:
            try:
                fh = open(path, "r", encoding="utf-8", errors="replace")
                fh.seek(0, 2)          # Jump to end — skip existing content
                last_pos = fh.tell()
                print("[Bridge] Log opened.")
            except OSError as e:
                print(f"[Bridge] Cannot open log: {e}")
                time.sleep(2)
                continue

        line = fh.readline()
        if line:
            last_pos = fh.tell()
            m = MSG_RE.search(line)
            if m:
                yield m.group(1).strip()
        else:
            time.sleep(0.2)


# ── Main ──────────────────────────────────────────────────────────────────────

def load_config() -> configparser.ConfigParser:
    cfg_path = Path(__file__).parent / "config.ini"
    if not cfg_path.exists():
        example = cfg_path.parent / "config.ini.example"
        print(f"[Bridge] ERROR: config.ini not found.")
        print(f"[Bridge] Copy {example.name} → config.ini and fill in your settings.")
        sys.exit(1)
    cfg = configparser.ConfigParser()
    cfg.read(cfg_path, encoding="utf-8")
    return cfg


def main():
    cfg = load_config()

    host          = cfg.get  ("rcon",   "host",            fallback="127.0.0.1")
    port          = cfg.getint("rcon",  "port",            fallback=25575)
    password      = cfg.get  ("rcon",   "password",        fallback="")
    log_path      = cfg.get  ("paths",  "ue4ss_log",
                               fallback=r"C:\palworld\Pal\Binaries\Win64\UE4SS.log")
    retry_delay   = cfg.getfloat("bridge", "reconnect_delay", fallback=5.0)

    if not password:
        print("[Bridge] ERROR: RCON password is empty. Edit config.ini.")
        sys.exit(1)

    print("=" * 60)
    print(" GuildPact RCON Bridge")
    print("=" * 60)
    print(f"[Bridge] RCON target: {host}:{port}")
    print("[Bridge] Waiting for [MSG] lines in UE4SS.log ...")
    print("[Bridge] Press Ctrl+C to stop.\n")

    rcon: RconClient = None

    for msg in tail(log_path):
        print(f"[Bridge] >> {msg}")

        for attempt in range(1, 4):
            try:
                if rcon is None:
                    rcon = RconClient(host, port, password)
                    rcon.connect()
                    print("[Bridge] RCON connected.")

                rcon.run(f"Broadcast {msg.replace(chr(10), ' ').replace(chr(13), ' ')}")
                break

            except RconError as exc:
                print(f"[Bridge] RCON error (attempt {attempt}/3): {exc}")
                if rcon:
                    rcon.close()
                    rcon = None
                if attempt < 3:
                    time.sleep(retry_delay)

            except OSError as exc:
                print(f"[Bridge] Network error (attempt {attempt}/3): {exc}")
                if rcon:
                    rcon.close()
                    rcon = None
                if attempt < 3:
                    time.sleep(retry_delay)
        else:
            print(f"[Bridge] FAILED after 3 attempts — message lost: {msg}")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\n[Bridge] Stopped.")
