"""Cross-validate the WalkingPadKit test vectors against the reference implementations.

Runs real frames through ph4-walkingpad 1.0.2 (`WalkingPadCurStatus.from_data`) and
walkingpad-controller (`A1FrameAssembler`, `FTMSController._on_treadmill_data`). No BLE, no hardware.

    WPC_SRC=/path/to/walkingpad-controller/src PH4_SRC=/path/to/ph4_walkingpad-1.0.2 \
        python3 -I cross_validate_vectors.py

Output recorded in SECURITY_AUDIT.md / HARDWARE_COMPATIBILITY.md and embedded in Tests/.
"""
import os, sys
sys.path[:0] = [os.environ["WPC_SRC"], os.environ["PH4_SRC"]]
from ph4_walkingpad.pad import WalkingPadCurStatus
from walkingpad_controller.a1 import A1FrameAssembler
from walkingpad_controller import FTMSController

real = ["f8a2013c0100022a00004f0003d1b4000000e3fd", "f8a2013c0100022b00004f0003d4b4000000e7fd",
        "f8a2013c0100022d0000500003d6b4000000ecfd"]
def chk(b): return sum(b[1:-2]) & 0xFF
for h in real:
    b = bytes.fromhex(h); s = WalkingPadCurStatus.from_data(bytearray(b))
    a = A1FrameAssembler(); frames = a.feed(b[:1]) + a.feed(b[1:])          # 1+19 split (PR #27)
    a2 = A1FrameAssembler(); frames2 = a2.feed(b[:16]) + a2.feed(b[16:])    # 16+4 split (PR #27)
    print(h, "chk_ok", chk(b) == b[-2], "belt", s.belt_state, "speed", s.speed, "mode", s.manual_mode,
          "time", s.time, "dist", s.dist, "steps", s.steps, "app", s.app_speed, "btn", s.controller_button,
          "asm1+19", len(frames), "asm16+4", len(frames2))
# Synthetic standby frame mirroring ph4 README line 83 (state=5, mode=2, button=2, app_speed=2)
sb = bytearray.fromhex("f8a2050002000000000000000000020002000000fd"[:40]); sb = bytearray(20)
sb[0], sb[1], sb[2], sb[4], sb[14], sb[16], sb[19] = 0xF8, 0xA2, 5, 2, 2, 2, 0xFD; sb[18] = chk(sb)
s = WalkingPadCurStatus.from_data(sb); print("standby", sb.hex(), "belt", s.belt_state, "mode", s.manual_mode, "btn", s.controller_button)
bad = bytearray.fromhex(real[0]); bad[18] ^= 0x01
print("ph4 accepts bad checksum:", WalkingPadCurStatus.check_type(bad), "| assembler frames:", len(A1FrameAssembler().feed(bytes(bad))))
# Command frames (for docs only; never sent by the probe)
for name, cmd in [("ask_stats", [247,162,0,0,0,253]), ("start", [247,162,4,1,0,253]), ("stop(speed0)", [247,162,1,0,0,253]), ("speed 2.0", [247,162,1,20,0,253])]:
    cmd[-2] = sum(cmd[1:-2]) % 256; print(name, bytes(cmd).hex())
# FTMS treadmill data
def ftms(frame):
    c = FTMSController(); c._connected = True; c._on_treadmill_data(0, bytearray(frame)); st = c.status
    return st.speed, st.distance, st.duration, st.calories, st.steps
print("ftms speed-only 2.50", ftms([0x00,0x00,0xFA,0x00]))
print("ftms dist+energy+time", ftms([0x84,0x04, 0x2C,0x01, 0x96,0x00,0x00, 0x0C,0x00, 0x00,0x00, 0x00, 0x78,0x00]))
print("ftms + KS steps bit13", ftms([0x84,0x24, 0x2C,0x01, 0x96,0x00,0x00, 0x0C,0x00, 0x00,0x00, 0x00, 0x78,0x00, 0xE8,0x03,0x00]))
