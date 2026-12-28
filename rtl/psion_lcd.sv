//============================================================================
//  Psion Series 3a for MiSTer — LCD scan-out + video timing
//
//  ASIC9 scans a two-bitplane framebuffer out of physical RAM at 0x0400
//  (a9.cpp:1168-1194): mono plane at 0x0400, grey plane at 0x0400+size.
//  Geometry from A9WLcdSize: width = ([15:11]+1)*32 px, size = ([10:0]+1)*16
//  bytes per plane; the 3a panel is 480x160 (0x7257: width 480, size 9600,
//  stride 60). Bit order is LSB-first (bit0 = leftmost). Plane combine
//  (a9.cpp:1185): mono ? pen1(black) : grey ? pen2(mid) : pen0(paper).
//
//  Raster (self-authored; MAME has no timing): ce_pix = 12.288 MHz, 2x-wide
//  pixels like the NC core (960 active of 1120 total) x 166 lines = 66.10 Hz
//  against the machine's nominal 66 Hz.
//
//  Fetch: per-line burst copy into a 60-word line buffer during the previous
//  line's blanking (RAM port B, one word per clk) — scan-out never touches
//  RAM directly, so timing is trivially met.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_lcd
(
	input             clk,           // 36.864 MHz
	input             ce_pix,        // 12.288 MHz

	input             lcd_enable,    // A9WControl b10; 0 = pen0 whole frame
	input      [15:0] lcd_size,      // A9WLcdSize
	input       [1:0] palette,       // 0 authentic, 1 paper, 2 green, 3 amber
	input       [1:0] lcd_grid,      // dot-matrix grid: 0 off, 1..3 intensity

	// RAM port B (word read)
	output reg [17:0] vram_addr,     // word address
	input      [15:0] vram_q,

	output reg        hsync,
	output reg        vsync,
	output reg        hblank,
	output reg        vblank,
	output      [7:0] r,
	output      [7:0] g,
	output      [7:0] b
);

// 960 output px = 480 native x2; 166 total lines (160 active) @ 66.10 Hz
localparam H_TOTAL  = 1120;
localparam H_ACTIVE = 960;
localparam HS_START = 1004;
localparam HS_END   = 1100;
localparam V_TOTAL  = 166;
localparam V_ACTIVE = 160;
localparam VS_START = 161;
localparam VS_END   = 163;

