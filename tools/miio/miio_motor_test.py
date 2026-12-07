#!/usr/bin/env python3
"""Controlled motor test for the WalkingPad over miIO (IMPLEMENTATION_PLAN T-2 + T-3, adapted to Wi-Fi).

Commands this file can send, besides the read list in miio_status_probe.py:
    set_power ["on"], set_state ["run"], set_state ["stop"], set_mode [1] (only with --manual)
Nothing else: no set_speed, no other mode, no MIoT actions. The belt runs at the
treadmill's own start speed setting (2.0 km/h when last read).

Every path that has sent "run" ends in STOP, resent until the treadmill
acknowledges it AND reports speed 0. If that does not happen within
STOP_DEADLINE_S, it prints CUT POWER. Ctrl-C and SIGTERM also go through STOP.

Modes:
  --t3            T-2 (STOP on the idle belt) then one START -> ~3 s running -> STOP. Belt must be EMPTY.
  --walk SECONDS  START, report telemetry every 2 s, then STOP after SECONDS (30..1800).
  --stop          STOP until confirmed, nothing else.

Run:  tools/miio/.venv/bin/python -I tools/miio/miio_motor_test.py --t3 --md docs/hardware-logs/t3-run.md
"""

import argparse
import importlib.util
import json
import os
import signal
import socket
import sys
import time
from datetime import datetime

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("miio_status_probe", os.path.join(_here, "miio_status_probe.py"))
P = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(P)

STOP = ("set_state", ["stop"])
RUN = ("set_state", ["run"])
POWER_ON = ("set_power", ["on"])
SET_MANUAL = ("set_mode", [1])  # python-miio v3: 0 auto, 1 manual, 2 off. Sent only with --manual
MOTOR_COMMANDS = [STOP, RUN, POWER_ON, SET_MANUAL]
# Speeds this tool will ever send: 0.5 .. 6.0 km/h in 0.5 steps (MIoT spec ksmb-v1 "Speed Level").
# Anything else is refused here, before a packet exists (app-side cap, never probe the firmware).
ALLOWED_SPEEDS = [x / 2 for x in range(1, 13)]
T5_STEPS = [0.5, 1.0, 1.5, 1.0]
T5B_STEPS = [1.5, 1.0, 1.5]  # second attempt (W-17): wait for a steady start speed, never 0.5
T5LOAD_STEPS = [2.5, 2.0, 1.5]  # with a walker on the belt (W-18: an empty belt stops itself)
SILENCE_S = 15.0       # T-4 (adapted): no packets at all, as if the phone died
CUE_SPEED = 2.5        # T-4: the walker's cue to step off
STEPOFF_WAIT_S = 10.0  # T-4: how long to watch for the self-stop before sending STOP
STEADY_WAIT_S = 10.0
SPEED_SETTLE_S = 6.0
STOP_DEADLINE_S = 15.0
START_WAIT_S = 10.0  # the A1 counts down before the belt moves
T3_RUN_S = 3.0
WALK_MIN, WALK_MAX = 30, 1800


def guard(method, params):
    if (method, params) in MOTOR_COMMANDS:
        return
    if method == "set_speed":
        if (isinstance(params, list) and len(params) == 1 and isinstance(params[0], float)
                and params[0] in ALLOWED_SPEEDS):
            return
        raise P.ProbeError(f"refused: set_speed {params!r} is outside 0.5..6.0 km/h in 0.5 steps")
    P.assert_read_only(method, params)


def _sigterm(_signum, _frame):
    raise KeyboardInterrupt


