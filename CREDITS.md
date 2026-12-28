# Credits and licences

Copyright (C) 2026 Andrew Kendall and contributors.

The core as a whole, and every bitstream built from it, is licensed under the
**GNU General Public License, version 3 or later** ([LICENSE](LICENSE)). The
files written for this project may also be used under GPL version 2 or later;
the SDRAM controller and parts of the MiSTer framework require version 3.

| Component | Files | Author | Licence |
|---|---|---|---|
| ASIC1, ASIC2, ASIC5, ASIC9, LCD, sound, keyboard, memory arbiter, storage, wrapper | `rtl/psion*.sv`, `Psion.sv` | this project | GPL-2.0-or-later |
| V30MZ processor, from WonderSwan_MiSTer; changed here to behave as a V30 | `rtl/V30/` | Robert Peip | GPL-2.0 |
| SDRAM controller; timing and refresh changed here | `rtl/sdram.sv` | Sorgelig | GPL-3.0-or-later |
| MiSTer framework | `sys/` | MiSTer-devel | GPL, see each file |

The register behaviour of the Psion ASICs was learned from the MAME drivers by
Nigel Barnes (`psion3.cpp`, `psion3a.cpp`, `psion_asic*.cpp`; BSD-3-Clause), which are
also the reference the test suite compares screens with.

The processor is checked against the
[SingleStepTests v20](https://github.com/SingleStepTests/v20) recordings of a
real NEC V20 by Daniel Balsom (MIT). They are downloaded by the test script and
are not included here.

Psion, Series 3 and EPOC are names of their respective owners. No firmware is
included in this repository.
