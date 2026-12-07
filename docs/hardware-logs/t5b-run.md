# miIO motor test

```
[18:25:31] hello: DID <DID>, device stamp 1051 s
[18:25:33] before: power on, mode 1, state stop, status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'}
[18:25:35] RUN -> {"id": 45890, "result": ["ok"], "exe_time": 425}
[18:25:36]    1.3s status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'} state stop
[18:25:37]    2.5s status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'} state stop
[18:25:39]    3.7s status {'mode': '1', 'time': '193', 'sp': '0.0', 'dist': '100', 'cal': '6320', 'step': '277'} state stop
[18:25:39]    4.5s status {'mode': '1', 'time': '193', 'sp': '0.4', 'dist': '100', 'cal': '6320', 'step': '277'} state run
[18:25:39] Belt moving 4.5 s after RUN.
[18:25:40]   steady?  0.2s status {'mode': '1', 'time': '194', 'sp': '0.8', 'dist': '100', 'cal': '6330', 'step': '277'}
[18:25:40]   steady?  0.8s status {'mode': '1', 'time': '195', 'sp': '1.1', 'dist': '100', 'cal': '6350', 'step': '277'}
[18:25:41]   steady?  1.2s status {'mode': '1', 'time': '195', 'sp': '1.4', 'dist': '100', 'cal': '6350', 'step': '277'}
[18:25:41]   steady?  1.4s status {'mode': '1', 'time': '195', 'sp': '1.4', 'dist': '100', 'cal': '6350', 'step': '277'}
[18:25:41] steady start speed: 1.4
[18:25:42] set_speed 1.5 -> {"id": 45903, "result": ["ok"], "exe_time": 261}
[18:25:42]    1.0s status {'mode': '1', 'time': '196', 'sp': '2.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:42]    1.4s status {'mode': '1', 'time': '196', 'sp': '1.7', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:42]    1.6s status {'mode': '1', 'time': '196', 'sp': '1.6', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:43]    2.0s status {'mode': '1', 'time': '196', 'sp': '1.5', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:43]   speed 1.5 reached in 2.0 s
[18:25:43]   holding 1.5: status {'mode': '1', 'time': '196', 'sp': '1.4', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:44]   holding 1.5: status {'mode': '1', 'time': '196', 'sp': '1.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:44] set_speed 1.0 -> {"id": 45910, "result": ["ok"], "exe_time": 101}
[18:25:44]    0.8s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:45]    1.5s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:46]    2.3s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:46]    2.9s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:47]    3.5s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:48]    4.1s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:48]    4.9s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:49]    5.5s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:50]    6.1s status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:50]   speed 1.0 NOT reached within 6 s
[18:25:50] ABORT: 1.0 km/h not acknowledged or not reached. Going to STOP.
[18:25:50] T-5 results: 1.5 km/h in 2.0 s, 1.0 km/h NOT reached
[18:25:50] T-5: at least one step took longer than 2 s or was not reached
[18:25:51] STOP CONFIRMED after 1.2 s (1 STOP sent). status {'mode': '1', 'time': '196', 'sp': '0.0', 'dist': '100', 'cal': '6370', 'step': '277'}
[18:25:53] after: power on, mode 1, state stop
[18:25:53] packets sent 42, timeouts 0
```