// geometry from A9WLcdSize (registered against mid-line changes)
reg [15:0] size_bytes;    // bytes per plane, up to 32KB
reg [6:0]  stride_w;      // words per line = width/16, up to 64
always @(posedge clk) begin
	size_bytes <= ({5'd0, lcd_size[10:0]} + 16'd1) << 4;
	stride_w   <= ({2'd0, lcd_size[15:11]} + 7'd1) << 1;
end

// framebuffer word base = 0x0400 >> 1; grey plane = base + size/2 words
localparam [17:0] FB_BASE_W = 18'h0200;
wire [17:0] grey_base_w = FB_BASE_W + {3'd0, size_bytes[15:1]};

// ------------------------------------------------------------ raster counters
// Keep raster timing alive while firmware reset is asserted (ROM/profile/save
// loading). MiSTer needs valid sync during those potentially long transfers,
// and deterministic FPGA power-up values make the pre-boot frame capturable.
reg [10:0] hcnt = 0;
reg  [7:0] vcnt = 0;

// ------------------------------------------------- line buffer (mono + grey)
// linebuf[0..29] = mono words, linebuf[30..59] = grey words of the line being
// displayed; refilled for the next line during horizontal blanking, one word
// per clk (62 clks total, against ~480 clks of blank).
reg [15:0] linebuf[0:63];

// fetch FSM with a 2-stage capture pipeline (vram_addr is registered here,
// the BRAM registers its read, so data for index i arrives 2 edges later)
reg  [5:0] fetch_idx;      // 0..59 word to address next; 63 = idle
reg  [5:0] cap1, cap2;     // indices in flight (63 = none)
reg  [7:0] fetch_line;
wire [7:0] next_line = (vcnt == V_TOTAL-1) ? 8'd0 : vcnt + 8'd1;
wire [17:0] line_off = {10'd0, fetch_line} * {11'd0, stride_w};   // full-width product

always @(posedge clk) begin
	// capture stage
	if (cap2 != 6'd63) linebuf[cap2] <= vram_q;
	cap2 <= cap1;
	cap1 <= 6'd63;

	// address stage (line_off is widened OUTSIDE the expression: a product
	// inside a concatenation is self-determined and would truncate to 8 bits)
	if (fetch_idx != 6'd63) begin
		if (fetch_idx < 6'd30)
			vram_addr <= FB_BASE_W  + line_off + {12'd0, fetch_idx};
		else
			vram_addr <= grey_base_w + line_off + {12'd0, fetch_idx} - 18'd30;
		cap1      <= fetch_idx;
		fetch_idx <= (fetch_idx == 6'd59) ? 6'd63 : fetch_idx + 1'd1;
	end

	// raster + fetch kick
	if (ce_pix) begin
		hcnt <= hcnt + 1'd1;
		if (hcnt == H_TOTAL-1) begin
			hcnt <= 0;
			vcnt <= (vcnt == V_TOTAL-1) ? 8'd0 : vcnt + 8'd1;
		end
		if (hcnt == H_ACTIVE) begin   // active part just ended: fetch next line
			fetch_idx  <= 0;
			fetch_line <= (next_line < V_ACTIVE) ? next_line : 8'd0;
		end
	end
end

// ------------------------------------------------------------------ scan-out
// native pixel x = hcnt/2 (2x-wide output px); word = x/16, bit = x%16.
// LSB-first across the little-endian word: bit0 of the low byte is the
// leftmost pixel of the byte pair — plain [15:0] bit indexing.
wire [9:0]  nx     = hcnt[10:1];
wire [15:0] mono_w = linebuf[nx[9:4]];          // words 0..29
wire [15:0] grey_w = linebuf[6'd30 + nx[9:4]];  // words 30..59

reg mono_px, grey_px, grid_gap;
always @(posedge clk) if (ce_pix) begin
	mono_px  <= mono_w[nx[3:0]] & lcd_enable;
	grey_px  <= grey_w[nx[3:0]] & lcd_enable;
	grid_gap <= hcnt[0];

	hblank <= (hcnt >= H_ACTIVE);
	vblank <= (vcnt >= V_ACTIVE);
	hsync  <= (hcnt >= HS_START && hcnt < HS_END);
	vsync  <= (vcnt >= VS_START && vcnt < VS_END);
end

// ------------------------------------------------------------------ palette
// pen0 = paper, pen1 = black (mono wins), pen2 = mid grey (a9.cpp:1185,
// palette 3a.cpp:460-471)
reg [23:0] pen0, pen1, pen2;
always @(*) begin
	case (palette)
		2'd1:    begin pen0 = 24'hE8_E8_E8; pen1 = 24'h20_20_20; pen2 = 24'h84_84_84; end // paper
		2'd2:    begin pen0 = 24'h7B_C8_7B; pen1 = 24'h10_30_10; pen2 = 24'h46_7C_46; end // green
		2'd3:    begin pen0 = 24'hE8_A8_20; pen1 = 24'h40_28_00; pen2 = 24'h94_68_10; end // amber
		default: begin pen0 = 24'hBE_DC_BE; pen1 = 24'h4C_55_44; pen2 = 24'h99_AA_88; end // authentic
	endcase
end

wire [23:0] rgb = mono_px ? pen1 : grey_px ? pen2 : pen0;

// dot-matrix grid: darken the right sub-pixel of each 2x-wide cell
function [7:0] gridden(input [7:0] v, input [1:0] amt);
	case (amt)
		2'd1: gridden = v - (v >> 3);
		2'd2: gridden = v - (v >> 2);
		2'd3: gridden = v - (v >> 2) - (v >> 3);
		default: gridden = v;
	endcase
endfunction

wire de  = ~(hblank | vblank);
wire dim = grid_gap & |lcd_grid;
assign r = de ? (dim ? gridden(rgb[23:16], lcd_grid) : rgb[23:16]) : 8'd0;
assign g = de ? (dim ? gridden(rgb[15:8],  lcd_grid) : rgb[15:8])  : 8'd0;
assign b = de ? (dim ? gridden(rgb[7:0],   lcd_grid) : rgb[7:0])   : 8'd0;

endmodule
