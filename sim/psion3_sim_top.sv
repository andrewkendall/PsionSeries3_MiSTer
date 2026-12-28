// Original Series 3 simulation top.  It deliberately keeps the public module
// and seam names identical to psion_sim_top so the shared C++ harness can be
// compiled in PSION3_ORIGINAL mode.
module psion_sim_top(
	input clk,input init,input reset,input [2:0] machine_profile,input [10:0] ps2_key,
	output ce_pix_out,output hsync,output vsync,output hblank,output vblank,
	output [7:0] r,output [7:0] g,output [7:0] b,input [1:0] palette_sel,input [1:0] lcd_grid,
	output signed [15:0] audio,input save_rd,input [20:0] save_addr,output [7:0] save_dout,output sav_wait,
	input ssdA_mount,input [23:0] ssdA_size,input ssdA_protect,
	input ssdB_mount,input [23:0] ssdB_size,input ssdB_protect,
	output [7:0] post_code,output dbg_done,output [15:0] dbg_cs,output [15:0] dbg_ip,
	output [15:0] dbg_ax,output [7:0] dbg_op,output dbg_bad0f);

wire [19:0] rom_word_addr;wire rom_rd;wire [15:0]rom_q;wire rom_busy;
wire [19:0]ram_word_addr;wire ram_rd,ram_wr;wire [15:0]ram_din,ram_q;wire[1:0]ram_be;wire ram_busy;
wire[23:0]ssdA_addr,ssdB_addr;wire ssdA_rd,ssdA_wr,ssdB_rd,ssdB_wr;
wire[7:0]ssdA_din,ssdB_din,ssdA_q,ssdB_q;wire ssdA_valid,ssdB_valid;
wire[24:0]sd_addr;wire sd_we,sd_rd;wire[7:0]sd_din,sd_dout;wire sd_ready;

psion3_core core(.clk(clk),.reset(reset),.mem_lost(1'b0),.ram_256k(1'b1),
	.rom_word_addr(rom_word_addr),.rom_rd(rom_rd),.rom_q(rom_q),.rom_stall(rom_rd|rom_busy),
	.ram_word_addr(ram_word_addr),.ram_rd(ram_rd),.ram_wr(ram_wr),.ram_din(ram_din),.ram_be(ram_be),.ram_q(ram_q),.ram_busy(ram_busy),
	.ps2_key(ps2_key),.ce_pix_out(ce_pix_out),.hsync(hsync),.vsync(vsync),.hblank(hblank),.vblank(vblank),
	.r(r),.g(g),.b(b),.palette_sel(palette_sel),.lcd_grid(lcd_grid),.audio(audio),
	.save_rd(save_rd),.save_addr(save_addr),.save_dout(save_dout),.sav_wait(sav_wait),
	.fb_load_wr(1'b0),.fb_load_addr(15'd0),.fb_load_data(8'd0),
	.ssdA_addr(ssdA_addr),.ssdA_rd(ssdA_rd),.ssdA_wr(ssdA_wr),.ssdA_din(ssdA_din),.ssdA_q(ssdA_q),.ssdA_valid(ssdA_valid),
	.ssdA_mount(ssdA_mount),.ssdA_size(ssdA_size),.ssdA_protect(ssdA_protect),
	.ssdB_addr(ssdB_addr),.ssdB_rd(ssdB_rd),.ssdB_wr(ssdB_wr),.ssdB_din(ssdB_din),.ssdB_q(ssdB_q),.ssdB_valid(ssdB_valid),
	.ssdB_mount(ssdB_mount),.ssdB_size(ssdB_size),.ssdB_protect(ssdB_protect),
	.post_code(post_code),.dbg_done(dbg_done),.dbg_cs(dbg_cs),.dbg_ip(dbg_ip),.dbg_ax(dbg_ax),.dbg_op(dbg_op),.dbg_bad0f(dbg_bad0f));

psion_mem mem(.sdram_clk(clk),.init(init),.dl_active(1'b0),.dl_target(0),.dl_wr(1'b0),.dl_addr(0),.dl_data(0),.dl_wait(),
	.rom_rd(rom_rd),.rom_word_addr(rom_word_addr),.rom_q(rom_q),.rom_busy(rom_busy),
	.ram_rd(ram_rd),.ram_wr(ram_wr),.ram_word_addr(ram_word_addr),.ram_din(ram_din),.ram_be(ram_be),.ram_q(ram_q),.ram_busy(ram_busy),
	.ssdA_rd(ssdA_rd),.ssdA_wr(ssdA_wr),.ssdA_addr(ssdA_addr),.ssdA_din(ssdA_din),.ssdA_q(ssdA_q),.ssdA_valid(ssdA_valid),
	.ssdB_rd(ssdB_rd),.ssdB_wr(ssdB_wr),.ssdB_addr(ssdB_addr),.ssdB_din(ssdB_din),.ssdB_q(ssdB_q),.ssdB_valid(ssdB_valid),
	.bk_rd(1'b0), .bk_packB(1'b0), .bk_addr(23'd0), .bk_q(), .bk_valid(),
	.sd_addr(sd_addr),.sd_we(sd_we),.sd_rd(sd_rd),.sd_din(sd_din),.sd_dout(sd_dout),.sd_ready(sd_ready));
sdram_sim sdram(.init(init),.clk(clk),.addr(sd_addr),.dout(sd_dout),.din(sd_din),.we(sd_we),.rd(sd_rd),.ready(sd_ready));
endmodule
