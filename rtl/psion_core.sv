//============================================================================
//  Psion Series 3a for MiSTer — platform-independent machine core
//
//  V30MZ (WonderSwan CPU, NEC ISA) @ 7.68 MHz + ASIC9 + 256KB-2MB
//  battery-backed RAM in SDRAM + 1MB/2MB EPOC16 ROM behind an external
//  word-wide seam (sim array / SDRAM adapter) + two SSD
//  pack slots (ASIC5 PACK_MODE, storage behind external byte ports).
//
//  This module knows nothing about MiSTer: the wrapper (Psion.sv) feeds it
//  clock enables' raw material (clk_sys), the PS/2 key stream, the ioctl
//  load ports and the pack storage; a Verilator testbench drives the same
//  interface for verification (sim/psion_main.cpp).
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_core #(
	parameter integer CLK_HZ = 36_864_000,
	parameter bit MX_CAPABLE = 1'b0
)
(
	input         clk,            // 36.864 MHz
	input         reset,
	input         mem_lost,       // SDRAM contents and accesses are gone
	input   [2:0] machine_profile,// 0=3a, 1=3a2, 2=PB2, 3=3c, 4=3mx
	input   [1:0] fitted_ram,     // 0=256K, 1=512K, 2=1M, 3=2M
	input         rom_2m,         // 0=1MB ROM mirror, 1=2MB ROM mirror

	// EPOC16 ROM seam: word reads, data expected 2 clks after rom_rd;
	// a slow backend (SDRAM) holds rom_stall instead — the CPU clock
	// enables freeze, so any latency is invisible to the machine.
	output [19:0] rom_word_addr,
	output        rom_rd,
	input  [15:0] rom_q,
	input         rom_stall,

	// RAM seam: the battery-backed RAM lives in SDRAM (it does not fit the
	// Cyclone V's block RAM). Same stall discipline as ROM — the CPU freezes on
	// ram_busy. 2-byte word read; byte writes honour ram_be. A small on-chip
	// framebuffer shadow (below) keeps the LCD off the SDRAM path entirely.
	output [19:0] ram_word_addr,
	output        ram_rd,
	output        ram_wr,
	output [15:0] ram_din,
	output  [1:0] ram_be,
	input  [15:0] ram_q,
	input         ram_busy,

	// host wall clock: seconds since 1970 in [31:0], [32] toggles per update
	input  [32:0] timestamp,

	// keyboard
	input  [10:0] ps2_key,

	// video (native 960x160-of-1120x166 raster @ 66.10 Hz)
	output        ce_pix_out,
	output        hsync,
	output        vsync,
	output        hblank,
	output        vblank,
	output  [7:0] r,
	output  [7:0] g,
	output  [7:0] b,
	input   [1:0] palette_sel,
	input   [1:0] lcd_grid,

	// audio (signed mono)
	output signed [15:0] audio,

	// RAM save readback — reads the fitted RAM out of SDRAM for the standard
	// MiSTer block-save engine. The CPU is paused (not reset) during writeback;
	// .sav restore rides the SDRAM download path in Psion.sv.
	input         save_rd,       // also holds the CPU and the watchdog
	input  [20:0] save_addr,
	output  [7:0] save_dout,
	output            sav_wait,

	// battery RAM restore: copy of the bytes written to the first 32KB
	input             fb_load_wr,
	input      [14:0] fb_load_addr,
	input       [7:0] fb_load_data,

	// SSD pack slot A (EPOC drive A:) — storage + media info
	output [23:0] ssdA_addr,
	output        ssdA_rd,
	output        ssdA_wr,
	output  [7:0] ssdA_din,
	input   [7:0] ssdA_q,
	input         ssdA_valid,
	input         ssdA_mount,
	input  [23:0] ssdA_size,
	input         ssdA_protect,

	// SSD pack slot B (EPOC drive B:)
	output [23:0] ssdB_addr,
	output        ssdB_rd,
	output        ssdB_wr,
	output  [7:0] ssdB_din,
	input   [7:0] ssdB_q,
	input         ssdB_valid,
	input         ssdB_mount,
	input  [23:0] ssdB_size,
	input         ssdB_protect,

	// debug / bring-up
	output  [7:0] post_code,
	output        dbg_done,
	output [15:0] dbg_cs,
	output [15:0] dbg_ip,
	output [15:0] dbg_ax,
	output  [7:0] dbg_op,
	output        dbg_bad0f
);

