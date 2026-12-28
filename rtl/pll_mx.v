// Dedicated Series 3mx clock generator.
// 50 MHz reference -> 110.592 MHz machine and SDRAM clocks, phase aligned.
`timescale 1ns/10ps
module pll_mx(
	input  wire refclk,
	input  wire rst,
	output wire outclk_0,
	output wire outclk_1,
	output wire outclk_2,    // 282 ps late (one eighth of a VCO period), for SDRAM_CLK
	output wire locked
);
	wire mx_clock;
	pll_mx_core pll_inst(
		.refclk(refclk), .rst(rst),
		.outclk_0(mx_clock), .outclk_1(outclk_2), .locked(locked)
	);
	// The machine and SDRAM deliberately share one phase-aligned 110.592 MHz
	// clock. Requesting two identical PLL outputs lets Quartus merge one output
	// counter after synthesis, which left the hand-written IP's duplicate output
	// ambiguous in the hardware image. Fan out the one physical counter here.
	assign outclk_0 = mx_clock;
	assign outclk_1 = mx_clock;
endmodule

module pll_mx_core(
	input  wire refclk,
	input  wire rst,
	output wire outclk_0,
	output wire outclk_1,
	output wire locked
);
	altera_pll #(
		.fractional_vco_multiplier("true"),
		.reference_clock_frequency("50.0 MHz"),
		.operation_mode("direct"),
		.number_of_clocks(2),
		.output_clock_frequency0("110.592000 MHz"),
		.phase_shift0("0 ps"),
		.duty_cycle0(50),
		.output_clock_frequency1("110.592000 MHz"),
		.phase_shift1("282 ps"),
		.duty_cycle1(50),
		.output_clock_frequency2("0 MHz"),
		.phase_shift2("0 ps"),
		.duty_cycle2(50),
		.pll_type("General"),
		.pll_subtype("General")
	) altera_pll_i (
		.rst(rst),
		.outclk({outclk_1, outclk_0}),
		.locked(locked),
		.fboutclk(),
		.fbclk(1'b0),
		.refclk(refclk)
	);
endmodule
