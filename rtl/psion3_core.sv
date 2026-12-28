//============================================================================
//  Original Psion Series 3 / 3s / Pocket Book machine core
//
//  V30H @ 3.84MHz + ASIC1 + ASIC2, direct 128/256KB RAM, 512KB ROM,
//  240x80 LCD and two SIBO SSD slots.  This is intentionally a separate
//  machine generation from the ASIC9 Series 3a-family core.
//============================================================================

module psion3_core
(
	input clk,input reset,input mem_lost,input ram_256k,
	output [19:0] rom_word_addr,output rom_rd,input [15:0] rom_q,input rom_stall,
	output [19:0] ram_word_addr,output ram_rd,output ram_wr,
	output [15:0] ram_din,output [1:0] ram_be,input [15:0] ram_q,input ram_busy,
	input [10:0] ps2_key,
	output ce_pix_out,output hsync,output vsync,output hblank,output vblank,
	output [7:0] r,output [7:0] g,output [7:0] b,input [1:0] palette_sel,input [1:0] lcd_grid,
	output signed [15:0] audio,
	input save_rd,input [20:0] save_addr,output [7:0] save_dout,output sav_wait,
	input fb_load_wr,input [14:0] fb_load_addr,input [7:0] fb_load_data, // battery RAM restore, first 32KB
	output [23:0] ssdA_addr,output ssdA_rd,output ssdA_wr,output [7:0] ssdA_din,
	input [7:0] ssdA_q,input ssdA_valid,input ssdA_mount,input [23:0] ssdA_size,input ssdA_protect,
	output [23:0] ssdB_addr,output ssdB_rd,output ssdB_wr,output [7:0] ssdB_din,
	input [7:0] ssdB_q,input ssdB_valid,input ssdB_mount,input [23:0] ssdB_size,input ssdB_protect,
	output [7:0] post_code,output dbg_done,output [15:0] dbg_cs,output [15:0] dbg_ip,
	output [15:0] dbg_ax,output [7:0] dbg_op,output dbg_bad0f
);

wire ce_cpu,ce_4x,ce_pix,ce_32k,ce_frc,ce_snd;
wire bus_read,bus_write;
wire ram_stall=bus_read|bus_write|ram_busy;
wire sibo_wait,ssdA_rx_busy,ssdB_rx_busy;   // a reply from an SSD pack is on its way
psion_ce_gen #(.CPU_HZ(3_840_000)) ce_gen(
	.clk(clk),.reset(reset),.mem_stall(rom_stall|ram_stall|sav_stall|sibo_wait),.mx_mode(1'b0),
	.ce_cpu(ce_cpu),.ce_4x(ce_4x),.ce_pix(ce_pix),.ce_32k(ce_32k),.ce_frc(ce_frc),.ce_snd(ce_snd));
assign ce_pix_out=ce_pix;

