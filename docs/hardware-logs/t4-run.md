# miIO motor test

```
[18:30:24] hello: DID <DID>, device stamp 1344 s
[18:30:27] before: power on, mode 1, state stop, status {'mode': '1', 'time': '215', 'sp': '0.0', 'dist': '110', 'cal': '6900', 'step': '294'}
[18:30:29] RUN -> {"id": 55721, "result": ["ok"], "exe_time": 429}
[18:30:30]    1.2s status {'mode': '1', 'time': '215', 'sp': '0.0', 'dist': '110', 'cal': '6900', 'step': '294'} state stop
[18:30:31]    2.4s status {'mode': '1', 'time': '215', 'sp': '0.0', 'dist': '110', 'cal': '6900', 'step': '294'} state stop
[18:30:32]    3.6s status {'mode': '1', 'time': '215', 'sp': '0.0', 'dist': '110', 'cal': '6900', 'step': '294'} state stop
[18:30:33]    4.4s status {'mode': '1', 'time': '215', 'sp': '0.4', 'dist': '110', 'cal': '6900', 'step': '294'} state run
[18:30:33] Belt moving 4.4 s after RUN.
[18:30:34]   steady at 2.0?  0.5s status {'mode': '1', 'time': '216', 'sp': '1.0', 'dist': '110', 'cal': '6910', 'step': '294'}
[18:30:34]   steady at 2.0?  0.6s status {'mode': '1', 'time': '217', 'sp': '1.1', 'dist': '110', 'cal': '6930', 'step': '294'}
[18:30:34]   steady at 2.0?  1.0s status {'mode': '1', 'time': '217', 'sp': '1.3', 'dist': '110', 'cal': '6930', 'step': '294'}
[18:30:34]   steady at 2.0?  1.2s status {'mode': '1', 'time': '217', 'sp': '1.4', 'dist': '110', 'cal': '6930', 'step': '294'}
[18:30:35]   steady at 2.0?  1.6s status {'mode': '1', 'time': '217', 'sp': '1.6', 'dist': '110', 'cal': '6930', 'step': '294'}
[18:30:35]   steady at 2.0?  2.0s status {'mode': '1', 'time': '218', 'sp': '1.7', 'dist': '110', 'cal': '6960', 'step': '294'}
[18:30:35]   steady at 2.0?  2.2s status {'mode': '1', 'time': '218', 'sp': '1.9', 'dist': '110', 'cal': '6960', 'step': '294'}
[18:30:36]   steady at 2.0?  2.9s status {'mode': '1', 'time': '219', 'sp': '2.0', 'dist': '110', 'cal': '6990', 'step': '294'}
[18:30:40]   steady at 2.0?  6.8s status {'mode': '1', 'time': '223', 'sp': '2.0', 'dist': '110', 'cal': '7130', 'step': '301'}
[18:30:40] steady start speed: 2.0
[18:30:41] SILENCE: sending nothing for 15 s (simulated lost phone). status {'mode': '1', 'time': '223', 'sp': '2.0', 'dist': '110', 'cal': '7130', 'step': '302'}
[18:30:56] after silence (0 packets sent during it): status {'mode': '1', 'time': '239', 'sp': '2.0', 'dist': '120', 'cal': '7680', 'step': '333'}
[18:30:56] T-4: belt kept running with no packets: True
[18:30:57] CUE set_speed 2.5 -> {"id": 55743, "result": ["ok"], "exe_time": 276}: walker steps off now
[18:30:57]    0.4s after cue: status {'mode': '1', 'time': '240', 'sp': '2.0', 'dist': '120', 'cal': '7720', 'step': '335'}
[18:30:57]    0.6s after cue: status {'mode': '1', 'time': '240', 'sp': '2.2', 'dist': '120', 'cal': '7720', 'step': '335'}
[18:30:58]    1.0s after cue: status {'mode': '1', 'time': '241', 'sp': '2.3', 'dist': '120', 'cal': '7760', 'step': '335'}
[18:30:58]    1.2s after cue: status {'mode': '1', 'time': '241', 'sp': '2.5', 'dist': '120', 'cal': '7760', 'step': '336'}
[18:30:58]    1.8s after cue: status {'mode': '1', 'time': '241', 'sp': '2.5', 'dist': '120', 'cal': '7760', 'step': '337'}
[18:30:59]    2.4s after cue: status {'mode': '1', 'time': '242', 'sp': '2.5', 'dist': '120', 'cal': '7800', 'step': '338'}
[18:31:00]    3.0s after cue: status {'mode': '1', 'time': '243', 'sp': '2.5', 'dist': '120', 'cal': '7840', 'step': '338'}
[18:31:00]    3.7s after cue: status {'mode': '1', 'time': '243', 'sp': '2.5', 'dist': '120', 'cal': '7840', 'step': '339'}
[18:31:01]    4.3s after cue: status {'mode': '1', 'time': '244', 'sp': '2.5', 'dist': '120', 'cal': '7890', 'step': '340'}
[18:31:01]    4.8s after cue: status {'mode': '1', 'time': '244', 'sp': '2.5', 'dist': '120', 'cal': '7890', 'step': '341'}
[18:31:02]    5.6s after cue: status {'mode': '1', 'time': '245', 'sp': '2.5', 'dist': '120', 'cal': '7930', 'step': '342'}
[18:31:03]    6.3s after cue: status {'mode': '1', 'time': '246', 'sp': '2.5', 'dist': '120', 'cal': '7970', 'step': '343'}
[18:31:04]    7.0s after cue: status {'mode': '1', 'time': '247', 'sp': '2.5', 'dist': '120', 'cal': '8020', 'step': '345'}
[18:31:04]    7.6s after cue: status {'mode': '1', 'time': '247', 'sp': '2.5', 'dist': '120', 'cal': '8020', 'step': '345'}
[18:31:05]    8.2s after cue: status {'mode': '1', 'time': '248', 'sp': '2.5', 'dist': '120', 'cal': '8060', 'step': '345'}
[18:31:06]    9.0s after cue: status {'mode': '1', 'time': '249', 'sp': '2.5', 'dist': '130', 'cal': '8110', 'step': '345'}
[18:31:06]    9.2s after cue: status {'mode': '1', 'time': '249', 'sp': '2.5', 'dist': '130', 'cal': '8110', 'step': '345'}
[18:31:06]    9.8s after cue: status {'mode': '1', 'time': '249', 'sp': '2.5', 'dist': '130', 'cal': '8110', 'step': '345'}
[18:31:07]   10.4s after cue: status {'mode': '1', 'time': '250', 'sp': '2.5', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:07] T-4: self-stop after step-off: NOT within 10 s, sending STOP
[18:31:08]    0.9s STOP sent #1: reply {"id": 55763, "result": ["ok"], "exe_time": 386}; status {'mode': '1', 'time': '250', 'sp': '2.4', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:09]    1.7s STOP sent #2: reply {"id": 55765, "result": ["ok"], "exe_time": 89}; status {'mode': '1', 'time': '250', 'sp': '1.5', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:09]    2.4s STOP sent #3: reply {"id": 55767, "result": ["ok"], "exe_time": 141}; status {'mode': '1', 'time': '250', 'sp': '0.6', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:10]    3.2s STOP sent #4: reply {"id": 55769, "result": ["ok"], "exe_time": 98}; status {'mode': '1', 'time': '250', 'sp': '0.4', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:11] STOP CONFIRMED after 3.7 s (5 STOP sent). status {'mode': '1', 'time': '250', 'sp': '0.0', 'dist': '130', 'cal': '8150', 'step': '345'}
[18:31:16] after: power on, mode 1, state stop
[18:31:16] packets sent 63, timeouts 2
```
