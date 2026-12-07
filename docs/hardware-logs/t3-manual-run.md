# miIO motor test

```
[18:15:37] hello: DID <DID>, device stamp 457 s
[18:15:40] before: power on, mode 0, state stop, status {'mode': '0', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'}
[18:15:41] T-2: STOP on idle belt -> {"id": 33718, "result": ["ok"], "exe_time": 414}
[18:15:42] T-2: after: status {'mode': '0', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'}, state stop
[18:15:45] set_mode [1] -> {"id": 33723, "result": [1], "exe_time": 425}; mode now 1, status {'mode': '1', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'}
[18:15:45] RUN -> {"id": 33726, "result": ["ok"], "exe_time": 430}
[18:15:46]    1.2s status {'mode': '1', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'} state stop
[18:15:48]    2.4s status {'mode': '1', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'} state stop
[18:15:49]    3.6s status {'mode': '1', 'time': '0', 'sp': '0.0', 'dist': '0', 'cal': '0', 'step': '0'} state stop
[18:15:50]    4.4s status {'mode': '1', 'time': '0', 'sp': '0.4', 'dist': '0', 'cal': '0', 'step': '0'} state run
[18:15:50] Belt moving 4.4 s after RUN.
[18:15:50]   running: status {'mode': '1', 'time': '1', 'sp': '0.8', 'dist': '0', 'cal': '0', 'step': '0'}
[18:15:50]   running: status {'mode': '1', 'time': '1', 'sp': '0.8', 'dist': '0', 'cal': '0', 'step': '0'}
[18:15:51]   running: status {'mode': '1', 'time': '2', 'sp': '1.1', 'dist': '0', 'cal': '20', 'step': '0'}
[18:15:51]   running: status {'mode': '1', 'time': '2', 'sp': '1.3', 'dist': '0', 'cal': '20', 'step': '0'}
[18:15:51]   running: status {'mode': '1', 'time': '2', 'sp': '1.4', 'dist': '0', 'cal': '20', 'step': '0'}
[18:15:51]   running: status {'mode': '1', 'time': '3', 'sp': '1.7', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:52]   running: status {'mode': '1', 'time': '3', 'sp': '1.9', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:52]   running: status {'mode': '1', 'time': '3', 'sp': '2.0', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:53]   running: status {'mode': '1', 'time': '3', 'sp': '2.0', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:54]    1.0s STOP sent #1: reply {"id": 33744, "result": ["ok"], "exe_time": 430}; status {'mode': '1', 'time': '3', 'sp': '1.9', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:54]    1.6s STOP sent #2: reply {"id": 33746, "result": ["ok"], "exe_time": 89}; status {'mode': '1', 'time': '4', 'sp': '1.2', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:55]    2.2s STOP sent #3: reply {"id": 33748, "result": ["ok"], "exe_time": 124}; status {'mode': '1', 'time': '4', 'sp': '0.5', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:55] STOP CONFIRMED after 2.8 s (4 STOP sent). status {'mode': '1', 'time': '4', 'sp': '0.0', 'dist': '0', 'cal': '50', 'step': '0'}
[18:15:57] after: power on, mode 1, state stop
[18:15:57] packets sent 42, timeouts 0
```
