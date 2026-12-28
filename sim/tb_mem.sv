//============================================================================
//  Testbench wrapper: psion_mem (SDRAM arbiter) + sdram_sim (behavioral SDRAM).
//  Exercises the ROM word-read path (two complete byte reads) and
//  the SSD byte ports against the real arbiter, so mem_test.cpp can check that
//  rom_q / ssdA_q come back correct, validating the sd_ready settle-counter.
//  Single clock: the arbiter freezes the (absent) CPU via busy,
//  so the 2x SDRAM-clock ratio is cosmetic for functional verification.
//============================================================================

module tb_mem
(
	input             clk,
	input             init,

	input             rom_rd,
	input      [19:0] rom_word_addr,
	output     [15:0] rom_q,
	output            rom_busy,

	input             ram_rd,
	input             ram_wr,
	input      [19:0] ram_word_addr,
	input      [15:0] ram_din,
	input       [1:0] ram_be,
	output     [15:0] ram_q,
	output            ram_busy,

	input             dl_active,
	input       [1:0] dl_target,
	input             dl_wr,
	input      [23:0] dl_addr,
	input       [7:0] dl_data,
	output            dl_wait,

	input             ssdA_rd,
	input             ssdA_wr,
	input      [23:0] ssdA_addr,
	input       [7:0] ssdA_din,
	output      [7:0] ssdA_q,
	output            ssdA_valid
);

wire [24:0] sd_addr;
wire        sd_we, sd_rd;
wire  [7:0] sd_din, sd_dout;
wire        sd_ready;

psion_mem mem
(
	.sdram_clk(clk),
	.init(init),
	.dl_active(dl_active), .dl_target(dl_target), .dl_wr(dl_wr),
	.dl_addr(dl_addr), .dl_data(dl_data), .dl_wait(dl_wait),
	.rom_rd(rom_rd), .rom_word_addr(rom_word_addr), .rom_q(rom_q), .rom_busy(rom_busy),
	.ram_rd(ram_rd), .ram_wr(ram_wr), .ram_word_addr(ram_word_addr), .ram_din(ram_din),
	.ram_be(ram_be), .ram_q(ram_q), .ram_busy(ram_busy),
	.ssdA_rd(ssdA_rd), .ssdA_wr(ssdA_wr), .ssdA_addr(ssdA_addr), .ssdA_din(ssdA_din),
	.ssdA_q(ssdA_q), .ssdA_valid(ssdA_valid),
	.ssdB_rd(1'b0), .ssdB_wr(1'b0), .ssdB_addr(24'd0), .ssdB_din(8'd0),
	.ssdB_q(), .ssdB_valid(),
	.bk_rd(1'b0), .bk_packB(1'b0), .bk_addr(23'd0), .bk_q(), .bk_valid(),
	.sd_addr(sd_addr), .sd_we(sd_we), .sd_rd(sd_rd),
	.sd_din(sd_din), .sd_dout(sd_dout), .sd_ready(sd_ready)
);

sdram_sim sdram
(
	.init(init), .clk(clk),
	.addr(sd_addr), .dout(sd_dout), .din(sd_din),
	.we(sd_we), .rd(sd_rd), .ready(sd_ready)
);

endmodule