wire [1:0] bus_be; wire [19:0] bus_addr;
wire [15:0] bus_datawrite; reg [15:0] bus_dataread;
wire [7:0] io_din_cpu; wire [15:0] io_addr; wire io_rden,io_wren,io_second;
wire [7:0] io_dout_a1,io_dout_a2; wire io_sel_a2;
wire irq,nmi_l,poll_ready; wire [9:0] irq_vector;
cpu v30(
	.clk(clk),.ce(ce_cpu),.ce_4x(ce_4x),.reset(reset),.turbo(1'b0),.SLOWTIMING(1'b0),
	.cpu_idle(),.cpu_halt(),.cpu_irqrequest(),.cpu_prefix(),.dma_active(1'b0),.sdma_request(1'b0),.canSpeedup(),
	.bus_read(bus_read),.bus_write(bus_write),.bus_be(bus_be),.bus_addr(bus_addr),
	.bus_datawrite(bus_datawrite),.bus_dataread(bus_dataread),
	.irqrequest_in(irq),.irqvector_in(irq_vector),.nmi_in(nmi_l),.poll_ready(poll_ready),.dbg_bad0f(dbg_bad0f),
	.load_savestate(1'b0),.cpu_done(dbg_done),.cpu_export_reg_ax(dbg_ax),
	.cpu_export_reg_cs(dbg_cs),.cpu_export_reg_ip(dbg_ip),.cpu_export_opcodebyte_last(dbg_op),
	.RegBus_Din(io_din_cpu),.RegBus_Adr(io_addr),.RegBus_wren(io_wren),.RegBus_rden(io_rden),.RegBus_second(io_second),
	.RegBus_Dout(io_sel_a2?io_dout_a2:io_dout_a1),.sleep_savestate(1'b0),
	.SSBUS_Din(64'd0),.SSBUS_Adr(7'd0),.SSBUS_wren(1'b0),.SSBUS_rst(reset),.SSBUS_Dout());

wire [3:0] kbd_col_scan; wire [7:0] kbd_rows; wire on_key;
psion3_keyboard keyboard(.clk(clk),.reset(reset),.ps2_key(ps2_key),
	.col_scan(kbd_col_scan),.rows(kbd_rows),.on_key(on_key));

wire [7:0] sibo_frame; wire [1:0] sibo_ftype; wire sibo_tx_stb,sibo_rx_stb;
wire [7:0] sibo_ch_sel,ssdA_rx,ssdB_rx; wire ssdA_door,ssdB_door;
psion_ssd ssd_a(.clk(clk),.reset(reset),.sel(sibo_ch_sel[1]),.frame(sibo_frame),.ftype(sibo_ftype),
	.tx_stb(sibo_tx_stb),.rx_stb(sibo_rx_stb),.rx_data(ssdA_rx),.rx_busy(ssdA_rx_busy),.mem_addr(ssdA_addr),
	.mem_rd(ssdA_rd),.mem_wr(ssdA_wr),.mem_din(ssdA_din),.mem_q(ssdA_q),.mem_valid(ssdA_valid),
	.mount_stb(ssdA_mount),.img_size(ssdA_size),.img_protect(ssdA_protect),.door(ssdA_door));
psion_ssd ssd_b(.clk(clk),.reset(reset),.sel(sibo_ch_sel[2]),.frame(sibo_frame),.ftype(sibo_ftype),
	.tx_stb(sibo_tx_stb),.rx_stb(sibo_rx_stb),.rx_data(ssdB_rx),.rx_busy(ssdB_rx_busy),.mem_addr(ssdB_addr),
	.mem_rd(ssdB_rd),.mem_wr(ssdB_wr),.mem_din(ssdB_din),.mem_q(ssdB_q),.mem_valid(ssdB_valid),
	.mount_stb(ssdB_mount),.img_size(ssdB_size),.img_protect(ssdB_protect),.door(ssdB_door));

wire a2_irq,a2_nmi,frc_ovl,buzzer,buzzer_loud; wire lcd_enable; wire [15:0] lcd_size,lcd_control;
psion_asic2 asic2(.clk(clk),.reset(reset),.io_addr(io_addr),.io_din(io_din_cpu),
	.io_rden(io_rden),.io_wren(io_wren),.io_dout(io_dout_a2),.selected(io_sel_a2),
	.kbd_rows(kbd_rows),.kbd_col_scan(kbd_col_scan),.on_key(on_key),.sibo_slave_int(1'b0),
	.door_nmi(ssdA_door|ssdB_door),.expansion_nmi(1'b0),.frc_ovl(frc_ovl),
	.irq(a2_irq),.nmi(a2_nmi),.poll_ready(poll_ready),.buzzer(buzzer),.buzzer_loud(buzzer_loud),
	.sibo_frame(sibo_frame),.sibo_ftype(sibo_ftype),.sibo_tx_stb(sibo_tx_stb),.sibo_rx_stb(sibo_rx_stb),
	.sibo_rx_data(ssdA_rx|ssdB_rx),.sibo_rx_busy(ssdA_rx_busy|ssdB_rx_busy),.sibo_wait(sibo_wait),.sibo_ch_sel(sibo_ch_sel));
psion_asic1 asic1(.clk(clk),.reset(reset),.ce_32k(ce_32k),.ce_frc(ce_frc),.paused(sav_stall),
	.io_addr(io_addr),.io_din(io_din_cpu),.io_rden(io_rden),.io_wren(io_wren),.io_second(io_second),.io_dout(io_dout_a1),
	.cpu_addr(bus_addr),.cpu_wr_stb(bus_write),.cpu_wr_allowed(cpu_wr_allowed),
	.asic2_irq(a2_irq),.asic2_nmi(a2_nmi),.frc_ovl(frc_ovl),.irq(irq),.irq_vector(irq_vector),.nmi(nmi_l),
	.lcd_enable(lcd_enable),.lcd_size(lcd_size),.lcd_control(lcd_control));

wire rom_hit=bus_addr[19];
wire ram_hit=!rom_hit && (ram_256k ? (bus_addr[19:18]==0) : (bus_addr[19:17]==0));
wire cpu_wr_allowed;
assign rom_word_addr={2'b00,bus_addr[18:1]};
assign rom_rd=bus_read&&rom_hit;
reg rd_odd,rd_rom,rd_open;
always @(posedge clk) if(bus_read) begin rd_odd<=bus_addr[0];rd_rom<=rom_hit;rd_open<=!rom_hit&&!ram_hit;end
wire [15:0] cpu_wdata=bus_addr[0]?{bus_datawrite[7:0],bus_datawrite[15:8]}:bus_datawrite;
wire [1:0] cpu_wbe=bus_addr[0]?{bus_be[0],bus_be[1]}:bus_be;
wire ram_cpu_wr=bus_write&&ram_hit&&cpu_wr_allowed;

// .sav readback shares this port; psion_save_port swaps it between CPU cycles.
wire sav_take,sav_ram_rd,sav_stall; wire [15:0] cpu_ram_q;
psion_save_port save_port(.clk(clk),.reset(mem_lost),.save_rd(save_rd),.save_addr(save_addr),
	.save_dout(save_dout),.sav_wait(sav_wait),
	.cpu_req(bus_read|bus_write),.cpu_read(bus_read),.mem_busy(rom_stall|ram_busy),
	.stall(sav_stall),.cpu_ram_q(cpu_ram_q),
	.take(sav_take),.ram_rd(sav_ram_rd),.ram_q(ram_q),.ram_busy(ram_busy));
assign ram_word_addr=sav_take?save_addr[20:1]:{3'd0,bus_addr[17:1]};
assign ram_rd=sav_ram_rd|(bus_read&&ram_hit);
assign ram_wr=ram_cpu_wr; assign ram_din=cpu_wdata; assign ram_be=cpu_wbe;
wire [15:0] rd_word=rd_rom?rom_q:rd_open?16'hFFFF:cpu_ram_q;
always @(*) bus_dataread=rd_odd?{8'h00,rd_word[15:8]}:rd_word;

wire [15:0] vram_q; wire [13:0] vram_addr;
wire fb_wr=ram_cpu_wr&&(bus_addr[19:15]==0);
psion_dpram #(.ADDRWIDTH(14)) fbshadow(.clock(clk),.address_a(fb_load_wr?fb_load_addr[14:1]:bus_addr[14:1]),
	.data_a(fb_load_wr?{fb_load_data,fb_load_data}:cpu_wdata),
	.be_a(fb_load_wr?{fb_load_addr[0],~fb_load_addr[0]}:cpu_wbe),.wren_a(fb_wr|fb_load_wr),.q_a(),.address_b(vram_addr),.data_b(16'd0),.be_b(2'b00),.wren_b(1'b0),.q_b(vram_q));
psion3_lcd lcd(.clk(clk),.ce_pix(ce_pix),.lcd_enable(lcd_enable),.lcd_size(lcd_size),
	.palette(palette_sel),.lcd_grid(lcd_grid),
	.vram_addr(vram_addr),.vram_q(vram_q),.hsync(hsync),.vsync(vsync),.hblank(hblank),.vblank(vblank),.r(r),.g(g),.b(b));

assign audio=buzzer?(buzzer_loud?16'sh3000:16'sh0C00):16'sh0000;
assign post_code=8'h00;
endmodule
