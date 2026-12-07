"""Reproduce: ph4-walkingpad send_cmd() spacing. Uses the real pad.py with a fake GATT client (no radio)."""
import asyncio, sys, time
from ph4_walkingpad.pad import Controller

class FakeClient:
    def __init__(self): self.writes = []
    async def write_gatt_char(self, char, data, response=None):
        self.writes.append((time.monotonic(), bytes(data), response))

async def main():
    c = Controller(); c.client = FakeClient(); c.char_fe02 = "fe02"
    await c.start_belt()
    await asyncio.sleep(0.05)               # user taps STOP 50 ms later
    await c.stop_belt()
    (t0, d0, r0), (t1, d1, r1) = c.client.writes
    print(f"start={d0.hex()} stop={d1.hex()} gap={1000*(t1-t0):.0f} ms (documented minimum 690 ms) response_arg={r0}")
    # Concurrency: start and stop issued together -> order is decided by sleep arithmetic, not intent
    c.client.writes.clear(); c.last_cmd_time = None
    await asyncio.gather(c.change_speed(30), c.stop_belt())
    print("concurrent change_speed(30)+stop_belt() write order:", [w[1].hex() for w in c.client.writes])
    print("change_speed(300) ->", end=" ")
    try: await c.change_speed(300)
    except Exception as e: print(type(e).__name__, e)
asyncio.run(main())