// ------------------------------------------------------------ clock enables
wire ce_cpu, ce_4x, ce_pix, ce_32k, ce_frc, ce_snd;
wire        bus_read, bus_write;
wire  [1:0] bus_be;
wire [19:0] bus_addr;
wire [15:0] bus_datawrite;
reg  [15:0] bus_dataread;

// CPU freezes while any external memory cycle or RAM SDRAM access is
// outstanding. bus_read/bus_write are registered CPU strobes; using them here
// avoids putting ASIC9's full physical-address decode in the clock-enable path
// at 110.592 MHz. ROM and RAM busy keep the freeze asserted until completion.
wire ram_stall = bus_read | bus_write | ram_busy;
wire sibo_wait;                 // a reply from an SSD pack is on its way

psion_ce_gen #(.CLK_HZ(CLK_HZ), .MX_CAPABLE(MX_CAPABLE)) ce_gen
(
	.clk(clk),
	.reset(reset),
	.mem_stall(rom_stall | ram_stall | sav_stall | sibo_wait),
	.mx_mode(machine_profile == 3'd4),
	.ce_cpu(ce_cpu),
	.ce_4x(ce_4x),
	.ce_pix(ce_pix),
	.ce_32k(ce_32k),
	.ce_frc(ce_frc),
	.ce_snd(ce_snd)
);

assign ce_pix_out = ce_pix;

// ----------------------------------------------------------------- the CPU
wire  [7:0] io_din_cpu;      // RegBus: CPU -> ASIC9
wire [15:0] io_addr;
wire        io_rden, io_wren, io_second;
wire  [7:0] io_dout_asic, io_dout_condor;
wire        io_sel_condor, condor_irq;

wire        irq, nmi_l, poll_ready;
wire  [9:0] irq_vector;

cpu v30
(
	.clk(clk),
	.ce(ce_cpu),
	.ce_4x(ce_4x),
	.reset(reset),
	.turbo(1'b0),
	.SLOWTIMING(1'b0),

	.cpu_idle(),
	.cpu_halt(),
	.cpu_irqrequest(),
	.cpu_prefix(),
	.dma_active(1'b0),
	.sdma_request(1'b0),
	.canSpeedup(),

	.bus_read(bus_read),
	.bus_write(bus_write),
	.bus_be(bus_be),
	.bus_addr(bus_addr),
	.bus_datawrite(bus_datawrite),
	.bus_dataread(bus_dataread),

	.irqrequest_in(irq),
	.irqvector_in(irq_vector),
	.nmi_in(nmi_l),
	.poll_ready(poll_ready),
	.dbg_bad0f(dbg_bad0f),

	.load_savestate(1'b0),

	.cpu_done(dbg_done),
	.cpu_export_reg_ax(dbg_ax),
	.cpu_export_reg_cs(dbg_cs),
	.cpu_export_reg_ip(dbg_ip),
	.cpu_export_opcodebyte_last(dbg_op),

	.RegBus_Din(io_din_cpu),
	.RegBus_Adr(io_addr),
	.RegBus_wren(io_wren),
	.RegBus_rden(io_rden),
	.RegBus_second(io_second),
	.RegBus_Dout(io_sel_condor ? io_dout_condor : io_dout_asic),

	.sleep_savestate(1'b0),
	.SSBUS_Din(64'd0),
	.SSBUS_Adr(7'd0),
	.SSBUS_wren(1'b0),
	.SSBUS_rst(reset),
	.SSBUS_Dout()
);

// ------------------------------------------------------------ keyboard
wire  [7:0] kbd_col_sel;
wire [10:0] kbd_row_or;
wire        kbd_on_key;

psion_keyboard keyboard
(
	.clk(clk),
	.reset(reset),
	.ps2_key(ps2_key),
	.has_jotter(machine_profile >= 3'd3),
	.col_sel(kbd_col_sel),
	.row_or(kbd_row_or),
	.on_key(kbd_on_key)
);

// ------------------------------------------------------------ SIBO / SSD
wire  [7:0] sibo_frame;
wire  [1:0] sibo_ftype;
wire        sibo_tx_stb, sibo_rx_stb;
wire  [7:0] sibo_ch_sel;
wire  [7:0] ssdA_rx, ssdB_rx;
wire        ssdA_rx_busy, ssdB_rx_busy;
wire        ssdA_door, ssdB_door;

// 3a channel wiring (psion3a.cpp:483-486): channel 0 -> pack slot B
// (m_ssd[1]), channel 1 -> pack slot A (m_ssd[0]); ch2/3 unused, ch4 = the
// SIBO expansion port (3c Honda; absent on the 3a).
localparam integer DOOR_CLKS = CLK_HZ / 5;   // 200 ms

psion_ssd #(.DOOR_CLKS(DOOR_CLKS)) ssd_a
(
	.clk(clk),
	.reset(reset),
	.sel(sibo_ch_sel[1]),
	.frame(sibo_frame),
	.ftype(sibo_ftype),
	.tx_stb(sibo_tx_stb),
	.rx_stb(sibo_rx_stb),
	.rx_data(ssdA_rx),
	.rx_busy(ssdA_rx_busy),
	.mem_addr(ssdA_addr),
	.mem_rd(ssdA_rd),
	.mem_wr(ssdA_wr),
	.mem_din(ssdA_din),
	.mem_q(ssdA_q),
	.mem_valid(ssdA_valid),
	.mount_stb(ssdA_mount),
	.img_size(ssdA_size),
	.img_protect(ssdA_protect),
	.door(ssdA_door)
);

psion_ssd #(.DOOR_CLKS(DOOR_CLKS)) ssd_b
(
	.clk(clk),
	.reset(reset),
	.sel(sibo_ch_sel[0]),
	.frame(sibo_frame),
	.ftype(sibo_ftype),
	.tx_stb(sibo_tx_stb),
	.rx_stb(sibo_rx_stb),
	.rx_data(ssdB_rx),
	.rx_busy(ssdB_rx_busy),
	.mem_addr(ssdB_addr),
	.mem_rd(ssdB_rd),
	.mem_wr(ssdB_wr),
	.mem_din(ssdB_din),
	.mem_q(ssdB_q),
	.mem_valid(ssdB_valid),
	.mount_stb(ssdB_mount),
	.img_size(ssdB_size),
	.img_protect(ssdB_protect),
	.door(ssdB_door)
);

// ---------------------------------------------------------- Series 3c Condor
// The 3c replaces the 3a SIBO expansion connector with a Honda connector and
// adds Condor at I/O 0x0100-0x011f.  An empty Honda slot presents asserted
// modem-status inputs, matching MAME's device defaults.
psion_condor condor
(
	.clk(clk), .reset(reset), .active(machine_profile == 3'd3),
	.io_addr(io_addr), .io_din(io_din_cpu),
	.io_rden(io_rden), .io_wren(io_wren),
	.io_dout(io_dout_condor), .selected(io_sel_condor),
	.cts(1'b1), .dsr(1'b1), .ri(1'b1), .dcd(1'b1),
	.dtr(), .rts(), .txd(), .irq(condor_irq)
);

// ------------------------------------------------------------------- ASIC9
wire [23:0] cpu_pa;
wire        cpu_isrom, cpu_rom_hit, cpu_wr_allowed;
wire        lcd_enable;
wire [15:0] lcd_size;
wire  [7:0] snd_pcm;
wire        snd_pcm_valid, buzzer;
wire [15:0] portcd;
localparam integer NORMAL_BUSY_INT = (CLK_HZ + 160_000) / 320_000;
localparam integer MX_BUSY_INT = CLK_HZ / 1_152_000;
localparam [8:0] NORMAL_BUSY_CLKS = NORMAL_BUSY_INT[8:0];
localparam [8:0] MX_BUSY_CLKS = MX_BUSY_INT[8:0];

wire [31:0] host_seconds;
wire        host_valid;
psion_host_clock #(.CLK_HZ(CLK_HZ)) host_clock
(
	.clk(clk), .timestamp(timestamp),
	.seconds(host_seconds), .valid(host_valid)
);

psion_asic9 asic9
(
	.clk(clk),
	.reset(reset),
	.ce_32k(ce_32k),
	.ce_frc(ce_frc),
	.ce_snd(ce_snd),
	.fitted_ram(fitted_ram),
	.mx_ram_geometry(machine_profile == 3'd4),
	.busy_clks((machine_profile == 3'd4) ? MX_BUSY_CLKS : NORMAL_BUSY_CLKS),
	.paused(sav_stall),
	.host_seconds(host_seconds),
	.host_valid(host_valid),

	.io_addr(io_addr),
	.io_din(io_din_cpu),
	.io_rden(io_rden),
	.io_wren(io_wren),
	.io_second(io_second),
	.io_dout(io_dout_asic),

	.cpu_la(bus_addr),
	.cpu_pa(cpu_pa),
	.cpu_isrom(cpu_isrom),
	.cpu_rom_hit(cpu_rom_hit),
	.cpu_ram_hit(ram_hit),
	.cpu_ram_off(ram_off),
	.cpu_wr_allowed(cpu_wr_allowed),
	.cpu_wr_stb(bus_write),

	.irq(irq),
	.irq_vector(irq_vector),
	.nmi(nmi_l),
	.poll_ready(poll_ready),

	.kbd_col_sel(kbd_col_sel),
	.kbd_row_in(kbd_row_or),
	.kbd_on_key(kbd_on_key),

	.mains_present(1'b1),
	.low_battery(1'b0),

	.lcd_enable(lcd_enable),
	.lcd_size(lcd_size),
	.grey_zero_mode(),

	.snd_pcm(snd_pcm),
	.snd_pcm_valid(snd_pcm_valid),
	.buzzer(buzzer),
	.portcd(portcd),

	.sibo_frame(sibo_frame),
	.sibo_ftype(sibo_ftype),
	.sibo_tx_stb(sibo_tx_stb),
	.sibo_rx_stb(sibo_rx_stb),
	.sibo_rx_data(ssdA_rx | ssdB_rx),
	.sibo_rx_busy(ssdA_rx_busy | ssdB_rx_busy),
	.sibo_wait(sibo_wait),
	.sibo_ch_sel(sibo_ch_sel),
	.sibo_slave_int(1'b0),
	.eint1(condor_irq),
	.eint2(1'b0),
	.door_nmi_in(ssdA_door | ssdB_door),
	.door_switch(1'b0),

	.post_code(post_code)
);

// -------------------------------------------------------------- memory map
// RAM space: banked per A9WControl[4:3] — the decode lives in psion_asic9.
// ROM is installed at 0x800000 and mirrored by its fitted 1MB/2MB size.
wire        ram_hit;
wire [20:0] ram_off;

assign rom_word_addr = rom_2m ? cpu_pa[20:1] : {1'b0, cpu_pa[19:1]};
assign rom_rd        = bus_read & cpu_rom_hit;

// capture read attributes at the request strobe; data returns 2 ce_4x later
reg rd_odd, rd_isrom, rd_open;
always @(posedge clk) begin
	if (bus_read) begin
		rd_odd   <= bus_addr[0];
		rd_isrom <= cpu_rom_hit;
		rd_open  <= ~cpu_rom_hit & ~ram_hit;
	end
end

wire [15:0] shadow_q;
wire [17:0] vram_addr;

// WonderSwan memorymux write contract: the CPU presents byte enables and
// data in VALUE order; for an odd target address the memory swaps both the
// data lanes and the byte enables (memorymux.vhd:193,370-372).
wire [15:0] cpu_wdata = bus_addr[0] ? {bus_datawrite[7:0], bus_datawrite[15:8]} : bus_datawrite;
wire  [1:0] cpu_wbe   = bus_addr[0] ? {bus_be[0], bus_be[1]} : bus_be;

// ---- scalable RAM in SDRAM (via the psion_mem arbiter) -----------------
// CPU read/write only (2-byte read, byte-enabled write). The CPU is frozen by
// ram_stall while the access completes, so the SDRAM latency is invisible.
wire ram_cpu_wr = bus_write & ram_hit & cpu_wr_allowed;

// .sav readback shares this port; psion_save_port swaps it between CPU cycles.
wire        sav_take, sav_ram_rd, sav_stall;
wire [15:0] cpu_ram_q;
psion_save_port save_port
(
	.clk(clk), .reset(mem_lost),
	.save_rd(save_rd), .save_addr(save_addr),
	.save_dout(save_dout), .sav_wait(sav_wait),
	.cpu_req(bus_read | bus_write), .cpu_read(bus_read),
	.mem_busy(rom_stall | ram_busy),
	.stall(sav_stall), .cpu_ram_q(cpu_ram_q),
	.take(sav_take), .ram_rd(sav_ram_rd),
	.ram_q(ram_q), .ram_busy(ram_busy)
);

assign ram_word_addr = sav_take ? save_addr[20:1] : ram_off[20:1];
assign ram_rd        = sav_ram_rd | (bus_read & ram_hit);
assign ram_wr        = ram_cpu_wr;
assign ram_din       = cpu_wdata;
assign ram_be        = cpu_wbe;

// ---- framebuffer shadow (on-chip) -------------------------------------
// The LCD scans the two-bitplane framebuffer out of physical RAM 0x0400
// (word 0x0200), max word ~0x2780 for the 480x160 panel — all within the low
// 32KB. Rather than arbitrate the LCD onto SDRAM, mirror CPU writes to that
// low region into a 32KB on-chip dual-port RAM and let the LCD read *that*.
// Port A = CPU write-through (low 32KB only), port B = LCD scan-out. Register
// the mirror request: ASIC9's bank/protection translation is deliberately
// combinational, and feeding that full decode directly into every M10K write
// enable is the longest non-CPU path in the MX image. The SDRAM transaction
// already stalls the CPU for many clocks, so this one-clock shadow delay is
// invisible architecturally.
reg        fb_wr_r;
reg [13:0] fb_addr_r;
reg [15:0] fb_data_r;
reg  [1:0] fb_be_r;
always @(posedge clk) begin
	fb_wr_r <= 1'b0;
	if (ram_cpu_wr && (ram_off[20:15] == 6'd0)) begin
		fb_wr_r   <= 1'b1;
		fb_addr_r <= ram_off[14:1];
		fb_data_r <= cpu_wdata;
		fb_be_r   <= cpu_wbe;
	end
	if (reset) fb_wr_r <= 1'b0;
	// A restored .sav goes into SDRAM without passing the CPU: copy it here too.
	if (fb_load_wr) begin
		fb_wr_r   <= 1'b1;
		fb_addr_r <= fb_load_addr[14:1];
		fb_data_r <= {fb_load_data, fb_load_data};
		fb_be_r   <= {fb_load_addr[0], ~fb_load_addr[0]};
	end
end

// The LCD registers can point beyond the shadow; nothing is displayed there.
reg fb_out;
always @(posedge clk) fb_out <= |vram_addr[17:14];
wire [15:0] vram_q = fb_out ? 16'h0000 : shadow_q;

psion_dpram #(.ADDRWIDTH(14)) fbshadow
(
	.clock(clk),
	.address_a(fb_addr_r),
	.data_a(fb_data_r),
	.be_a(fb_be_r),
	.wren_a(fb_wr_r),
	.q_a(),
	.address_b(vram_addr[13:0]),
	.data_b(16'd0),
	.be_b(2'b00),
	.wren_b(1'b0),
	.q_b(shadow_q)
);

// CPU read data return (WonderSwan memorymux contract: odd-address read
// presents the byte at that address in bits [7:0])
wire [15:0] rd_word = rd_isrom ? rom_q : rd_open ? 16'hFFFF : cpu_ram_q;
always @(*) bus_dataread = rd_odd ? {8'h00, rd_word[15:8]} : rd_word;

// ------------------------------------------------------------------- video
psion_lcd lcd
(
	.clk(clk),
	.ce_pix(ce_pix),
	.lcd_enable(lcd_enable),
	.lcd_size(lcd_size),
	.palette(palette_sel),
	.lcd_grid(lcd_grid),
	.vram_addr(vram_addr),
	.vram_q(vram_q),
	.hsync(hsync),
	.vsync(vsync),
	.hblank(hblank),
	.vblank(vblank),
	.r(r),
	.g(g),
	.b(b)
);

// ------------------------------------------------------------------- audio
psion_codec codec
(
	.clk(clk),
	.reset(reset),
	.pcm_in(snd_pcm),
	.pcm_valid(snd_pcm_valid),
	.buzzer(buzzer),
	.portcd(portcd),
	.has_coden(machine_profile != 3'd4),
	.audio(audio)
);

endmodule
