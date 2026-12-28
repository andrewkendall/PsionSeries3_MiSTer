//============================================================================
//  Psion Series 3 family for MiSTer — top-level wrapper
//
//  The `emu` module: hps_io, the PLL, the machine (psion_core, or psion3_core when
//  PSION_ORIGINAL is defined), the SDRAM arbiter (ROM, RAM and two SSD packs) and
//  the video/audio path. PSION_MX selects the faster clock of the Series 3mx.
//
//  File slots:
//    FS0 (index 0): EPOC16 ROM (512KB, 1MB or 2MB), with a standard
//                   MiSTer auto-mounted .sav for battery RAM
//    F1  (index 1): one-byte machine profile, sent by the launchers
//    S1, S2       : SSD packs A and B (flat images, 64K-8M, powers of two)
//  RAM is battery-backed on the real machine: "Save RAM" writes the fitted
//  256KB/512KB/1MB/2MB to the mounted .sav, which is restored before the
//  firmware starts. Changed SSD blocks go back to their image by themselves.
//
//  KEYBOARD: positional; Psion system key = Left Alt, diamond = Caps Lock,
//  Menu = F11, Help = F10, app keys = F1-F9, Esc/On = Esc.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

//////////////////  tie-offs for unused peripherals  //////////////////////
assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S = 1;          // signed (A-law codec output)
assign AUDIO_MIX = 0;

assign LED_POWER = 0;
assign BUTTONS   = 0;

//////////////////////////  aspect ratio  ////////////////////////////////
// 480x160 native = 3:1 square-pixel; the real panel is close to that.
wire [1:0] ar = status[9:8];
assign VIDEO_ARX = (ar == 0) ? 13'd3 : {11'd0, ar - 2'd1};
assign VIDEO_ARY = (ar == 0) ? 13'd1 : 13'd0;

//////////////////////////  config string  ///////////////////////////////
`include "build_id.v"
`ifdef PSION_ORIGINAL
localparam CONF_STR = {
	"Psion3;;",
	"-;",
	"FS0,ROMBIN,Load SIBO ROM;",
	"F1,PRO,Load machine profile;",
	"S1,BINROMSSD,Mount SSD A;",
	"S2,BINROMSSD,Mount SSD B;",
	"-;",
	"O[15:13],Machine,Auto/Launcher,Series 3,Series 3s,Pocket Book;",
	"O[3:2],LCD Colour,Authentic,Paper White,Green,Amber;",
	"O[12:11],LCD Grid,Off,Subtle,Medium,Strong;",
	"O[9:8],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[5],Scanlines,Off,On;",
	"-;",
	"R[10],Save RAM to .sav;",
	"-;",
	"T[0],Reset;",
	"R[1],Reset & Close OSD;",
	"V,v",`BUILD_DATE
};
`elsif PSION_MX
localparam CONF_STR = {
	"Psion3mx;;",
	"-;",
	"FS0,ROMBIN,Load Series 3mx ROM;",
	"F1,PRO,Load machine profile;",
	"S1,BINROMSSD,Mount SSD A;",
	"S2,BINROMSSD,Mount SSD B;",
	"-;",
	"O[3:2],LCD Colour,Authentic,Paper White,Green,Amber;",
	"O[12:11],LCD Grid,Off,Subtle,Medium,Strong;",
	"O[9:8],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[5],Scanlines,Off,On;",
	"-;",
	"R[10],Save RAM to .sav;",
	"-;",
	"T[0],Reset;",
	"R[1],Reset & Close OSD;",
	"V,v",`BUILD_DATE
};
`else
localparam CONF_STR = {
	"Psion3a;;",
	"-;",
	"FS0,ROMBIN,Load EPOC16 ROM;",
	"F1,PRO,Load machine profile;",
	"S1,BINROMSSD,Mount SSD A;",
	"S2,BINROMSSD,Mount SSD B;",
	"-;",
	"O[15:13],Machine,Auto/Launcher,Series 3a 512K,Series 3a 2M,Pocket Book II,Series 3c;",
	"O[3:2],LCD Colour,Authentic,Paper White,Green,Amber;",
	"O[12:11],LCD Grid,Off,Subtle,Medium,Strong;",
	"O[9:8],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[5],Scanlines,Off,On;",
	"-;",
	"R[10],Save RAM to .sav;",
	"-;",
	"T[0],Reset;",
	"R[1],Reset & Close OSD;",
	"V,v",`BUILD_DATE
};
`endif

//////////////////////////  HPS / OSD  ////////////////////////////////////
wire        forced_scandoubler;
wire  [1:0] buttons;
wire [127:0] status;
wire [10:0] ps2_key;
wire [21:0] gamma_bus;

wire        ioctl_download;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire [15:0] ioctl_index;
wire        dl_wait;
wire [32:0] timestamp;
wire  [2:0] img_mounted;
wire        img_readonly;
wire [63:0] img_size;
wire [31:0] sd_lba[3];
wire  [2:0] sd_rd, sd_wr, sd_ack;
wire [13:0] sd_buff_addr;
wire  [7:0] sd_buff_dout;
wire  [7:0] sd_buff_din[3];
wire        sd_buff_wr;

hps_io #(.CONF_STR(CONF_STR), .WIDE(0), .VDNUM(3)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.gamma_bus(gamma_bus),

	.forced_scandoubler(forced_scandoubler),
	.buttons(buttons),
	.status(status),
	.status_menumask(16'd0),

	.ps2_key(ps2_key),

	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_index(ioctl_index),
	.ioctl_wait(rom_hold),

	.TIMESTAMP(timestamp),

	.sd_lba(sd_lba),
	.sd_blk_cnt('{6'd0, 6'd0, 6'd0}),     // one 512-byte block per request
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),
	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size)
);

