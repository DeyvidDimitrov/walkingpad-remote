#!/usr/bin/env python3
"""Read-only miIO status probe for a Mi Home WalkingPad (verified on ksmb.walkingpad.v1).

What it can send, and nothing else:
  1. one miIO hello, unicast to the treadmill, to learn its device id and clock;
  2. the fixed READ requests listed in READ_REQUESTS below.
No method or parameter can be passed on the command line. Every request is
checked by assert_read_only() right before it is encrypted, and packets are
spaced at least MIN_GAP_S apart. There are no set_* methods and no MIoT actions
anywhere in this file, so it cannot start, stop or change the belt.

The token is read from the macOS Keychain (chudo/walkingpad/miio-token, account
miio) and is never printed. Replies are shown with secret-looking fields
(token, ssid, bssid, uid, ...) redacted.

Setup (once):
  python3 -m venv tools/miio/.venv && tools/miio/.venv/bin/pip install pycryptodome
Run:
  tools/miio/.venv/bin/python -I tools/miio/miio_status_probe.py --ip IP [--did DID] [--watch N] [--md FILE]
  (or set WALKINGPAD_IP / WALKINGPAD_DID). With a device ID, a different device at that IP is refused.

Protocol reference: python-miio protocol.py / miioprotocol.py (key = MD5(token),
IV = MD5(key + token), AES-128-CBC with PKCS#7, JSON payload + NUL, checksum =
MD5(header + token + ciphertext)).
"""

import argparse
import hashlib
import json
import os
import random
import socket
import struct
import subprocess
import sys
import time
from datetime import datetime

try:
    from Crypto.Cipher import AES
except ImportError:
    sys.exit(
        "Needs pycryptodome:\n"
        "  python3 -m venv tools/miio/.venv && tools/miio/.venv/bin/pip install pycryptodome"
    )

EXPECTED_DID = None  # set from --did / WALKINGPAD_DID; the hello must then report this device ID
DEFAULT_IP = os.environ.get("WALKINGPAD_IP")
DEFAULT_DID = os.environ.get("WALKINGPAD_DID")
PORT = 54321
KEYCHAIN_SERVICE = "chudo/walkingpad/miio-token"
KEYCHAIN_ACCOUNT = "miio"
MIN_GAP_S = 1.0
TIMEOUT_S = 3.0
RETRIES = 1
MAX_WATCH = 120

STATUS_ALL = ("get_prop", ["all"])

# The complete list of requests this tool can ever send. All are reads.
READ_REQUESTS = [
    ("miIO.info", []),
    STATUS_ALL,  # legacy miIO quick status (python-miio, ksmb.walkingpad.v3)
    ("get_prop", ["power"]),
    ("get_prop", ["mode"]),
    ("get_prop", ["start_speed"]),
    ("get_prop", ["sensitivity"]),
    ("get_prop", ["state"]),
    # MIoT spec ksmb-v1, service 2 "Walking Pad": piid 1..8 are switch, mode,
    # status, speed, distance, time, steps, calories. Reads only, no "value".
    # "did" is only echoed back by the device (python-miio puts the property name there).
    ("get_properties", [{"did": f"p{p}", "siid": 2, "piid": p} for p in range(1, 9)]),
]
READ_METHODS = {"miIO.info", "get_prop", "get_properties"}

SECRET_KEYS = {"token", "ssid", "bssid", "uid", "passwd", "password", "key", "bindkey", "beaconkey"}


class ProbeError(Exception):
    pass


def assert_read_only(method, params):
    """Refuse anything that is not exactly one of READ_REQUESTS."""
    if method not in READ_METHODS:
        raise ProbeError(f"refused: method {method!r} is not a read method")
    if (method, params) not in READ_REQUESTS:
        raise ProbeError(f"refused: {method} {params!r} is not on the read list")
    if method == "get_properties" and any(set(p) != {"did", "siid", "piid"} for p in params):
        raise ProbeError("refused: get_properties item carries more than did/siid/piid")


def md5(data):
    return hashlib.md5(data).digest()  # noqa: S324 (protocol-mandated)


def redact(obj):
    if isinstance(obj, dict):
        return {k: ("<redacted>" if k.lower() in SECRET_KEYS else redact(v)) for k, v in obj.items()}
    if isinstance(obj, list):
        return [redact(v) for v in obj]
    return obj


def token_from_keychain():
    r = subprocess.run(
        ["security", "find-generic-password", "-a", KEYCHAIN_ACCOUNT, "-s", KEYCHAIN_SERVICE, "-w"],
        capture_output=True, text=True,
    )
    if r.returncode != 0:
        raise ProbeError(f"no Keychain item {KEYCHAIN_SERVICE} (account {KEYCHAIN_ACCOUNT})")
    tok = r.stdout.strip()
    if len(tok) != 32 or any(c not in "0123456789abcdefABCDEF" for c in tok):
        raise ProbeError("Keychain token is not 32 hex characters")
    return bytes.fromhex(tok)


