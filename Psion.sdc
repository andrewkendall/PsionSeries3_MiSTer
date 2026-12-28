derive_pll_clocks
derive_clock_uncertainty

# Standard/classic images use 36.864 MHz clk_sys and phase-aligned 73.728 MHz
# clk_sdram.  The dedicated MX image uses two phase-aligned 110.592 MHz PLL
# outputs.  Both clocks always come from one PLL, so every internal crossing is
# a related-clock path analysed by TimeQuest. No blanket V30 multicycle
# exception is used: that would also relax non-CE-gated paths.

# SDRAM chip interface. SDRAM_CLK is a DDIO-forwarded inverted clk_sdram, so
# command/write data launch on a fabric rising edge and reach the chip at the
# following SDRAM_CLK rising edge.
# CAS latency 3 is used at both speeds: tAC is then 5.4 ns for every common grade
# (at CL2 some -6A parts need 7.5 ns), and up to 0.8 ns of board: 6.2. Data is held
# 3.0 ns with a 50 pF load and 1.8 ns with none. The FPGA pin and the traces are at
# least 12 pF, which adds 0.3 ns, and the traces delay it at least 0.5 ns: 2.6.
# The chip's clock is output 1 of rtl/pll. rtl/pll_mx has one output for everything:
# a second one, even a shifted copy, costs more in clock uncertainty than it gains.
set sdram_pll_pin [get_pins -nowarn -compatibility_mode \
    {*|pll|pll_inst|altera_pll_i|*[1].*|divclk}]
if {[get_collection_size $sdram_pll_pin] == 0} {
    set sdram_pll_pin [get_pins -nowarn -compatibility_mode \
        {*|pll|pll_inst|altera_pll_i|*[0].*|divclk}]
}
create_generated_clock -name SDRAM_CLK \
    -source $sdram_pll_pin -invert [get_ports {SDRAM_CLK}]

set_input_delay -max -clock SDRAM_CLK 6.2 [get_ports {SDRAM_DQ[*]}]
set_input_delay -min -clock SDRAM_CLK 2.6 [get_ports {SDRAM_DQ[*]}]

# rtl/sdram.sv captures at 73.728 MHz on the falling edge one clock after the
# chip launches the data: the default relationship, no exception. At 110.592 MHz
# it captures on the rising edge 1.5 clocks after the launch, where the default
# would be 0.5; hold stays at its default, against the next beat.
set cap_fall [get_registers -nowarn {*|sdram:sdram|*dq_cap[*]}]
set cap_rise [get_registers -nowarn {*|sdram:sdram|dq_in[*]}]
if {[get_collection_size $cap_fall] == 0} {
    set_multicycle_path -setup 2 -from [get_ports {SDRAM_DQ[*]}] -to $cap_rise
}
# test/report_timing.tcl checks that all 16 capture registers were matched.

set_output_delay -max -clock SDRAM_CLK  1.6 [get_ports {SDRAM_DQ[*] SDRAM_A[*] SDRAM_BA[*] SDRAM_DQML SDRAM_DQMH SDRAM_nRAS SDRAM_nCAS SDRAM_nWE}]
set_output_delay -min -clock SDRAM_CLK -0.9 [get_ports {SDRAM_DQ[*] SDRAM_A[*] SDRAM_BA[*] SDRAM_DQML SDRAM_DQMH SDRAM_nRAS SDRAM_nCAS SDRAM_nWE}]
