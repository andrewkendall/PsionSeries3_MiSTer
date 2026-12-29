# Credits and licences

Copyright (C) 2026 Andrew Kendall and contributors.

The **GNU General Public License, version 3 or later** ([LICENSE](LICENSE)) applies to the core as a whole and every bitstream built from it.
You may also use the files written for this project under GPL version 2 or later.
The SDRAM controller and parts of the MiSTer framework require version 3.

| Component | Files | Author | Licence |
|---|---|---|---|
| ASIC1, ASIC2, ASIC5, ASIC9, LCD, sound, keyboard, memory arbiter, storage, wrapper | `rtl/psion*.sv`, `Psion.sv` | this project | GPL-2.0-or-later |
| V30MZ processor from WonderSwan_MiSTer, modified for this project to behave as a V30 | `rtl/V30/` | Robert Peip | GPL-2.0 |
| SDRAM controller with changes to timing and refresh for this project | `rtl/sdram.sv` | Sorgelig | GPL-3.0-or-later |
| MiSTer framework | `sys/` | MiSTer-devel | GPL, see each file |

The MAME drivers by Nigel Barnes are the source for the behaviour of the registers in the Psion ASICs.
These drivers are `psion3.cpp`, `psion3a.cpp` and `psion_asic*.cpp` (BSD-3-Clause).
The test suite also uses these drivers as the reference for screen comparisons.

The tests compare the processor with Daniel Balsom's [SingleStepTests v20](https://github.com/SingleStepTests/v20) recordings (MIT) of a real NEC V20.
The test script downloads the recordings. This repository does not include them.

The names Psion, Series 3 and EPOC belong to their respective owners. This repository contains no firmware.
