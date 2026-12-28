#!/bin/bash
# Build and run the simulations. Everything happens outside the repository, in
# $PSION_BUILD_DIR (default /tmp/psionbuild).
#
#   check   : lint all three machine builds and run every self-checking bench
#   lint    : Verilator lint of the complete MiSTer top level, three builds
#   sdram   : SDRAM controller against a chip with real nanosecond timing
#   memtest, memreal, memrealmx : memory arbiter; behind it a simple model, or
#             the real SDRAM controller and a pin-level chip at either speed
#   dma     : battery RAM and SSD image transfers
#   top     : the complete core: ROM loads, saves, packs, resets, as MiSTer does them
#   asic    : register access, RAM banking, protection (ASIC9, ASIC1)
#   ssd, keyboard, codec, condor : the smaller blocks
#   v20     : CPU against recordings of a real NEC V20 (sim/fetch_v20_tests.sh)
#   v20irq  : the same with an interrupt arriving at a random moment
#   v20trap : the same single-stepped with the break flag, and interrupt priority
#
# Whole machines, which need your own ROM file (built only, see docs):
#   psion   : Series 3a, Pocket Book II, Series 3c
#   psionmx : Series 3mx at its own clock
#   psion3  : Series 3, 3s, Pocket Book
#
# The VHDL CPU is converted to Verilog with GHDL on every build.
set -e
SRC="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${PSION_BUILD_DIR:-/tmp/psionbuild}"
mkdir -p "$BUILD"
if [ -z "$PSION_SYNCED" ]; then
  rsync -a --delete "$SRC/rtl/" "$BUILD/rtl/"
  rsync -a "$SRC/sim/" "$BUILD/sim/"
fi
cd "$BUILD/sim"