class Session:
    def __init__(self, ip, token, guard=None):
        self.guard = guard or assert_read_only
        self.ip = ip
        self.token = token
        self.key = md5(token)
        self.iv = md5(self.key + token)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.settimeout(TIMEOUT_S)
        self.last_send = 0.0
        self.did = None
        self.ts = None
        self.next_id = random.randint(10_000, 60_000)
        self.packets_sent = 0
        self.timeouts = 0

    def _send(self, pkt):
        wait = self.last_send + MIN_GAP_S - time.monotonic()
        if wait > 0:
            time.sleep(wait)
        self.sock.sendto(pkt, (self.ip, PORT))
        self.last_send = time.monotonic()
        self.packets_sent += 1

    def _recv(self):
        data, (src, _) = self.sock.recvfrom(4096)
        if src != self.ip or len(data) < 32 or data[:2] != b"\x21\x31":
            return None
        _magic, length, _unknown, did, ts = struct.unpack(">HHIII", data[:16])
        if length != len(data):
            return None
        return data, did, ts

    def hello(self):
        self._send(bytes.fromhex("21310020" + "ff" * 28))
        deadline = time.monotonic() + TIMEOUT_S
        while time.monotonic() < deadline:
            try:
                got = self._recv()
            except socket.timeout:
                break
            if got and len(got[0]) == 32:
                _, did, ts = got  # bytes 16-31 are ignored, never printed
                if EXPECTED_DID is not None and did != EXPECTED_DID:
                    raise ProbeError(f"{self.ip} is DID {did}, expected {EXPECTED_DID}. Wrong device, stopping.")
                self.did, self.ts = did, ts
                return did, ts
        raise ProbeError("no hello reply")

    def _encrypt(self, plain):
        pad = 16 - len(plain) % 16
        return AES.new(self.key, AES.MODE_CBC, self.iv).encrypt(plain + bytes([pad]) * pad)

    def _decrypt(self, enc):
        p = AES.new(self.key, AES.MODE_CBC, self.iv).decrypt(enc)
        pad = p[-1]
        if not 1 <= pad <= 16 or p[-pad:] != bytes([pad]) * pad:
            raise ProbeError("bad padding in reply")
        return p[:-pad]

    def _request_once(self, method, params):
        self.guard(method, params)
        rid = self.next_id
        self.next_id += 1
        body = json.dumps({"id": rid, "method": method, "params": params}).encode() + b"\x00"
        enc = self._encrypt(body)
        self.ts += 1
        header = struct.pack(">HHIII", 0x2131, 32 + len(enc), 0, self.did, self.ts)
        self._send(header + md5(header + self.token + enc) + enc)
        deadline = time.monotonic() + TIMEOUT_S
        while time.monotonic() < deadline:
            got = self._recv()
            if not got:
                continue
            data, did, ts = got
            if did != self.did or len(data) == 32:
                continue
            if md5(data[:16] + self.token + data[32:]) != data[16:32]:
                raise ProbeError("reply checksum mismatch: wrong token or wrong device")
            self.ts = ts
            payload = json.loads(self._decrypt(data[32:]).rstrip(b"\x00").decode("utf-8", "replace"))
            if payload.get("id") == rid:
                return payload
        raise socket.timeout

    def request(self, method, params):
        for attempt in range(RETRIES + 1):
            try:
                return self._request_once(method, params)
            except socket.timeout:
                self.timeouts += 1
                if attempt == RETRIES:
                    return {"probe_error": f"no reply after {RETRIES + 1} tries"}
        return None


def summarize_all(payload):
    res = payload.get("result")
    if not isinstance(res, list):
        return None
    try:
        return dict(x.split(":", 1) for x in res)
    except (AttributeError, ValueError):
        return None


def main():
    ap = argparse.ArgumentParser(description="Read-only miIO status probe (no motor commands exist in this tool).")
    ap.add_argument("--ip", default=DEFAULT_IP, help="treadmill IP (or WALKINGPAD_IP)")
    ap.add_argument("--did", type=int, default=DEFAULT_DID, help="expected device ID from Mi Home (or WALKINGPAD_DID)")
    ap.add_argument("--watch", type=int, default=0, help=f"then poll get_prop all N times at 1/s (max {MAX_WATCH})")
    ap.add_argument("--md", help="also write a Markdown report to this file")
    args = ap.parse_args()
    if not args.ip:
        sys.exit("--ip is required (or set WALKINGPAD_IP)")
    global EXPECTED_DID
    EXPECTED_DID = int(args.did) if args.did else None
    if not 0 <= args.watch <= MAX_WATCH:
        sys.exit(f"--watch must be 0..{MAX_WATCH}")

    lines = []

    def out(s=""):
        print(s, flush=True)
        lines.append(s)

    out("miIO read-only status probe. This tool has no command that can move the belt.")
    out(f"Started {datetime.now().astimezone().isoformat(timespec='seconds')}, target {args.ip}:{PORT}")
    try:
        s = Session(args.ip, token_from_keychain())
        did, ts = s.hello()
        out(f"hello: DID {did}{' (expected)' if EXPECTED_DID else ''}, device stamp {ts} s")
        out()
        for method, params in READ_REQUESTS:
            payload = s.request(method, params)
            out(f"> {method} {json.dumps(params)}")
            out(f"< {json.dumps(redact(payload), ensure_ascii=False)}")
            if (method, params) == STATUS_ALL and summarize_all(payload):
                out(f"  parsed: {summarize_all(payload)}")
            out()
        for i in range(args.watch):
            payload = s.request(*STATUS_ALL)
            parsed = summarize_all(payload)
            stamp = datetime.now().strftime("%H:%M:%S")
            out(f"[{stamp}] watch {i + 1}/{args.watch}: {parsed if parsed else json.dumps(redact(payload))}")
        out()
        out(f"packets sent {s.packets_sent} (1 hello + reads), timeouts {s.timeouts}")
    except ProbeError as e:
        out(f"STOPPED: {e}")
        rc = 2
    except KeyboardInterrupt:
        out("interrupted")
        rc = 130
    else:
        rc = 0

    if args.md:
        with open(args.md, "w") as f:
            f.write("# miIO read-only probe\n\n```\n" + "\n".join(lines) + "\n```\n")
    return rc


if __name__ == "__main__":
    sys.exit(main())
