"""Reproduce: FTMSController reports STOPPED (not UNKNOWN) after an unexpected link drop while the belt moves."""
from walkingpad_controller import FTMSController, BeltState
c = FTMSController()
c._connected = True
c._on_treadmill_data(0, bytearray([0x00, 0x00, 0x2C, 0x01]))  # flags=0, speed=3.00 km/h
print("before drop:", c.status.speed, "km/h", BeltState(c.status.belt_state).name)
c._on_disconnect(None)                                        # link lost (range, firmware drop)
print("after drop :", c.status.speed, "km/h", BeltState(c.status.belt_state).name, "| connected:", c.connected)
