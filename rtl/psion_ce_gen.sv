//============================================================================
//  Psion Series 3a for MiSTer — clock-enable generation
//
//  clk_sys is 36.864 MHz for ASIC9 builds and 110.592 MHz for ASIC9MX builds.
//  The V30MZ core is
//  paced WonderSwan-style by a (ce, ce_4x) pair: ce_4x is the micro/bus tick,
//  ce the instruction-cycle tick, and the core requires >= 4 ce_4x per ce.
//
//    ce_4x   : every clk while the memory subsystem is ready; a mem_stall
//              freezes it (and ce, and the accumulator), so SDRAM latency is
//              invisible to the CPU (WonderSwan's fastforward->normal trick).
//    ce_cpu  : fractional accumulator, average exactly CPU_HZ (7.68 MHz for
//              the 3a; 4.8 clk period => >=4 ce_4x between pulses).
//    ce_pix  : exactly 12.288 MHz (2x-wide pixels, psion_lcd)
//    ce_32k  : exactly 32768 Hz (watch-crystal domain: tick/RTC/watchdog)
//    ce_frc  : exactly 512 kHz
//    ce_snd  : exactly 8 kHz
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_ce_gen #(
	parameter integer CLK_HZ = 36_864_000,
	parameter integer CPU_HZ = 7_680_000,
	parameter bit MX_CAPABLE = 0
)
(
	input        clk,
	input        reset,
	input        mem_stall,    // freeze the CPU pair while memory is busy
	input        mx_mode,      // V30MX 27.648 MHz when built from 110.592 MHz

	output reg   ce_cpu,       // "ce" to the V30MZ core
	output reg   ce_4x,
	output reg   ce_pix,
	output reg   ce_32k,
	output reg   ce_frc,
	output reg   ce_snd
);

// CPU pair: ce_4x every un-stalled clk; ce_cpu from a fractional accumulator
// advanced only on ce_4x ticks so a stall stretches the instruction evenly.
// ce_cpu is asserted co-incident with a ce_4x tick (the core requires it).
localparam integer CLK_HZ_INT = CLK_HZ;
localparam [27:0] CLK_HZ_28 = CLK_HZ_INT[27:0];
localparam integer CPU_HZ_INT = CPU_HZ;
localparam [27:0] CPU_HZ_28 = CPU_HZ_INT[27:0];
wire [27:0] cpu_hz = (MX_CAPABLE && mx_mode) ? 28'd27_648_000 : CPU_HZ_28;
reg  [27:0] cpu_acc;
always @(posedge clk) begin
	ce_4x  <= 0;
	ce_cpu <= 0;
	if (!mem_stall) begin
		ce_4x <= 1;
		cpu_acc <= cpu_acc + cpu_hz;
		if (cpu_acc >= (CLK_HZ_28 - cpu_hz)) begin
			cpu_acc <= cpu_acc - (CLK_HZ_28 - cpu_hz);
			ce_cpu  <= 1;
		end
	end
	if (reset) begin
		cpu_acc <= 0;
		ce_4x   <= 0;
		ce_cpu  <= 0;
	end
end

// Pixel: exact integer division (free-running; the LCD raster never stalls).
localparam integer PIX_DIV = CLK_HZ / 12_288_000;
localparam integer PIX_LAST_INT = PIX_DIV - 1;
localparam [3:0] PIX_LAST = PIX_LAST_INT[3:0];
reg [3:0] pix_cnt = 0;
always @(posedge clk) begin
	ce_pix <= 0;
	pix_cnt <= pix_cnt + 1'd1;
	if (pix_cnt == PIX_LAST) begin
		pix_cnt <= 0;
		ce_pix  <= 1;
	end
end

// 32768 Hz: /1125 at 36.864MHz, /3375 at 110.592MHz (exact).
localparam integer C32K_DIV = CLK_HZ / 32_768;
localparam integer C32K_LAST_INT = C32K_DIV - 1;
localparam [11:0] C32K_LAST = C32K_LAST_INT[11:0];
reg [11:0] c32k;
always @(posedge clk) begin
	ce_32k <= 0;
	c32k <= c32k + 1'd1;
	if (c32k == C32K_LAST) begin
		c32k   <= 0;
		ce_32k <= 1;
	end
	if (reset) c32k <= 0;
end

// 512 kHz: exact integer division.
localparam integer FRC_DIV = CLK_HZ / 512_000;
localparam integer FRC_LAST_INT = FRC_DIV - 1;
localparam [7:0] FRC_LAST = FRC_LAST_INT[7:0];
reg [7:0] cfrc;
always @(posedge clk) begin
	ce_frc <= 0;
	cfrc <= cfrc + 1'd1;
	if (cfrc == FRC_LAST) begin
		cfrc   <= 0;
		ce_frc <= 1;
	end
	if (reset) cfrc <= 0;
end

// 8 kHz: exact integer division.
localparam integer SND_DIV = CLK_HZ / 8_000;
localparam integer SND_LAST_INT = SND_DIV - 1;
localparam [13:0] SND_LAST = SND_LAST_INT[13:0];
reg [13:0] csnd;
always @(posedge clk) begin
	ce_snd <= 0;
	csnd <= csnd + 1'd1;
	if (csnd == SND_LAST) begin
		csnd   <= 0;
		ce_snd <= 1;
	end
	if (reset) csnd <= 0;
end

endmodule