class Pad:
    def __init__(self, ip, log):
        self.log = log
        self.s = P.Session(ip, P.token_from_keychain(), guard=guard)
        did, ts = self.s.hello()
        log(f"hello: DID {did}, device stamp {ts} s")

    def cmd(self, method, params, tries=2):
        for _ in range(tries):
            try:
                return self.s._request_once(method, params)
            except socket.timeout:
                self.s.timeouts += 1
        return None

    def status(self):
        p = self.cmd(*P.STATUS_ALL)
        return P.summarize_all(p) if p else None

    def prop(self, name):
        p = self.cmd("get_prop", [name])
        res = (p or {}).get("result")
        return res[0] if isinstance(res, list) and res else p

    @staticmethod
    def acked(p):
        if not p or "error" in p:
            return False
        r = p.get("result")
        return r == "ok" or (isinstance(r, list) and "ok" in r)

    @staticmethod
    def speed(st):
        try:
            return float(st["sp"])
        except (TypeError, KeyError, ValueError):
            return None

    def wait_steady(self):
        """Wait until two consecutive reads equal the treadmill's start-speed setting. Returns it, or None."""
        try:
            target = float(self.prop("start_speed"))
        except (TypeError, ValueError):
            return None
        t0, hits = time.monotonic(), 0
        while time.monotonic() - t0 < STEADY_WAIT_S:
            st = self.status()
            sp = self.speed(st)
            self.log(f"  steady at {target}? {time.monotonic() - t0:4.1f}s status {st}")
            hits = hits + 1 if sp == target else 0
            if hits >= 2:
                return sp
        return None

    def set_speed(self, v):
        """Send one speed, then watch telemetry until it reads v. Returns seconds, or None."""
        t0 = time.monotonic()
        p = self.cmd("set_speed", [float(v)])
        self.log(f"set_speed {v} -> {json.dumps(p)}")
        if not self.acked(p):
            self.log(f"  set_speed {v} not acknowledged")
            return None
        while time.monotonic() - t0 < SPEED_SETTLE_S:
            st = self.status()
            el = time.monotonic() - t0
            self.log(f"  {el:4.1f}s status {st}")
            if self.speed(st) == float(v):
                self.log(f"  speed {v} reached in {el:.1f} s")
                return el
        self.log(f"  speed {v} NOT reached within {SPEED_SETTLE_S:.0f} s")
        return None

    def stop_until_confirmed(self):
        t0 = time.monotonic()
        acked, sent = False, 0
        while time.monotonic() - t0 < STOP_DEADLINE_S:
            p = self.cmd(*STOP, tries=1)
            sent += 1
            acked = acked or self.acked(p)
            st = self.status()
            sp = self.speed(st)
            el = time.monotonic() - t0
            if acked and sp == 0.0:
                self.log(f"STOP CONFIRMED after {el:.1f} s ({sent} STOP sent). status {st}")
                return el
            self.log(f"  {el:4.1f}s STOP sent #{sent}: reply {json.dumps(p)}; status {st}")
        self.log("!!! STOP NOT CONFIRMED. CUT POWER AT THE SWITCH NOW. !!!")
        return None

    def start(self, manual=False):
        """Power on if needed, (optionally) manual mode, send RUN, wait for the belt to move."""
        if self.prop("power") != "on":
            p = self.cmd(*POWER_ON)
            self.log(f"set_power on -> {json.dumps(p)}; power now {self.prop('power')}")
        if manual and self.prop("mode") != 1:
            p = self.cmd(*SET_MANUAL)
            self.log(f"set_mode [1] -> {json.dumps(p)}; mode now {self.prop('mode')}, status {self.status()}")
        t0 = time.monotonic()
        p = self.cmd(*RUN)
        self.log(f"RUN -> {json.dumps(p)}")
        while time.monotonic() - t0 < START_WAIT_S:
            st = self.status()
            el = time.monotonic() - t0
            self.log(f"  {el:4.1f}s status {st} state {self.prop('state')}")
            if (self.speed(st) or 0) > 0:
                return el
        return None


