# Limitations

| Area | Status |
|---|---|
| Saving RAM | The battery RAM is written to the `.sav` only when **Save RAM to .sav** is chosen. SSD images are written by themselves. |
| Microphone | Recording works, and records silence. |
| Serial and infrared | The port of the Series 3c is present but nothing is connected to it; that of the 3mx is not implemented. Remote Link does not connect. |
| Telephone dialling, Series 3 | The tone generator of the original Series 3 is not implemented. Later models dial through the sound codec. |
| Clock, Series 3 generation | Series 3, 3s and Pocket Book start with the firmware's default date. The later models start with MiSTer's time. |
| Processor speed | The clock rates are those of the machines, but the CPU core needs fewer clocks for many instructions than a V30H. Calculation and drawing are faster than on the original; clock, alarms, sound and everything else that runs on the timers is not. |
| 8080 mode | The V30's 8080 emulation (`BRKEM`) is not implemented. No Psion ROM uses it. |
| Custom LCD sizes | A program that moves the grey plane of the screen beyond the first 32 KB of memory shows the wrong greys. The ROMs do not. |
| SSD packs | 64 KB to 8 MB, a power of two. A pack should be ejected with its application closed, as on the machine. |
| German Series 3c | Not tested: no copy of the ROM was available. |
