//============================================================================
//  Original Series 3 240x80 one-bit LCD, scaled 4x2 to MiSTer's 960x160 seam
//============================================================================

module psion3_lcd
(
	input             clk,
	input             ce_pix,
	input             lcd_enable,
	input      [15:0] lcd_size,
	input       [1:0] palette,
	input       [1:0] lcd_grid,
	output reg [13:0] vram_addr,
	input      [15:0] vram_q,
	output reg        hsync,
	output reg        vsync,
	output reg        hblank,
	output reg        vblank,
	output      [7:0] r,
	output      [7:0] g,
	output      [7:0] b
);

localparam [10:0] H_TOTAL=11'd1120, H_ACTIVE=11'd960,
                  HS_START=11'd1004, HS_END=11'd1100;
localparam  [7:0] V_TOTAL=8'd166, V_ACTIVE=8'd160,
                  VS_START=8'd161, VS_END=8'd163;
localparam [13:0] FB_BASE_W=14'h0200; // byte address 0x0400

reg [10:0] hcnt;
reg  [7:0] vcnt;
reg [15:0] linebuf[0:15];
reg  [4:0] fetch_idx, cap1, cap2;
reg  [6:0] fetch_line;
wire [7:0] next_line = (vcnt==V_TOTAL-1'd1) ? 8'd0 : vcnt+1'd1;
// ASIC1's programmed line width includes invisible padding.  The Series 3
// firmware uses a 256-pixel (16-word) memory stride for its 240 visible pixels;
// MAME likewise advances by A1LcdSize width/8 after displaying only 30 bytes.
// A1LcdSize encodes the width in units of 32 pixels, so each encoded unit is
// two of our 16-bit shadow-RAM words.
wire [6:0] stride_w = ({2'b00,lcd_size[14:10]} + 7'd1) << 1;
wire [13:0] line_offset = fetch_line * stride_w;
wire [13:0] line_base = FB_BASE_W + line_offset;

always @(posedge clk) begin
	if (cap2 != 5'd31) linebuf[cap2[3:0]] <= vram_q;
	cap2<=cap1; cap1<=5'd31;
	if (fetch_idx != 5'd31) begin
		vram_addr<=line_base+{9'd0,fetch_idx};
		cap1<=fetch_idx;
		fetch_idx <= (fetch_idx==5'd14) ? 5'd31 : fetch_idx+1'd1;
	end
	if (ce_pix) begin
		hcnt<=hcnt+1'd1;
		if (hcnt==H_TOTAL-1'd1) begin
			hcnt<=11'd0;
			vcnt <= (vcnt==V_TOTAL-1'd1) ? 8'd0 : vcnt+1'd1;
		end
		if (hcnt==H_ACTIVE) begin
			fetch_idx<=5'd0;
			fetch_line <= (next_line<V_ACTIVE) ? next_line[7:1] : 7'd0;
		end
	end
end

wire [8:0] nx = hcnt[10:2];
wire [15:0] pixels = linebuf[nx[7:4]];
reg ink, grid_gap;
always @(posedge clk) if (ce_pix) begin
	ink <= pixels[nx[3:0]] & lcd_enable;
	grid_gap <= (hcnt[1:0]==2'b11) | vcnt[0];
	hblank <= hcnt>=H_ACTIVE;
	vblank <= vcnt>=V_ACTIVE;
	hsync <= hcnt>=HS_START && hcnt<HS_END;
	vsync <= vcnt>=VS_START && vcnt<VS_END;
end

reg [23:0] paper, black;
always @(*) begin
	case (palette)
		2'd1: begin paper=24'hE8E8E8; black=24'h202020; end
		2'd2: begin paper=24'h7BC87B; black=24'h103010; end
		2'd3: begin paper=24'hE8A820; black=24'h402800; end
		default: begin paper=24'hAAB4A0; black=24'h504B32; end
	endcase
end
wire [23:0] rgb=ink?black:paper;
function [7:0] gridden(input [7:0] v,input [1:0] amt);
	case(amt)
		1: gridden=v-(v>>3);
		2: gridden=v-(v>>2);
		3: gridden=v-(v>>2)-(v>>3);
		default: gridden=v;
	endcase
endfunction
wire de=~(hblank|vblank);
wire dim=grid_gap && |lcd_grid;
assign r=de?(dim?gridden(rgb[23:16],lcd_grid):rgb[23:16]):8'd0;
assign g=de?(dim?gridden(rgb[15:8],lcd_grid):rgb[15:8]):8'd0;
assign b=de?(dim?gridden(rgb[7:0],lcd_grid):rgb[7:0]):8'd0;

initial begin hcnt=0; vcnt=0; fetch_idx=0; cap1=31; cap2=31; fetch_line=0; end
endmodule
