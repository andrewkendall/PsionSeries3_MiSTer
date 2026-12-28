`timescale 1ns/1ps
//============================================================================
//  The complete core (Psion.sv) with MiSTer's side modelled: files are sent
//  and mounted in the order Main_MiSTer uses, and blocks are served from
//  image files. A small program in the ROM uses the battery RAM and a RAM pack.
//  Only the PLL, hps_io and the video mixer are replaced.
//  Run with: sim/build.sh top
//============================================================================
`define BUILD_DATE "000000"

module pll(input refclk, input rst, output reg outclk_0, output reg outclk_1, output reg locked);
	initial begin
		outclk_0 = 0; outclk_1 = 0; locked = 0;
		#500 locked = 1;
	end
	always begin
		#6.782 begin outclk_1 = 1; outclk_0 = ~outclk_0; end
		#6.782 outclk_1 = 0;
	end
endmodule

module video_mixer #(parameter LINE_LENGTH = 0, GAMMA = 0)
(
	input CLK_VIDEO, output CE_PIXEL, input ce_pix, input scandoubler, input hq2x, inout [21:0] gamma_bus,
	input [7:0] R, G, B, input HSync, VSync, HBlank, VBlank, input HDMI_FREEZE, output freeze_sync,
	output [7:0] VGA_R, VGA_G, VGA_B, output VGA_VS, VGA_HS, VGA_DE
);
	assign CE_PIXEL = ce_pix, freeze_sync = 0, VGA_R = R, VGA_G = G, VGA_B = B,
	       VGA_VS = VSync, VGA_HS = HSync, VGA_DE = ~(HBlank | VBlank);
endmodule

