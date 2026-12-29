# Limitations

| Area | Status |
|---|---|
| Saving RAM | The core writes the contents of battery-backed RAM to the `.sav` file only when you select **Save RAM to .sav**. It writes SSD images automatically. |
| Microphone | The recording function works. Each recording contains only silence. |
| Serial and infrared | The core implements the Series 3c port. Nothing is connected to it. The core does not implement the 3mx port. Remote Link does not connect. |
| Telephone dialling, Series 3 | The core does not implement the tone generator for the original Series 3. Later models use the sound codec to dial. |
| Clock, Series 3 generation | The Series 3, 3s and Pocket Book start with the default date from the firmware. Later models start with MiSTer's time. |
| Processor speed | The core does not run at exactly the speed of the original machines. The CPU clock stops while the CPU waits for the SDRAM. This has the largest effect on the Series 3mx. In our test, the Series 3mx ran at approximately 40% of its speed in MAME, but was faster than the Series 3c. The Series 3a and 3c ran at 84% to 90%. The Series 3 ran at 135% to 141%. We did not compare the core with an original machine. The clock, alarms and other functions that use timers run at the correct speed. See [Processor speed](verification.md#processor-speed). |
| 8080 mode | The core does not implement the V30's 8080 emulation (`BRKEM`). No Psion ROM uses it. |
| Custom LCD sizes | The screen shows incorrect greys if a program moves the grey plane beyond the first 32 KB of memory. The ROMs do not move the grey plane beyond this limit. |
| SSD packs | The pack size must be a power of two from 64 KB to 8 MB. As on the original machine, close the application that uses the pack before you eject the pack. |
| German Series 3c | The tests did not include the German Series 3c ROM because no copy was available. |
| Battery date | The battery screen of the Series 3a and Pocket Book II can show that the battery was inserted on 01/01/1980. This has no effect on operation. |