ghdl_v30() {
  [ -z "$PSION_SYNCED" ] || return 0
  rm -rf ghdl_v30 && mkdir -p ghdl_v30
  (cd ghdl_v30 && cp ../../rtl/V30/*.vhd . && \
   ghdl -a --std=08 registerpackage.vhd bus_savestates.vhd reg_savestates.vhd \
        export.vhd divider.vhd cpu.vhd && \
   ghdl synth --std=08 --out=verilog cpu > ../v30_ghdl.v)
}

icarus() {   # top, files...
  top=$1; shift
  rm -f "$top.vvp"
  if ! iverilog -g2012 -s "$top" -o "$top.vvp" "$@" > "$top.log" 2>&1; then cat "$top.log"; return 1; fi
  grep -v "sorry:\|Static variable" "$top.log" || true
  vvp -N "$top.vvp"
}

qip() {      # simulation finds modules by name, Quartus only through files.qip
  # (the PLLs are Quartus IP with .qip files of their own)
  sed -n 's/.*_FILE \(rtl[^ ]*[dv]\) *$/\1/p' "$SRC/files.qip" | sort > qip.txt
  (cd "$SRC" && find rtl -name '*.sv' -o -name '*.vhd') | sort > rtl.txt
  if ! diff rtl.txt qip.txt; then echo "files.qip does not match rtl/: FAIL"; return 1; fi
}

lint() {     # define or empty
  # Framework pins this core has no use for; any other open pin is a mistake.
  open='joystick_\|paddle_\|spinner_\|ps2_kbd_\|ps2_mouse\|direct_video\|video_rotated\|new_vmode\|status_in\|status_set\|info\|ioctl_upload\|ioctl_din\|ioctl_rd\|ioctl_file_ext\|sdram_sz\|EXT_BUS\|RTC\|uart_'
  verilator --lint-only -Wall -Wno-fatal -Wno-PROCASSINIT -Wno-SIMILARNAME -Wno-PROCASSWIRE -DVERILATOR_LINT $1 --top-module emu \
    -I"$SRC" -I. -y ../rtl -y "$SRC/sys" lint_stubs.v v30_ghdl.v altddio_out_sim.v \
    "$SRC/sys/hq2x.sv" "$SRC/Psion.sv" > "lint$1.log" 2>&1 || { tail -5 "lint$1.log"; echo "lint ${1:-standard}: FAIL"; return 1; }
  # The framework in sys/, the converted CPU and deliberately open pins are not ours to fix.
  grep "^%" "lint$1.log" | grep -v "/sys/\|v30_ghdl\|altddio\|lint_stubs\|PINCONNECTEMPTY\|gamma_bus\|UNUSED\|DECLFILENAME\|TIMESCALE" \
    | grep -v "PINMISSING: .*Psion.sv.*'\($open\)" > "lint$1.txt" || true
  if [ -s "lint$1.txt" ]; then echo "lint ${1:-standard}: FAIL"; cut -c1-200 "lint$1.txt"; return 1; fi
  echo "lint ${1:-standard}: PASS"
}

V20="${PSION_V20_DIR:-$BUILD/v20}"
v20() {      # tests per file, extra arguments: six processes over all opcode files
  n=$1; shift
  [ -f "$V20/metadata.json" ] || { echo "run sim/fetch_v20_tests.sh first"; return 1; }
  verilator --cc --exe --build -O3 -j 4 --top-module cpu v30_ghdl.v v20_suite.cpp \
    -o v20_suite --Mdir "obj_v20$1" -LDFLAGS -lz -CFLAGS -O2 \
    -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0 > "v20$1.log" 2>&1
  rm -f "v20$1".out.*
  for i in 0 1 2 3 4 5; do
    ls "$V20"/*.MOO.gz | awk -v i=$i 'NR%6==i' |
      xargs "./obj_v20$1/v20_suite" --meta "$V20/metadata.json" --limit "$n" --verbose 1 "$@" > "v20$1.out.$i" &
  done
  wait
  grep -h "^FAIL\|NO TESTS" "v20$1".out.* && return 1
  awk '/^RESULT/ {t+=$2; f+=$4; s++} END {printf "V20 recordings%s: %d instructions, %d failures\n", x, t, f; exit !(s==6 && t>0 && f==0)}' \
    x="$1" "v20$1".out.*
}

case "${1:-check}" in
  check)
    ghdl_v30
    export PSION_SYNCED=1
    list="lint sdram memtest memreal memrealmx dma top asic ssd keyboard codec condor"
    [ -f "$V20/metadata.json" ] && list="$list v20" || echo "v20: skipped, run sim/fetch_v20_tests.sh first"
    # Asked for by name and not there is a failure, not a skip.
    if [ -n "$PSION_V20_DIR" ] && [ ! -f "$V20/metadata.json" ]; then echo "CHECKS FAILED"; exit 1; fi
    fail=0; pids=""
    for t in $list; do "$SRC/sim/build.sh" $t > "check.$t" 2>&1 & pids="$pids $!:$t"; done
    for p in $pids; do
      t=${p#*:}
      if wait ${p%%:*}; then tail -1 "check.$t"; else fail=1; echo "$t: FAIL"; tail -20 "check.$t"; fi
    done
    if [ -f "$V20/metadata.json" ]; then "$SRC/sim/build.sh" v20irq || fail=1; "$SRC/sim/build.sh" v20trap || fail=1; fi
    [ $fail = 0 ] && echo "ALL CHECKS PASSED" || { echo "CHECKS FAILED"; exit 1; }
    ;;
  lint)
    qip
    ghdl_v30
    lint "" & a=$!; lint -DPSION_MX & b=$!; lint -DPSION_ORIGINAL & c=$!
    wait $a; wait $b; wait $c
    echo "lint: three builds PASS"
    ;;
  v20)     ghdl_v30; v20 "${2:-300}" ;;
  v20irq)  ghdl_v30; v20 "${2:-200}" --irq ;;
  v20trap) ghdl_v30; v20 "${2:-100}" --trap --priority ;;
  sdram)
    one() {
      iverilog -g2012 -s tb_sdram_timing -Ptb_sdram_timing.CLK_KHZ=$1 -Ptb_sdram_timing.CL=$2 \
        -Ptb_sdram_timing.PAD_OUT=$3 -Ptb_sdram_timing.PAD_IN=$4 -o "sdram.$1.$3.$4" \
        tb_sdram_timing.sv ../rtl/sdram.sv altddio_out_sim.v &&
        vvp -N "sdram.$1.$3.$4"
    }
    pids=""
    for p in "2.0 0.8" "3.0 1.5" "4.0 1.5" "5.0 2.0"; do
      one 73728 3 $p & pids="$pids $!"; one 110592 3 $p & pids="$pids $!"
    done
    for p in $pids; do wait $p; done
    echo "sdram: 8 delay corners PASS"
    ;;
  m0)
    ghdl_v30
    verilator --cc --exe --build -O3 -j 4 --top-module cpu \
      v30_ghdl.v v30_m0.cpp -o v30_m0 --Mdir obj_m0 \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    echo "built: $BUILD/sim/obj_m0/v30_m0"
    ;;
  unit)
    ghdl_v30
    verilator --cc --exe --build -O3 -j 4 --top-module cpu \
      v30_ghdl.v v30_unit.cpp -o v30_unit --Mdir obj_unit \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    echo "built: $BUILD/sim/obj_unit/v30_unit"
    ;;
  memtest)
    verilator --cc --exe --build -O3 -j 4 --top-module tb_mem \
      -y ../rtl tb_mem.sv sdram_sim.sv mem_test.cpp -o mem_test --Mdir obj_memtest \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    ./obj_memtest/mem_test
    ;;
  memreal)
    verilator --cc --exe --build -O3 -j 4 --top-module tb_mem \
      -CFLAGS -DPSION_PIN_SDRAM -y ../rtl tb_mem_real.sv sdram_chip_beh.sv \
      altddio_out_sim.v ../rtl/sdram.sv mem_test.cpp -o mem_test --Mdir obj_memreal \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    ./obj_memreal/mem_test
    ;;
  memrealmx)
    verilator --cc --exe --build -O3 -j 4 --top-module tb_mem -GMX_MODE=1 \
      -CFLAGS -DPSION_PIN_SDRAM -y ../rtl tb_mem_real.sv sdram_chip_beh.sv \
      altddio_out_sim.v ../rtl/sdram.sv mem_test.cpp -o mem_test --Mdir obj_memrealmx \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    ./obj_memrealmx/mem_test
    ;;
  codec)
    verilator --cc --exe --build -O3 -j 4 --top-module tb_codec \
      -y ../rtl tb_codec.sv codec_test.cpp -o codec_test --Mdir obj_codectest \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    ./obj_codectest/codec_test
    ;;
  asic)
    icarus tb_asic9_ram tb_asic9_ram.sv ../rtl/psion_asic9.sv
    icarus tb_asic_io tb_asic_io.sv ../rtl/psion_asic9.sv ../rtl/psion_asic1.sv ;;
  keyboard) icarus tb_keyboard tb_keyboard.sv ../rtl/psion_keyboard.sv ../rtl/psion3_keyboard.sv ;;
  condor)   icarus tb_condor tb_condor.sv ../rtl/psion_condor.sv ;;
  ssd)      icarus tb_ssd_door tb_ssd_door.sv ../rtl/psion_ssd.sv ;;
  top)
    # The real Psion.sv, for both kinds of machine, with MiSTer's side modelled.
    one() {   # name, define
      verilator --binary --timing -O3 -j 3 --top-module tb_top $2 -I"$SRC" -I. -y ../rtl \
        tb_top.sv sdram_chip_beh.sv altddio_out_sim.v v30_ghdl.v "$SRC/Psion.sv" -o top --Mdir obj_top$1 \
        --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
        > top$1.log 2>&1 || { tail -20 top$1.log; return 1; }
    }
    ghdl_v30
    one 3a "" & a=$!; one 3 -DPSION_ORIGINAL & b=$!
    wait $a; wait $b
    ./obj_top3a/top & a=$!; ./obj_top3/top & b=$!; ./obj_top3/top +damaged & c=$!
    wait $a; wait $b; wait $c
    echo "top: both machines PASS" ;;
  dma)
    # Tens of millions of clocks: compiled, and in two halves side by side.
    half() {   # name, parameters
      verilator --binary --timing -O3 -j 2 --top-module tb_block_dma $2 tb_block_dma.sv \
        ../rtl/psion_block_dma.sv ../rtl/psion_dpram.sv -o dma --Mdir obj_dma$1 \
        -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD > dma$1.log 2>&1 || { tail -20 dma$1.log; return 1; }
      ./obj_dma$1/dma
    }
    half ram "" & a=$!; half packs "-GPACKS=1 -GRAM_BLOCKS=1024" & b=$!
    wait $a; wait $b
    echo "dma: both halves PASS" ;;
  psion)
    ghdl_v30
    # Full machine over the REAL psion_mem arbiter + behavioral SDRAM model
    # (ROM / scalable RAM / SSD packs all in the SDRAM model, like hardware).
    verilator --cc --exe --build -O3 -j 4 --top-module psion_sim_top \
      -y ../rtl v30_ghdl.v psion_sim_top.sv sdram_sim.sv psion_main.cpp -o psion_sim \
      --Mdir obj_psion -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    echo "built: $BUILD/sim/obj_psion/psion_sim"
    ;;
  psionmx)
    ghdl_v30
    verilator --cc --exe --build -O3 -j 4 --top-module psion_sim_top \
      -GMASTER_HZ=110592000 -GMX_CAPABLE=1 \
      -y ../rtl v30_ghdl.v psion_sim_top.sv sdram_sim.sv psion_main.cpp -o psion_sim \
      --Mdir obj_psionmx -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    echo "built: $BUILD/sim/obj_psionmx/psion_sim"
    ;;
  psion3)
    ghdl_v30
    verilator --cc --exe --build -O3 -j 4 --top-module psion_sim_top \
      -CFLAGS -DPSION3_ORIGINAL -y ../rtl v30_ghdl.v psion3_sim_top.sv \
      sdram_sim.sv psion_main.cpp -o psion_sim --Mdir obj_psion3 \
      -Wno-fatal -Wno-TIMESCALEMOD --x-assign 0 --x-initial 0
    echo "built: $BUILD/sim/obj_psion3/psion_sim"
    ;;
  *) echo "unknown target $1"; exit 2;;
esac