module hps_io #(parameter CONF_STR = "", WIDE = 0, VDNUM = 3)
(
	input clk_sys, inout [45:0] HPS_BUS, inout [21:0] gamma_bus,
	output reg forced_scandoubler, output reg [1:0] buttons, output reg [127:0] status, input [15:0] status_menumask,
	output reg [10:0] ps2_key,
	output reg ioctl_download, ioctl_wr, output reg [26:0] ioctl_addr, output reg [7:0] ioctl_dout,
	output reg [15:0] ioctl_index, input ioctl_wait,
	output reg [32:0] TIMESTAMP,
	input [31:0] sd_lba[VDNUM], input [5:0] sd_blk_cnt[VDNUM], input [VDNUM-1:0] sd_rd, sd_wr,
	output reg [VDNUM-1:0] sd_ack, output reg [13:0] sd_buff_addr, output reg [7:0] sd_buff_dout,
	input [7:0] sd_buff_din[VDNUM], output reg sd_buff_wr,
	output reg [VDNUM-1:0] img_mounted, output reg img_readonly, output reg [63:0] img_size
);
	reg [7:0] rom[0:2097151];
	reg [7:0] f0[0:1048575], f1[0:1048575];   // the .sav and pack A
	integer len0 = 0, written0 = 0, written1 = 0;
	reg on = 1;
	initial begin
		{forced_scandoubler, buttons, status, ps2_key, ioctl_download, ioctl_wr, ioctl_addr, ioctl_dout, ioctl_index,
		 TIMESTAMP, sd_ack, sd_buff_addr, sd_buff_dout, sd_buff_wr, img_mounted, img_readonly, img_size} = '0;
		status[15:13] = 0;
	end

	reg [2:0] w = 0;
	always @(posedge clk_sys) w <= {w[1:0], ioctl_wait};

	// A ROM and its save, in Main_MiSTer's order. stop_at cuts the file short,
	// swap exchanges two neighbouring bytes on the way.
	task automatic rom_file(input integer len, input integer save_len, input integer stop_at, input integer swap);
		integer i, j;
		begin
			@(negedge clk_sys); ioctl_index = 0; ioctl_download = 1;
			repeat (4) @(negedge clk_sys);
			for (i = 0; i < stop_at; i = i + 1) begin
				while (w != 0) @(negedge clk_sys);
				j = (i == swap) ? i + 1 : (i == swap + 1) ? i - 1 : i;
				ioctl_addr = j[26:0]; ioctl_dout = rom[j]; ioctl_wr = 1; @(negedge clk_sys);
				ioctl_wr = 0; repeat (3) @(negedge clk_sys);
			end
			len0 = save_len;
			mount(0, save_len, 0);
			@(negedge clk_sys); ioctl_download = 0;
		end
	endtask
	task automatic mount(input integer d, input integer size, input ro);
		begin
			@(negedge clk_sys); img_size = 64'(size); img_readonly = ro; img_mounted = 3'd1 << d;
			repeat (20) @(negedge clk_sys); img_mounted = 0;
		end
	endtask

	integer d, i, base;
	always begin
		@(negedge clk_sys);
		if (on) for (d = 0; d < 2; d = d + 1) begin
			base = sd_lba[d] * 512;
			if (sd_blk_cnt[d] !== 6'd0) $fatal(1, "block count");
			if (sd_rd[d]) begin
				sd_ack[d] = 1;
				for (i = 0; i < 512; i = i + 1) begin
					sd_buff_addr = i[13:0]; sd_buff_dout = (d == 0) ? f0[base+i] : f1[base+i];
					sd_buff_wr = 1; @(negedge clk_sys);
				end
				sd_buff_wr = 0; sd_ack = 0; @(negedge clk_sys);
			end
			else if (sd_wr[d]) begin
				sd_ack[d] = 1;
				for (i = 0; i < 512; i = i + 1) begin
					sd_buff_addr = i[13:0]; repeat (2) @(negedge clk_sys);
					if (d == 0) f0[base+i] = sd_buff_din[0]; else f1[base+i] = sd_buff_din[1];
				end
				if (d == 0) written0 = written0 + 1; else written1 = written1 + 1;
				sd_ack = 0; @(negedge clk_sys);
			end
		end
	end
endmodule

module tb_top;
	reg osd = 0;
	wire [12:0] a; wire [1:0] ba; wire [15:0] dq; wire [1:0] disk; wire dqml, dqmh, ncs, ncas, nras, nwe, cke, ck, led;
	emu top (
		.CLK_50M(1'b0), .RESET(1'b0), .OSD_STATUS(osd), .LED_USER(led), .LED_DISK(disk),
		.SDRAM_A(a), .SDRAM_BA(ba), .SDRAM_DQ(dq), .SDRAM_DQML(dqml), .SDRAM_DQMH(dqmh), .SDRAM_nCS(ncs),
		.SDRAM_nCAS(ncas), .SDRAM_nRAS(nras), .SDRAM_nWE(nwe), .SDRAM_CKE(cke), .SDRAM_CLK(ck));
	sdram_chip_beh chip (.clk(top.clk_sdram), .dq(dq), .a(a), .ba(ba), .dqml(dqml), .dqmh(dqmh),
		.ncs(ncs), .nras(nras), .ncas(ncas), .nwe(nwe), .cke(cke));
	wire clk = top.clk_sys;
`ifndef PSION_ORIGINAL
	// Initialise only the RAM fitted here, to save time; tb_block_dma does all 2MB.
	defparam top.block_dma.RAM_BLOCKS = 1024;
`endif

`ifdef PSION_ORIGINAL
	localparam integer ROM = 524288, RAM = 262144;
`else
	localparam integer ROM = 1048576, RAM = 524288;
`endif
	integer checks = 0, fails = 0, k, bad, w;
	function automatic [7:0] pat(input integer x, input integer s);
		pat = 8'((x * 29) ^ (x >> 7) ^ (x >> 13) ^ (s * 71));
	endfunction
	task check(input ok, input string what);
		checks = checks + 1;
		if (!ok) begin fails = fails + 1; $display("FAIL %0t: %s", $time, what); end
	endtask

	// F000:0000: count this start in [1000], put the ROM's number in [1002], write
	// two bytes to the pack at 000100, read the next six to [1008], then count in
	// [1004] and compare for ever.
	task program_rom(input [7:0] id);
		reg [8*160-1:0] p; integer n;
		begin
			for (k = 0; k < ROM; k = k + 1) top.hps_io.rom[k] = pat(k, {24'd0, id});
			p = {
				8'hFA, 16'h31C0, 16'h8ED8, 16'h8ED0, 24'hBC0030,       // cli; ds = ss = 0; sp = 3000
				32'hFF060010,                                          // inc word [1000]
				8'hB8, id, 8'h00, 24'hA30210,                          // mov [1002],id
				16'h31DB, 32'h891E0410,                                // bx = [1004] = 0
`ifdef PSION_ORIGINAL
				32'hB001E68E,                                          // channel A
`else
				32'hB002E68E,                                          // channel A
`endif
				40'hB083E68C9B, 40'hB001E68A9B, 40'hB000E68A9B,        // address 0001xx
				40'hB080E68C9B, 48'hA00010E68A9B, 40'hB05AE68A9B, 8'h90, // [1000], 5A
				// Read on from 000102. The pack file system takes the reply with
				// the instruction after the request, without a POLL in between.
				56'h9BB0C0E68CE48A, 24'hA20810, 56'h9BB0C0E68CE48A, 24'hA20910,
				56'h9BB0C0E68CE48A, 24'hA20A10, 56'h9BB0C0E68CE48A, 24'hA20B10,
				40'h9BB0D0E68C, 24'h9BE48A, 24'hA20C10, 24'h9BE48A, 24'hA20D10, // sequential
				8'h43, 32'hFF060410, 32'h391E0410, 16'h74F5,           // inc bx; inc [1004]; cmp; je
				48'hC7060610ADDE, 16'hEBFE, 8'h90 };
			n = 160;
			while (p[8*160-1 -: 8] == 0) begin p = p << 8; n = n - 1; end
			for (k = 0; k < n; k = k + 1) top.hps_io.rom[ROM - 65536 + k] = p[8*(159-k) +: 8];
			{top.hps_io.rom[ROM-16], top.hps_io.rom[ROM-15], top.hps_io.rom[ROM-14],
			 top.hps_io.rom[ROM-13], top.hps_io.rom[ROM-12]} = 40'hEA000000F0;
		end
	endtask
	task idle();
		begin repeat (200) @(negedge clk); while (top.dma_busy || top.nvram_loading) @(negedge clk); repeat (20) @(negedge clk); end
	endtask
	task save();
		begin
			@(negedge clk) top.hps_io.status[10] = 1; repeat (20) @(negedge clk); top.hps_io.status[10] = 0; idle();
		end
	endtask
	task clear_file(input integer s);
		for (k = 0; k < 1048576; k = k + 1) top.hps_io.f0[k] = (s == 0) ? 8'h00 : pat(k, s);
	endtask
	// everything the program leaves alone must be as it was
	task untouched(input integer s, input string what);
		begin
			bad = 0;
			for (k = 0; k < RAM; k = k + 1)
				if ((k < 32'h1000 || k >= 32'h1010) && top.hps_io.f0[k] !== (s == 0 ? 8'h00 : pat(k, s))) bad = bad + 1;
			check(bad == 0, what);
		end
	endtask
	function automatic [15:0] fw(input integer x); fw = {top.hps_io.f0[x+1], top.hps_io.f0[x]}; endfunction

	initial begin
		repeat (100) @(negedge clk);
		check(top.reset, "held in reset without a ROM");

		if ($test$plusargs("damaged")) begin program_rom(8'hA1); damaged(); end
		else begin
		// ROM A with a save
		program_rom(8'hA1); clear_file(5);
		{top.hps_io.f0[32'h1001], top.hps_io.f0[32'h1000]} = 16'd41;
		top.hps_io.rom_file(ROM, RAM, ROM, -9);
		repeat (20) @(negedge clk); check(top.reset, "held in reset until the RAM is ready");
		idle(); repeat (20000) @(negedge clk);
		check(!top.reset && top.hps_io.written0 == 0, "running, nothing written back by itself");
		save();
		check(fw(32'h1000) == 42 && fw(32'h1002) == 16'h00A1, "program ran on the restored RAM");
		check(fw(32'h1004) > 20 && fw(32'h1006) == {pat(32'h1007, 5), pat(32'h1006, 5)}, "RAM is consistent");
		untouched(5, "save equals the restored RAM elsewhere");
		check(top.hps_io.written0 == RAM / 512, "one pass over the fitted RAM");
		w = {16'd0, fw(32'h1004)};
		repeat (5000) @(negedge clk); save();
		check(fw(32'h1004) != w[15:0] && fw(32'h1006) == {pat(32'h1007, 5), pat(32'h1006, 5)}, "program carried on after the save");

		// A RAM pack, written by the program after a reset
		for (k = 0; k < 65536; k = k + 1) top.hps_io.f1[k] = pat(k, 7);
		top.hps_io.mount(1, 65536, 0); idle();
		check(top.ssda_size == 65536 && top.hps_io.written1 == 0, "pack loaded");
		@(negedge clk) top.hps_io.status[0] = 1; repeat (50) @(negedge clk); top.hps_io.status[0] = 0;
		repeat (20000) @(negedge clk);
		check(led && disk == 2'b11 && top.hps_io.written1 == 0, "lights on while blocks wait");
		top.hps_io.on = 0; osd = 1;
		for (k = 0; k < 200000 && !top.sd_wr[1]; k = k + 1) @(negedge clk);
		repeat (1000) @(negedge clk);
		check(led && disk == 2'b11 && top.sd_wr[1], "lights on until the card has it");
		top.hps_io.on = 1;
		idle(); osd = 0;
		check(top.hps_io.f1[32'h100] == 8'd43 && top.hps_io.f1[32'h101] == 8'h5A && (top.hps_io.written1 == 1 || top.hps_io.written1 == 2), "pack write reached the image");
		bad = 0; for (k = 0; k < 65536; k = k + 1) if (k != 256 && k != 257 && top.hps_io.f1[k] !== pat(k, 7)) bad = bad + 1;
		check(bad == 0, "rest of the image unchanged");
		save();
		check({fw(32'h1008), fw(32'h100A), fw(32'h100C)} == {pat(259, 7), pat(258, 7), pat(261, 7), pat(260, 7), pat(263, 7), pat(262, 7)},
		      "pack replies are there for the next instruction");

		// ROM B while a save of A is running: nothing of A may reach B's file
		@(negedge clk) top.hps_io.status[10] = 1; repeat (20) @(negedge clk); top.hps_io.status[10] = 0;
		repeat (3000) @(negedge clk);
		top.hps_io.on = 0; repeat (2000) @(negedge clk);
		program_rom(8'hB2); clear_file(0); w = top.hps_io.written0;
		fork
			top.hps_io.rom_file(ROM, 0, ROM, -9);
			begin repeat (5000) @(negedge clk); top.hps_io.on = 1; end
		join
		idle(); repeat (20000) @(negedge clk);
		check(top.hps_io.written0 == w && !top.reset, "old save abandoned");
		save();
		check(fw(32'h1000) == 1 && fw(32'h1002) == 16'h00B2, "ROM B started on clean RAM");
		untouched(0, "nothing of ROM A left");


		lose_lock();
		end

		$display("top: %0d checks, %0d failures", checks, fails);
		if (fails != 0) $fatal(1, "whole-core bench failed");
		$finish;
	end
	// Damaged ROM files never run (a separate run: +damaged)
	task damaged();
		begin
			w = top.hps_io.written0;
			top.hps_io.rom_file(ROM, RAM, ROM - 1, -9); repeat (2000) @(negedge clk);
			check(top.reset && !top.rom_loaded, "short ROM refused"); save_try();
			check(top.hps_io.written0 == w, "no save without a ROM");
			top.hps_io.rom_file(ROM, RAM, ROM, 100); repeat (2000) @(negedge clk);
			check(top.reset && !top.rom_loaded, "ROM out of order refused");

			// Lock lost for less than a system clock in the middle of a download
			fork
				top.hps_io.rom_file(ROM, RAM, ROM, -9);
				begin
					repeat (70000) @(negedge clk);
					@(posedge clk) #10 top.pll.locked = 0; #6 top.pll.locked = 1;
				end
			join
			repeat (2000) @(negedge clk);
			check(top.reset && !top.rom_loaded, "ROM refused after a glitch of the PLL lock");

			// ... and a good one afterwards does
			top.hps_io.rom_file(ROM, RAM, ROM, -9); idle(); repeat (2000) @(negedge clk);
			check(!top.reset, "good ROM accepted after bad ones");

			// Lock lost for a moment while the RAM is being saved
			@(negedge clk) top.hps_io.status[10] = 1; repeat (20) @(negedge clk); top.hps_io.status[10] = 0;
			repeat (3000) @(negedge clk);
			@(posedge clk) #10 top.pll.locked = 0; #6 top.pll.locked = 1;
			repeat (20000) @(negedge clk);
			check(!top.dma_busy && top.reset && !top.rom_loaded && top.hps_io.written0 < w + RAM / 512, "save given up when the memory is lost");
			top.hps_io.rom_file(ROM, RAM, ROM, -9); idle(); repeat (2000) @(negedge clk);
			w = top.hps_io.written0; save();
			check(!top.reset && top.hps_io.written0 == w + RAM / 512, "complete save after that");

			// Lock lost with the machine running, then everything loaded again
			lose_lock();
			top.hps_io.rom_file(ROM, RAM, ROM, -9); idle(); repeat (2000) @(negedge clk);
			check(!top.reset, "ROM accepted after lost memory");
		end
	endtask
	task lose_lock();
		begin
			top.pll.locked = 0; repeat (20) @(negedge clk); top.pll.locked = 1;
			repeat (200) @(negedge clk);
			check(!top.mem_lost && top.reset && !top.rom_loaded && top.ssda_size == 0, "lost memory: ROM and packs must be loaded again");
		end
	endtask
	task save_try();
		begin @(negedge clk) top.hps_io.status[10] = 1; repeat (20) @(negedge clk); top.hps_io.status[10] = 0; repeat (3000) @(negedge clk); end
	endtask
	initial begin #4000000000; $fatal(1, "timeout"); end
endmodule
