# miIO read-only probe

```
miIO read-only status probe. This tool has no command that can move the belt.
Started 2026-12-07T18:00:00+02:00, target <treadmill-ip>:54321
hello: DID <DID> (expected), device stamp 3023 s

> miIO.info []
< {"id": 23837, "result": {"life": 3024, "uid": "<redacted>", "model": "ksmb.walkingpad.v1", "token": "<redacted>", "ipflag": 1, "fw_ver": "2.0.5", "mcu_fw_ver": "0057", "miio_ver": "0.0.8", "hw_ver": "MTK7697", "mmfree": 78448, "mac": "64:90:C1:xx:xx:xx", "wifi_fw_ver": "20200703173559", "ap": {"ssid": "<redacted>", "bssid": "<redacted>", "rssi": -60, "primary": 5}, "netif": {"localIp": "<treadmill-ip>", "mask": "255.255.255.0", "gw": "<gateway>"}}, "exe_time": 60}

> get_prop ["all"]
< {"id": 23838, "result": ["mode:2", "time:0", "sp:0.0", "dist:0", "cal:0", "step:0"], "exe_time": 663}
  parsed: {'mode': '2', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'}

> get_prop ["power"]
< {"id": 23839, "result": ["off"], "exe_time": 448}

> get_prop ["mode"]
< {"id": 23840, "result": [2], "exe_time": 84}

> get_prop ["start_speed"]
< {"id": 23841, "result": [2.0], "exe_time": 209}

> get_prop ["sensitivity"]
< {"id": 23842, "result": [2], "exe_time": 388}

> get_properties [{"did": "<DID>", "siid": 2, "piid": 1}, {"did": "<DID>", "siid": 2, "piid": 2}, {"did": "<DID>", "siid": 2, "piid": 3}, {"did": "<DID>", "siid": 2, "piid": 4}, {"did": "<DID>", "siid": 2, "piid": 5}, {"did": "<DID>", "siid": 2, "piid": 6}, {"did": "<DID>", "siid": 2, "piid": 7}, {"did": "<DID>", "siid": 2, "piid": 8}]
< {"id": 23844, "error": {"code": -9999, "message": "user ack timeout"}, "exe_time": 4042}


packets sent 9 (1 hello + reads), timeouts 1
```