///////////////////////////  clocks  //////////////////////////////////////
`ifdef PSION_MX
localparam integer SYS_HZ = 110_592_000;
`else
localparam integer SYS_HZ = 36_864_000;
`endif
wire clk_sys;
wire clk_sdram;
wire clk_chip;       // makes SDRAM_CLK
wire pll_locked;
`ifdef PSION_MX
// Maple's V30MX runs at 27.648 MHz and requires four V30 microticks per CPU
// enable.  A dedicated 110.592 MHz image is therefore required; SDRAM shares
// that clock and uses CAS latency 3 below.
pll_mx pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_sdram),
	.outclk_2(clk_chip),
	.locked(pll_locked)
);
`else
// Series 3/3a/3c: 36.864 MHz machine clock and phase-aligned 73.728 MHz SDRAM.
pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_sdram),
	.locked(pll_locked)
);
assign clk_chip = clk_sdram;
`endif

///////////////////////  downloads  ///////////////////////////////////////
// ioctl_index = {ext_index[7:6], menu_index[5:0]}: mask off the file-extension
// bits so a ROM/pack loads on ANY listed extension. The menu lists multiple
// extensions (ROMBIN, BINROMSSD), so the canonical .bin ROM arrives with
// ext_index=1 (index[7:6]=01) and an [7:0] compare would never match it.
wire rom_download  = ioctl_download && (ioctl_index[5:0] == 6'd0);
wire profile_download = ioctl_download && (ioctl_index[5:0] == 6'd1);

// Even the shortest loss of lock resets everything that touches the SDRAM, in both
// clock domains: set asynchronously, held for eight system clocks.
reg  [7:0] lost_s = '1;
always @(posedge clk_sys or negedge pll_locked)
	if (!pll_locked) lost_s <= '1;
	else             lost_s <= {lost_s[6:0], 1'b0};
wire       mem_lost = lost_s[7];

// Never execute the SDRAM power-up contents: the machine waits in reset until a
// complete ROM has arrived and its RAM has been initialised. The raster runs
// throughout. Supported ROMs are exactly 512KB (Series 3), 1MB or 2MB.
wire        rom_hold, rom_busy_dl, rom_loaded, rom_is_2m;
wire        rom_mem_wr;
wire [20:0] rom_mem_addr;
wire  [7:0] rom_mem_data;
`ifdef PSION_ORIGINAL
psion_rom_loader #(.SIZE_1(32'h080000), .SIZE_2(32'h080000)) rom_loader
`elsif PSION_MX
psion_rom_loader #(.SIZE_1(32'h200000), .SIZE_2(32'h200000)) rom_loader
`else
psion_rom_loader #(.SIZE_1(32'h100000), .SIZE_2(32'h200000)) rom_loader
`endif
(
	.clk(clk_sys), .lost(mem_lost),
	.download(rom_download), .wr(ioctl_wr), .addr(ioctl_addr), .data(ioctl_dout),
	.hold(rom_hold),
	.port_busy(dma_writing | dl_wait),
	.mem_wr(rom_mem_wr), .mem_addr(rom_mem_addr), .mem_data(rom_mem_data),
	.busy(rom_busy_dl), .loaded(rom_loaded), .is_2m(rom_is_2m)
);

// A launcher loads a one-byte machine profile before its ROM. It belongs to that
// ROM only: one picked by hand later must not inherit it. Manual ROM
// loading remains friendly: without a profile, a 2MB download selects the 2MB
// Series 3a geometry automatically. The OSD choice overrides both mechanisms.
// Profiles: 0=3a/512K, 1=3a/2M, 2=Pocket Book II/1M, 3=3c/2M, 4=3mx/2M.
reg [2:0] loaded_profile = 0;
reg       profile_valid = 0;
reg       profile_fresh = 0;   // not yet claimed by a ROM
reg       rom_dl_1 = 0;
always @(posedge clk_sys) begin
	rom_dl_1 <= rom_download;
	if (profile_download && ioctl_wr && ioctl_addr == 0) begin
		loaded_profile <= ioctl_dout[2:0];
		profile_valid  <= 1;
		profile_fresh  <= 1;
	end
	if (rom_download && ~rom_dl_1) begin
		profile_valid <= profile_fresh;
		profile_fresh <= 0;
	end
end
`ifdef PSION_ORIGINAL
// The original generation has 256KB fitted (the maximum real Series 3
// configuration) and a direct 512KB ROM.  The profile distinguishes the ROM
// family for launchers/UI, while ASIC1/ASIC2 hardware is common to all three.
wire [2:0] auto_profile = profile_valid ? loaded_profile : 3'd0;
wire [2:0] machine_profile = (status[15:13] == 0) ? auto_profile : status[15:13] - 1'd1;
wire [1:0] fitted_ram = 2'd0;
wire       rom_2m = 1'b0;
`elsif PSION_MX
wire [2:0] auto_profile = 3'd4;
wire [2:0] machine_profile = 3'd4;
wire [1:0] fitted_ram = 2'd3;
wire       rom_2m = 1'b1;
`else
wire [2:0] auto_profile = profile_valid ? loaded_profile : (rom_is_2m ? 3'd1 : 3'd0);
wire [2:0] machine_profile = (status[15:13] == 0) ? auto_profile : status[15:13] - 1'd1;
wire [1:0] fitted_ram = (machine_profile == 3'd0) ? 2'd1 :
	                    (machine_profile == 3'd2) ? 2'd2 : 2'd3;
wire       rom_2m = rom_is_2m;   // a smaller ROM repeats, whatever the machine
`endif

// Switching machine in the OSD changes the fitted RAM and ROM geometry under
// the firmware, so it is a reset.
reg  [2:0] profile_1 = 0;
reg [15:0] profile_rst = 0;
always @(posedge clk_sys) begin
	profile_1 <= machine_profile;
	if (profile_1 != machine_profile) profile_rst <= '1;
	else if (profile_rst != 0)        profile_rst <= profile_rst - 1'd1;
end

wire        nvram_loading, nvram_saving, dma_busy;
wire        dma_writing, dma_we;
wire  [1:0] dma_target;
wire [22:0] dma_addr;
wire  [7:0] dma_wdata;
reg reset = 1;
// The .sav is restored before the firmware runs. Saving only pauses the CPU
// (psion_save_port); timers and video carry on.
always @(posedge clk_sys) reset <= RESET | status[0] | status[1] | buttons[1] | rom_download |
	                              profile_download | nvram_loading |
	                              (profile_rst != 0) | ~rom_loaded | mem_lost;

reg old_save_trig, nvram_save_trig;
always @(posedge clk_sys) begin
	old_save_trig <= status[10];
	nvram_save_trig <= ~old_save_trig & status[10];
end

wire  [7:0] save_dout;
wire        sav_wait;

wire        bk_rd, bk_valid;
wire  [7:0] bk_q;
wire [23:0] ssda_size, ssdb_size;
wire        ssda_protect, ssdb_protect, ssda_change, ssdb_change;
wire [31:0] dma_lba;
wire  [7:0] dma_din;
assign sd_lba      = '{dma_lba, dma_lba, dma_lba};
assign sd_buff_din = '{dma_din, dma_din, dma_din};

`ifdef PSION_ORIGINAL
psion_block_dma #(.QUIET_CLKS(SYS_HZ / 4), .RAM_BLOCKS(512)) block_dma
`else
psion_block_dma #(.QUIET_CLKS(SYS_HZ / 4)) block_dma      // all 2MB of RAM
`endif
(
	.clk(clk_sys), .reset(mem_lost),
	.img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
	.rom_start(rom_download),
	.ram_enable(rom_loaded && ~rom_download && ~profile_download),
	.flush_now(OSD_STATUS),
	.host_busy(ioctl_download | rom_busy_dl),
	.sd_lba(dma_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr[8:0]), .sd_buff_dout(sd_buff_dout),
	.sd_buff_din(dma_din), .sd_buff_wr(sd_buff_wr),
	.save_trig(nvram_save_trig), .fitted_ram(fitted_ram),
	.mem_writing(dma_writing), .mem_target(dma_target), .mem_addr(dma_addr),
	.mem_we(dma_we), .mem_wdata(dma_wdata), .mem_wait(dl_wait),
	.ram_q(save_dout), .ram_q_wait(sav_wait),
	.pack_rd(bk_rd), .pack_q(bk_q), .pack_q_valid(bk_valid),
	.packA_wr(ssdA_wr), .packA_addr(ssdA_addr[22:0]),
	.packB_wr(ssdB_wr), .packB_addr(ssdB_addr[22:0]),
	.packA_size(ssda_size), .packB_size(ssdb_size),
	.packA_protect(ssda_protect), .packB_protect(ssdb_protect),
	.packA_change(ssda_change), .packB_change(ssdb_change),
	.loading(nvram_loading), .saving(nvram_saving), .busy(dma_busy)
);

///////////////////////////  the machine  ////////////////////////////////
wire        ce_pix;
wire        hs, vs, hbl, vbl;
wire  [7:0] core_r, core_g, core_b;
wire signed [15:0] core_audio;
wire  [7:0] post_code;

wire [19:0] rom_word_addr;
wire        rom_rd;
wire [15:0] rom_q;
wire        rom_busy;

wire [19:0] ram_word_addr;
wire        ram_rd, ram_wr;
wire [15:0] ram_din, ram_q;
wire  [1:0] ram_be;
wire        ram_busy;

wire [23:0] ssdA_addr, ssdB_addr;
wire        ssdA_rd, ssdA_wr, ssdB_rd, ssdB_wr;
wire  [7:0] ssdA_din, ssdB_din, ssdA_q, ssdB_q;
wire        ssdA_valid, ssdB_valid;

`ifdef PSION_ORIGINAL
psion3_core psion_core
`elsif PSION_MX
psion_core #(.CLK_HZ(SYS_HZ), .MX_CAPABLE(1'b1)) psion_core
`else
psion_core psion_core
`endif
(
	.clk(clk_sys),
	.reset(reset),
	.mem_lost(mem_lost),
`ifdef PSION_ORIGINAL
	.ram_256k(1'b1),
`else
	.timestamp(timestamp),
	.machine_profile(machine_profile),
	.fitted_ram(fitted_ram),
	.rom_2m(rom_2m),
`endif

	.rom_word_addr(rom_word_addr),
	.rom_rd(rom_rd),
	.rom_q(rom_q),
	.rom_stall(rom_rd | rom_busy),

	.ram_word_addr(ram_word_addr),
	.ram_rd(ram_rd),
	.ram_wr(ram_wr),
	.ram_din(ram_din),
	.ram_be(ram_be),
	.ram_q(ram_q),
	.ram_busy(ram_busy),

	.ps2_key(ps2_key),

	.ce_pix_out(ce_pix),
	.hsync(hs), .vsync(vs), .hblank(hbl), .vblank(vbl),
	.r(core_r), .g(core_g), .b(core_b),
	.palette_sel(status[3:2]),
	.lcd_grid(status[12:11]),

	.audio(core_audio),

	.save_rd(nvram_saving),
	.save_addr(dma_addr[20:0]),
	.save_dout(save_dout),
	.sav_wait(sav_wait),
	.fb_load_wr(dma_we && dma_target == 2'd3 && dma_addr[22:15] == 0),
	.fb_load_addr(dma_addr[14:0]),
	.fb_load_data(dma_wdata),

	.ssdA_addr(ssdA_addr),
	.ssdA_rd(ssdA_rd), .ssdA_wr(ssdA_wr),
	.ssdA_din(ssdA_din), .ssdA_q(ssdA_q), .ssdA_valid(ssdA_valid),
	.ssdA_mount(ssda_change), .ssdA_size(ssda_size), .ssdA_protect(ssda_protect),

	.ssdB_addr(ssdB_addr),
	.ssdB_rd(ssdB_rd), .ssdB_wr(ssdB_wr),
	.ssdB_din(ssdB_din), .ssdB_q(ssdB_q), .ssdB_valid(ssdB_valid),
	.ssdB_mount(ssdb_change), .ssdB_size(ssdb_size), .ssdB_protect(ssdb_protect),

	.post_code(post_code),
	.dbg_done(), .dbg_cs(), .dbg_ip(), .dbg_ax(), .dbg_op(), .dbg_bad0f()
);

/////////////////////////  SDRAM (ROM + SSD)  /////////////////////////////
wire [24:0] sd2_addr;
wire        sd2_we, sd2_rd;
wire  [7:0] sd2_din, sd2_dout;
wire        sd2_ready;

// Both sources originate in clk_sys and are sampled by the phase-aligned 2x
// SDRAM clock. Register the complete transfer tuple together so target/address
// cannot be seen from a different source than the corresponding write strobe.
reg        mem_dl_active_r, mem_dl_wr_r;
reg  [1:0] mem_dl_target_r;
reg [23:0] mem_dl_addr_r;
reg  [7:0] mem_dl_data_r;
always @(posedge clk_sys) begin
	mem_dl_active_r <= rom_busy_dl | dma_writing;
	mem_dl_wr_r     <= dma_writing ? dma_we : rom_mem_wr;
	mem_dl_target_r <= dma_writing ? dma_target : 2'd0;
	mem_dl_addr_r   <= dma_writing ? {1'b0, dma_addr} : {3'd0, rom_mem_addr};
	mem_dl_data_r   <= dma_writing ? dma_wdata : rom_mem_data;
end

// Release the SDRAM-domain reset synchronously. pll_locked is asynchronous to
// clk_sdram and directly using it as a state-machine reset risks a runt edge.
reg [1:0] sdram_init_s = 2'b11;
always @(posedge clk_sdram) sdram_init_s <= {sdram_init_s[0], mem_lost};

psion_mem mem
(
	.sdram_clk(clk_sdram),
	.init(sdram_init_s[1]),

	.dl_active(mem_dl_active_r),
	.dl_target(mem_dl_target_r),
	.dl_wr(mem_dl_wr_r),
	.dl_addr(mem_dl_addr_r),
	.dl_data(mem_dl_data_r),
	.dl_wait(dl_wait),

	.rom_rd(rom_rd),
	.rom_word_addr(rom_word_addr),
	.rom_q(rom_q),
	.rom_busy(rom_busy),

	.ram_rd(ram_rd), .ram_wr(ram_wr),
	.ram_word_addr(ram_word_addr), .ram_din(ram_din), .ram_be(ram_be),
	.ram_q(ram_q), .ram_busy(ram_busy),

	.ssdA_rd(ssdA_rd), .ssdA_wr(ssdA_wr),
	.ssdA_addr(ssdA_addr), .ssdA_din(ssdA_din),
	.ssdA_q(ssdA_q), .ssdA_valid(ssdA_valid),

	.ssdB_rd(ssdB_rd), .ssdB_wr(ssdB_wr),
	.ssdB_addr(ssdB_addr), .ssdB_din(ssdB_din),
	.ssdB_q(ssdB_q), .ssdB_valid(ssdB_valid),

	.bk_rd(bk_rd), .bk_packB(dma_target == 2'd2), .bk_addr(dma_addr),
	.bk_q(bk_q), .bk_valid(bk_valid),

	.sd_addr(sd2_addr),
	.sd_we(sd2_we),
	.sd_rd(sd2_rd),
	.sd_din(sd2_din),
	.sd_dout(sd2_dout),
	.sd_ready(sd2_ready)
);

`ifdef PSION_MX
sdram #(.CLK_KHZ(110592), .CAS_LATENCY(3)) sdram
`else
sdram #(.CLK_KHZ(73728), .CAS_LATENCY(3)) sdram
`endif
(
	.init(sdram_init_s[1]),
	.clk(clk_sdram),
	.clk_chip(clk_chip),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CKE(SDRAM_CKE),
	.SDRAM_CLK(SDRAM_CLK),
	.addr(sd2_addr),
	.dout(sd2_dout),
	.din(sd2_din),
	.we(sd2_we),
	.rd(sd2_rd),
	.ready(sd2_ready)
);

assign LED_USER = ioctl_download | dma_busy;
assign LED_DISK = {1'b1, dma_busy | ssdA_rd | ssdA_wr | ssdB_rd | ssdB_wr};   // lit until packs are written back

/////////////////////////////  video  ////////////////////////////////////
assign CLK_VIDEO = clk_sys;
assign VGA_SL = {status[5], status[5]};

wire freeze_sync;

// The raster remains live while the machine is held in reset for ROM/profile
// and battery-save transfers. Show a deterministic pre-boot colour instead of
// leaving MiSTer without video sync; red specifically identifies a PLL that
// has not locked, blue means no ROM has been accepted yet, and grey covers the
// normal short transfer/reset windows.
wire [7:0] video_r = !pll_locked ? 8'hE0 :
	                 (reset && !rom_loaded) ? 8'h20 :
	                 reset ? 8'h60 : core_r;
wire [7:0] video_g = !pll_locked ? 8'h20 :
	                 (reset && !rom_loaded) ? 8'h40 :
	                 reset ? 8'h60 : core_g;
wire [7:0] video_b = !pll_locked ? 8'h20 :
	                 (reset && !rom_loaded) ? 8'hD0 :
	                 reset ? 8'h60 : core_b;

video_mixer #(.LINE_LENGTH(1200), .GAMMA(1)) video_mixer
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.ce_pix(ce_pix),
	.scandoubler(forced_scandoubler || status[5]),
	.hq2x(1'b0),
	.gamma_bus(gamma_bus),

	.R(video_r),
	.G(video_g),
	.B(video_b),
	.HSync(hs),
	.VSync(vs),
	.HBlank(hbl),
	.VBlank(vbl),

	.HDMI_FREEZE(HDMI_FREEZE),
	.freeze_sync(freeze_sync),

	.VGA_R(VGA_R),
	.VGA_G(VGA_G),
	.VGA_B(VGA_B),
	.VGA_VS(VGA_VS),
	.VGA_HS(VGA_HS),
	.VGA_DE(VGA_DE)
);

/////////////////////////////  audio  ////////////////////////////////////
assign AUDIO_L = core_audio;
assign AUDIO_R = core_audio;

endmodule
