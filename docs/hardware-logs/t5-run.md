# miIO motor test

```
[18:22:44] hello: DID <DID>, device stamp 884 s
[18:22:47] before: power on, mode 1, state stop, status {'mode': '1', 'time': '189', 'sp': '0.0', 'dist': '100', 'cal': '6260', 'step': '277'}
[18:22:49] RUN -> {"id": 24534, "result": ["ok"], "exe_time": 527}
[18:22:50]    1.4s status {'mode': '1', 'time': '189', 'sp': '0.0', 'dist': '100', 'cal': '6260', 'step': '277'} state stop
[18:22:51]    2.6s status {'mode': '1', 'time': '189', 'sp': '0.0', 'dist': '100', 'cal': '6260', 'step': '277'} state stop
[18:22:52]    3.8s status {'mode': '1', 'time': '189', 'sp': '0.0', 'dist': '100', 'cal': '6260', 'step': '277'} state stop
[18:22:53]    4.6s status {'mode': '1', 'time': '189', 'sp': '0.4', 'dist': '100', 'cal': '6260', 'step': '277'} state run
[18:22:53] Belt moving 4.6 s after RUN.
[18:22:53] set_speed 0.5 -> {"id": 24543, "result": ["ok"], "exe_time": 128}
[18:22:54]    0.5s status {'mode': '1', 'time': '191', 'sp': '1.1', 'dist': '100', 'cal': '6290', 'step': '277'}
[18:22:54]    1.2s status {'mode': '1', 'time': '191', 'sp': '1.1', 'dist': '100', 'cal': '6290', 'step': '277'}
[18:22:55]    1.8s status {'mode': '1', 'time': '192', 'sp': '1.1', 'dist': '100', 'cal': '6300', 'step': '277'}
[18:22:55]    2.3s status {'mode': '1', 'time': '193', 'sp': '0.8', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:22:56]    2.7s status {'mode': '1', 'time': '193', 'sp': '0.8', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:22:56]    3.1s status {'mode': '1', 'time': '193', 'sp': '0.5', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:22:56]   speed 0.5 reached in 3.1 s
[18:22:57]   holding 0.5: status {'mode': '1', 'time': '193', 'sp': '0.5', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:22:57]   holding 0.5: status {'mode': '1', 'time': '193', 'sp': '0.5', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:23:05] set_speed 1.0 -> null
[18:23:05]   speed 1.0 NOT reached within 6 s
[18:23:06]   holding 1.0: status None
[18:23:06]   holding 1.0: status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:23:13] set_speed 1.5 -> {"id": 24557, "error": {"code": -9999, "message": "user ack timeout"}, "exe_time": 4003}
[18:23:13]   speed 1.5 NOT reached within 6 s
[18:23:14]   holding 1.5: status None
[18:23:15]   holding 1.5: status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:23:22] set_speed 1.0 -> null
[18:23:22]   speed 1.0 NOT reached within 6 s
[18:23:23]   holding 1.0: status None
[18:23:23]   holding 1.0: status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:23:23] T-5 results: 0.5 km/h in 3.1 s, 1.0 km/h NOT reached, 1.5 km/h NOT reached, 1.0 km/h NOT reached
[18:23:23] T-5: at least one step took longer than 2 s or was not reached
[18:23:25] STOP CONFIRMED after 1.2 s (1 STOP sent). status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:23:26] after: power on, mode 1, state stop
[18:23:26] packets sent 42, timeouts 5
```