def main():
    ap = argparse.ArgumentParser()
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--t3", action="store_true")
    g.add_argument("--walk", type=int, metavar="SECONDS")
    g.add_argument("--stop", action="store_true")
    g.add_argument("--t5", action="store_true", help="speed steps 0.5 > 1.0 > 1.5 > 1.0, belt EMPTY, then STOP")
    g.add_argument("--t4", action="store_true", help="WALKER ON THE BELT: steady, 15 s with no packets, then speed 2.5 = cue to STEP OFF; watch the self-stop, STOP as backup")
    g.add_argument("--t5load", action="store_true", help="WALKER ON THE BELT: steady start speed, then 2.5 > 2.0 > 1.5, then STOP")
    g.add_argument("--t5b", action="store_true", help="wait for steady start speed, then 1.5 > 1.0 > 1.5, belt EMPTY, then STOP")
    ap.add_argument("--manual", action="store_true", help="send set_mode [1] (manual) before RUN")
    ap.add_argument("--silence", type=float, default=SILENCE_S, help="with --t4: seconds with no packets (0..15)")
    ap.add_argument("--stepoff-wait", type=float, default=STEPOFF_WAIT_S, help="with --t4: seconds to watch for the self-stop (5..40)")
    ap.add_argument("--hold", type=float, default=T3_RUN_S, help="with --t3: seconds to let the belt run (3..15)")
    ap.add_argument("--speed", type=float, help="with --walk: speed in km/h (0.5..6.0, 0.5 steps)")
    ap.add_argument("--ip", default=P.DEFAULT_IP, help="treadmill IP (or WALKINGPAD_IP)")
    ap.add_argument("--did", type=int, default=P.DEFAULT_DID, help="device ID from Mi Home, required (or WALKINGPAD_DID)")
    ap.add_argument("--md")
    args = ap.parse_args()
    if not args.ip or not args.did:
        sys.exit("--ip and --did are required (or WALKINGPAD_IP / WALKINGPAD_DID): motor commands go only to a known device")
    P.EXPECTED_DID = int(args.did)
    if args.walk is not None and not WALK_MIN <= args.walk <= WALK_MAX:
        sys.exit(f"--walk must be {WALK_MIN}..{WALK_MAX} s")
    if not (0.0 <= args.silence <= 15.0 and 5.0 <= args.stepoff_wait <= 40.0):
        sys.exit("--silence must be 0..15 s and --stepoff-wait 5..40 s")
    if not 3.0 <= args.hold <= 15.0:
        sys.exit("--hold must be 3..15 s")
    if args.speed is not None and (args.walk is None or args.speed not in ALLOWED_SPEEDS):
        sys.exit("--speed needs --walk and a value 0.5..6.0 in 0.5 steps; nothing sent")

    signal.signal(signal.SIGTERM, _sigterm)
    P.MIN_GAP_S = 0.3  # faster loop for STOP; still paced
    lines = []

    def log(s=""):
        line = f"[{datetime.now().strftime('%H:%M:%S')}] {s}" if s else ""
        print(line, flush=True)
        lines.append(line)

    rc = 0
    run_sent = False
    pad = None
    try:
        pad = Pad(args.ip, log)
        if args.stop:
            rc = 0 if pad.stop_until_confirmed() is not None else 3
            return rc

        before = pad.status()
        log(f"before: power {pad.prop('power')}, mode {pad.prop('mode')}, state {pad.prop('state')}, status {before}")
        if before is None or pad.speed(before) != 0.0:
            log("Belt not confirmed idle. Not starting.")
            return 2

        if args.t3:
            p = pad.cmd(*STOP)
            log(f"T-2: STOP on idle belt -> {json.dumps(p)}")
            log(f"T-2: after: status {pad.status()}, state {pad.prop('state')}")

        run_sent = True
        moved = pad.start(manual=args.manual)
        if moved is None:
            log(f"Belt did not report movement within {START_WAIT_S:.0f} s.")
        else:
            log(f"Belt moving {moved:.1f} s after RUN.")
            if args.t5 or args.t5b or args.t5load:
                results = []
                steps = T5_STEPS
                if args.t5b or args.t5load:
                    steps = T5B_STEPS if args.t5b else T5LOAD_STEPS
                    steady = pad.wait_steady()
                    log(f"steady start speed: {steady}")
                    if steady is None:
                        log("ABORT: start speed never steady")
                        steps = []
                for v in steps:
                    el = pad.set_speed(v)
                    results.append((v, el))
                    if el is None:
                        log(f"ABORT: {v} km/h not acknowledged or not reached. Going to STOP.")
                        break
                    for _ in range(2):
                        log(f"  holding {v}: status {pad.status()}")
                log("T-5 results: " + ", ".join(
                    f"{v} km/h in {el:.1f} s" if el is not None else f"{v} km/h NOT reached" for v, el in results))
                if not results or any(el is None or el > 2.0 for _, el in results):
                    log("T-5: at least one step took longer than 2 s or was not reached")
                    rc = 4
            if args.t4:
                steady = pad.wait_steady()
                log(f"steady start speed: {steady}")
                if steady is None:
                    log("ABORT: start speed never steady")
                    rc = 4
                else:
                    st0 = pad.status()
                    n0 = pad.s.packets_sent
                    log(f"SILENCE: sending nothing for {args.silence:.0f} s (simulated lost phone). status {st0}")
                    time.sleep(args.silence)
                    st1 = pad.status()
                    try:
                        kept = (pad.speed(st1) or 0) > 0 and int(st1["time"]) >= int(st0["time"]) + int(args.silence) - 2
                    except (TypeError, KeyError, ValueError):
                        kept = None
                    log(f"after silence ({pad.s.packets_sent - n0 - 1} packets sent during it): status {st1}")
                    log(f"T-4: belt kept running with no packets: {kept}")
                    p = pad.cmd("set_speed", [CUE_SPEED])
                    log(f"CUE set_speed {CUE_SPEED} -> {json.dumps(p)}: walker steps off now")
                    t0, selfstop = time.monotonic(), None
                    while time.monotonic() - t0 < args.stepoff_wait:
                        st = pad.status()
                        el = time.monotonic() - t0
                        log(f"  {el:4.1f}s after cue: status {st}")
                        if pad.speed(st) == 0.0:
                            selfstop = el
                            break
                    log(f"T-4: self-stop after step-off: "
                        f"{'yes, speed 0 at %.1f s after the cue' % selfstop if selfstop is not None else 'NOT within %.0f s, sending STOP' % args.stepoff_wait}")
            if args.speed is not None:
                pad.set_speed(args.speed)
            hold = 0.0 if (args.t4 or args.t5 or args.t5b or args.t5load) else args.hold if args.t3 else float(args.walk)
            t_end = time.monotonic() + hold
            while time.monotonic() < t_end:
                log(f"  running: status {pad.status()}")
                time.sleep(0.5 if args.t3 else 1.0)
    except KeyboardInterrupt:
        log("interrupted: stopping")
    except P.ProbeError as e:
        log(f"ERROR: {e}")
        rc = 2
    finally:
        if run_sent and pad is not None:
            lat = pad.stop_until_confirmed()
            if lat is None:
                rc = 3
            log(f"after: power {pad.prop('power')}, mode {pad.prop('mode')}, state {pad.prop('state')}")
        if pad is not None:
            log(f"packets sent {pad.s.packets_sent}, timeouts {pad.s.timeouts}")
        if args.md:
            with open(args.md, "w") as f:
                f.write("# miIO motor test\n\n```\n" + "\n".join(lines) + "\n```\n")
    return rc


if __name__ == "__main__":
    sys.exit(main())
