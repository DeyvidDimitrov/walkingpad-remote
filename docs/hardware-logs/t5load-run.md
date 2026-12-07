# miIO motor test

```
[18:28:09] hello: DID <DID>, device stamp 1209 s
[18:28:11] before: power on, mode 1, state stop, status {'mode': '1', 'time': '199', 'sp': '0.0', 'dist': '100', 'cal': '6430', 'step': '277'}
[18:28:13] RUN -> {"id": 27279, "result": ["ok"], "exe_time": 435}
[18:28:14]    1.2s status {'mode': '1', 'time': '199', 'sp': '0.0', 'dist': '100', 'cal': '6430', 'step': '277'} state stop
[18:28:16]    2.4s status {'mode': '1', 'time': '199', 'sp': '0.0', 'dist': '100', 'cal': '6430', 'step': '277'} state stop
[18:28:17]    3.6s status {'mode': '1', 'time': '199', 'sp': '0.0', 'dist': '100', 'cal': '6430', 'step': '277'} state stop
[18:28:17]    4.4s status {'mode': '1', 'time': '199', 'sp': '0.4', 'dist': '100', 'cal': '6430', 'step': '277'} state run
[18:28:17] Belt moving 4.4 s after RUN.
[18:28:18]   steady at 2.0?  0.4s status {'mode': '1', 'time': '200', 'sp': '1.0', 'dist': '100', 'cal': '6440', 'step': '277'}
[18:28:18]   steady at 2.0?  0.6s status {'mode': '1', 'time': '201', 'sp': '1.1', 'dist': '100', 'cal': '6450', 'step': '277'}
[18:28:19]   steady at 2.0?  1.2s status {'mode': '1', 'time': '201', 'sp': '1.4', 'dist': '100', 'cal': '6450', 'step': '277'}
[18:28:19]   steady at 2.0?  1.4s status {'mode': '1', 'time': '202', 'sp': '1.6', 'dist': '100', 'cal': '6480', 'step': '277'}
[18:28:20]   steady at 2.0?  1.9s status {'mode': '1', 'time': '202', 'sp': '1.9', 'dist': '100', 'cal': '6480', 'step': '277'}
[18:28:20]   steady at 2.0?  2.6s status {'mode': '1', 'time': '203', 'sp': '2.0', 'dist': '100', 'cal': '6520', 'step': '277'}
[18:28:21]   steady at 2.0?  3.3s status {'mode': '1', 'time': '203', 'sp': '2.0', 'dist': '100', 'cal': '6520', 'step': '278'}
[18:28:21] steady start speed: 2.0
[18:28:22] set_speed 2.5 -> {"id": 27296, "result": ["ok"], "exe_time": 424}
[18:28:22]    1.1s status {'mode': '1', 'time': '205', 'sp': '2.0', 'dist': '100', 'cal': '6590', 'step': '280'}
[18:28:22]    1.3s status {'mode': '1', 'time': '205', 'sp': '2.2', 'dist': '100', 'cal': '6590', 'step': '281'}
[18:28:23]    1.7s status {'mode': '1', 'time': '205', 'sp': '2.3', 'dist': '100', 'cal': '6590', 'step': '281'}
[18:28:23]    2.0s status {'mode': '1', 'time': '205', 'sp': '2.5', 'dist': '100', 'cal': '6590', 'step': '281'}
[18:28:23]   speed 2.5 reached in 2.0 s
[18:28:24]   holding 2.5: status {'mode': '1', 'time': '206', 'sp': '2.5', 'dist': '100', 'cal': '6630', 'step': '282'}
[18:28:24]   holding 2.5: status {'mode': '1', 'time': '207', 'sp': '2.5', 'dist': '100', 'cal': '6670', 'step': '283'}
[18:28:25] set_speed 2.0 -> {"id": 27303, "result": ["ok"], "exe_time": 511}
[18:28:25]    1.2s status {'mode': '1', 'time': '208', 'sp': '2.4', 'dist': '100', 'cal': '6720', 'step': '285'}
[18:28:26]    1.5s status {'mode': '1', 'time': '208', 'sp': '2.2', 'dist': '100', 'cal': '6720', 'step': '285'}
[18:28:26]    1.7s status {'mode': '1', 'time': '208', 'sp': '2.1', 'dist': '100', 'cal': '6720', 'step': '285'}
[18:28:27]    2.4s status {'mode': '1', 'time': '209', 'sp': '2.0', 'dist': '100', 'cal': '6750', 'step': '286'}
[18:28:27]   speed 2.0 reached in 2.4 s
[18:28:27]   holding 2.0: status {'mode': '1', 'time': '210', 'sp': '2.0', 'dist': '100', 'cal': '6790', 'step': '287'}
[18:28:28]   holding 2.0: status {'mode': '1', 'time': '210', 'sp': '2.0', 'dist': '100', 'cal': '6790', 'step': '288'}
[18:28:29] set_speed 1.5 -> {"id": 27310, "result": ["ok"], "exe_time": 599}
[18:28:29]    1.2s status {'mode': '1', 'time': '211', 'sp': '1.9', 'dist': '100', 'cal': '6820', 'step': '290'}
[18:28:29]    1.3s status {'mode': '1', 'time': '212', 'sp': '1.7', 'dist': '110', 'cal': '6850', 'step': '290'}
[18:28:30]    2.1s status {'mode': '1', 'time': '212', 'sp': '1.5', 'dist': '110', 'cal': '6850', 'step': '292'}
[18:28:30]   speed 1.5 reached in 2.1 s
[18:28:31]   holding 1.5: status {'mode': '1', 'time': '213', 'sp': '1.5', 'dist': '110', 'cal': '6880', 'step': '292'}
[18:28:31]   holding 1.5: status {'mode': '1', 'time': '214', 'sp': '1.5', 'dist': '110', 'cal': '6900', 'step': '293'}
[18:28:31] T-5 results: 2.5 km/h in 2.0 s, 2.0 km/h in 2.4 s, 1.5 km/h in 2.1 s
[18:28:31] T-5: at least one step took longer than 2 s or was not reached
[18:28:32]    1.0s STOP sent #1: reply {"id": 27316, "result": ["ok"], "exe_time": 428}; status {'mode': '1', 'time': '214', 'sp': '1.4', 'dist': '110', 'cal': '6900', 'step': '294'}
[18:28:33]    1.6s STOP sent #2: reply {"id": 27318, "result": ["ok"], "exe_time": 53}; status {'mode': '1', 'time': '215', 'sp': '0.6', 'dist': '110', 'cal': '6900', 'step': '294'}
[18:28:34]    2.6s STOP sent #3: reply {"id": 27320, "result": ["ok"], "exe_time": 217}; status {'mode': '1', 'time': '215', 'sp': '0.4', 'dist': '110', 'cal': '6900', 'step': '294'}
[18:28:35] STOP CONFIRMED after 3.8 s (4 STOP sent). status {'mode': '1', 'time': '215', 'sp': '0.0', 'dist': '110', 'cal': '6900', 'step': '294'}
[18:28:37] after: power on, mode 1, state stop
[18:28:37] packets sent 55, timeouts 0
```
