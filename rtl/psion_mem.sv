//============================================================================
//  Psion Series 3 family for MiSTer — SDRAM arbiter (ROM/RAM/SSD packs)
//
//  Serves, over the single byte-wide SDRAM controller (Sorgelig MT48LC16M16A2
//  in 8-bit mode, clk_sdram = 73.728 MHz = 2x clk_sys, phase-aligned):
//    - 1MB/2MB EPOC16 ROM word fetches (two byte reads; the CPU is frozen by
//      rom_stall while the word assembles, so latency is invisible)
//    - the two SSD pack byte ports (read -> valid, write fire-and-forget)
//    - byte loads with back-pressure: the ROM from ioctl, and the battery RAM
//      and pack images from psion_block_dma
//    - psion_block_dma's reads of changed pack blocks
//
//  SDRAM layout: ROM 0x0000000, SSD A 0x0800000, SSD B 0x1000000,
//  battery RAM 0x1800000 (up to 2MB).
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_mem
(
	input             sdram_clk,     // 73.728 MHz
	input             init,

	// download (clk_sys domain, sampled synchronously via 2x relationship)
	input             dl_active,     // any relevant ioctl download in progress
	input       [1:0] dl_target,     // 0 = ROM, 1 = SSD A, 2 = SSD B
	input             dl_wr,         // byte write strobe (clk_sys pulse)
	input      [23:0] dl_addr,
	input       [7:0] dl_data,
	output            dl_wait,       // back-pressure to the HPS

	// ROM word port (CPU frozen by rom_stall = rom_rd | rom_busy)
	input             rom_rd,        // clk_sys pulse
	input      [19:0] rom_word_addr,
	output reg [15:0] rom_q,
	output reg        rom_busy,

	// RAM word port — the scalable battery-backed RAM lives in SDRAM, not BRAM
	// (it does not fit the Cyclone V's M10K). 2-byte read like ROM; byte writes
	// honour the byte enables. CPU frozen by ram_stall = ram_rd | ram_wr | ram_busy.
	input             ram_rd,        // clk_sys pulse
	input             ram_wr,        // clk_sys pulse
	input      [19:0] ram_word_addr,
	input      [15:0] ram_din,
	input       [1:0] ram_be,
	output reg [15:0] ram_q,
	output reg        ram_busy,

	// SSD byte ports
	input             ssdA_rd, ssdA_wr,
	input      [23:0] ssdA_addr,
	input       [7:0] ssdA_din,
	output reg  [7:0] ssdA_q,
	output reg        ssdA_valid,

	input             ssdB_rd, ssdB_wr,
	input      [23:0] ssdB_addr,
	input       [7:0] ssdB_din,
	output reg  [7:0] ssdB_q,
	output reg        ssdB_valid,

	// pack backup reads (psion_block_dma writing changed blocks to the image)
	input             bk_rd,         // clk_sys pulse
	input             bk_packB,
	input      [22:0] bk_addr,
	output reg  [7:0] bk_q,
	output reg        bk_valid,

	// SDRAM controller
	output reg [24:0] sd_addr,
	output reg        sd_we,
	output reg        sd_rd,
	output reg  [7:0] sd_din,
	input       [7:0] sd_dout,
	input             sd_ready
);

localparam [24:0] ROM_BASE  = 25'h0000000;
localparam [24:0] SSDA_BASE = 25'h0800000;
localparam [24:0] SSDB_BASE = 25'h1000000;
localparam [24:0] RAM_BASE  = 25'h1800000;   // up to 2MB battery-backed RAM

// request capture (edge detect on the clk_sys pulses)
reg dl_wr_1, rom_rd_1, sa_rd_1, sa_wr_1, sb_rd_1, sb_wr_1, ram_rd_1, ram_wr_1, bk_rd_1;

reg        pend_dl;
reg [24:0] dl_a;
reg  [7:0] dl_d;
reg        pend_rom, rom_hi;
reg        pend_sa_rd, pend_sa_wr, pend_sb_rd, pend_sb_wr;
reg        pend_ram_rd, pend_ram_wr, pend_bk;
reg [19:0] ram_a;
reg [15:0] ram_wd;
reg  [1:0] ram_be_l;

// op in flight
localparam [3:0] OP_NONE=0, OP_DL=1, OP_ROM0=2, OP_ROM1=3, OP_SA_R=4, OP_SA_W=5,
                 OP_SB_R=6, OP_SB_W=7, OP_RAM0=8, OP_RAM1=9, OP_RAM_WL=10, OP_RAM_WH=11, OP_BK=12;
reg [3:0] inflight;
// Cycles since the current op was issued. The SDRAM controller registers the
// request edge, so ready remains stale-high briefly after sd_rd/sd_we. Waiting
// before accepting ready prevents an early retire and makes this adapter
// independent of the controller's precise read/write latency.
reg [2:0] wait_cnt;

assign dl_wait = dl_active & (pend_dl | (inflight == OP_DL));

always @(posedge sdram_clk) begin
	sd_we <= 0;
	sd_rd <= 0;

	if (wait_cnt != 0) wait_cnt <= wait_cnt - 1'd1;

	dl_wr_1  <= dl_wr;
	rom_rd_1 <= rom_rd;
	sa_rd_1  <= ssdA_rd;  sa_wr_1 <= ssdA_wr;
	sb_rd_1  <= ssdB_rd;  sb_wr_1 <= ssdB_wr;
	ram_rd_1 <= ram_rd;   ram_wr_1 <= ram_wr;

	if (dl_wr & ~dl_wr_1) begin
		pend_dl <= 1;
		dl_a <= (dl_target == 2'd1 ? SSDA_BASE : dl_target == 2'd2 ? SSDB_BASE :
		         dl_target == 2'd3 ? RAM_BASE  : ROM_BASE)          // 3 = .sav RAM restore
		      + {1'b0, dl_addr};
		dl_d <= dl_data;
	end
	if (rom_rd & ~rom_rd_1) begin
		pend_rom <= 1;
		rom_busy <= 1;
	end
	if (ram_rd & ~ram_rd_1) begin
		pend_ram_rd <= 1;
		ram_busy    <= 1;
		ram_a       <= ram_word_addr;
	end
	if (ram_wr & ~ram_wr_1) begin
		pend_ram_wr <= 1;
		ram_busy    <= 1;
		ram_a       <= ram_word_addr;
		ram_wd      <= ram_din;
		ram_be_l    <= ram_be;
	end
	if (ssdA_rd & ~sa_rd_1) begin pend_sa_rd <= 1; ssdA_valid <= 0; end
	if (ssdA_wr & ~sa_wr_1) pend_sa_wr <= 1;
	if (ssdB_rd & ~sb_rd_1) begin pend_sb_rd <= 1; ssdB_valid <= 0; end
	if (ssdB_wr & ~sb_wr_1) pend_sb_wr <= 1;
	bk_rd_1 <= bk_rd;
	if (bk_rd & ~bk_rd_1) begin pend_bk <= 1; bk_valid <= 0; end

	// Retire only after the stale-high window has elapsed. The controller drops
	// ready for every request and raises it when sd_dout is valid.
	if (sd_ready && wait_cnt == 0 && inflight != OP_NONE) begin
		case (inflight)
			OP_DL:   inflight <= OP_NONE;
			OP_ROM0: begin
				rom_q[7:0] <= sd_dout;
				// chain the high byte of the word
				sd_addr  <= {4'd0, rom_word_addr, 1'b1};
				sd_rd    <= 1;
				wait_cnt <= 3'd3;
				inflight <= OP_ROM1;
			end
			OP_ROM1: begin
				rom_q[15:8] <= sd_dout;
				rom_busy    <= 0;
				inflight    <= OP_NONE;
			end
			OP_SA_R: begin ssdA_q <= sd_dout; ssdA_valid <= 1; inflight <= OP_NONE; end
			OP_SA_W: inflight <= OP_NONE;
			OP_SB_R: begin ssdB_q <= sd_dout; ssdB_valid <= 1; inflight <= OP_NONE; end
			OP_SB_W: inflight <= OP_NONE;
			OP_BK:   begin bk_q <= sd_dout; bk_valid <= 1; inflight <= OP_NONE; end
			OP_RAM0: begin
				ram_q[7:0] <= sd_dout;
				// chain the high byte of the word
				sd_addr  <= RAM_BASE + {4'd0, ram_a, 1'b1};
				sd_rd    <= 1;
				wait_cnt <= 3'd3;
				inflight <= OP_RAM1;
			end
			OP_RAM1: begin ram_q[15:8] <= sd_dout; ram_busy <= 0; inflight <= OP_NONE; end
			OP_RAM_WL: begin
				if (ram_be_l[1]) begin           // chain the high byte write
					sd_addr  <= RAM_BASE + {4'd0, ram_a, 1'b1};
					sd_din   <= ram_wd[15:8];
					sd_we    <= 1;
					wait_cnt <= 3'd3;
					inflight <= OP_RAM_WH;
				end
				else begin ram_busy <= 0; inflight <= OP_NONE; end
			end
			OP_RAM_WH: begin ram_busy <= 0; inflight <= OP_NONE; end
			default: inflight <= OP_NONE;
		endcase
	end

	// Issue the next op when the bus is idle (ready high, settle elapsed) and
	// nothing is in flight (priority: download, ROM, RAM, SSD A, SSD B, backup). The ROM high
	// byte is chained inside the OP_ROM0 retire above, so OP_ROM0 never idles.
	if (sd_ready && wait_cnt == 0 && inflight == OP_NONE &&
	    (pend_dl | pend_rom | pend_ram_rd | pend_ram_wr |
	     pend_sa_rd | pend_sa_wr | pend_sb_rd | pend_sb_wr | pend_bk)) begin
		wait_cnt <= 3'd3;
		if (pend_dl) begin
			sd_addr  <= dl_a;
			sd_din   <= dl_d;
			sd_we    <= 1;
			pend_dl  <= 0;
			inflight <= OP_DL;
		end
		else if (pend_rom) begin
			sd_addr  <= {4'd0, rom_word_addr, 1'b0};
			sd_rd    <= 1;
			pend_rom <= 0;
			inflight <= OP_ROM0;
		end
		else if (pend_ram_rd) begin
			sd_addr     <= RAM_BASE + {4'd0, ram_a, 1'b0};
			sd_rd       <= 1;
			pend_ram_rd <= 0;
			inflight    <= OP_RAM0;
		end
		else if (pend_ram_wr) begin
			pend_ram_wr <= 0;
			if (ram_be_l[0]) begin              // low byte first
				sd_addr  <= RAM_BASE + {4'd0, ram_a, 1'b0};
				sd_din   <= ram_wd[7:0];
				sd_we    <= 1;
				inflight <= OP_RAM_WL;          // may chain the high byte on retire
			end
			else if (ram_be_l[1]) begin         // high byte only
				sd_addr  <= RAM_BASE + {4'd0, ram_a, 1'b1};
				sd_din   <= ram_wd[15:8];
				sd_we    <= 1;
				inflight <= OP_RAM_WH;
			end
			else begin                          // be == 0 (shouldn't happen): no-op
				ram_busy <= 0;
			end
		end
		else if (pend_sa_rd) begin
			sd_addr    <= SSDA_BASE + {1'b0, ssdA_addr};
			sd_rd      <= 1;
			pend_sa_rd <= 0;
			inflight   <= OP_SA_R;
		end
		else if (pend_sa_wr) begin
			sd_addr    <= SSDA_BASE + {1'b0, ssdA_addr};
			sd_din     <= ssdA_din;
			sd_we      <= 1;
			pend_sa_wr <= 0;
			inflight   <= OP_SA_W;
		end
		else if (pend_sb_rd) begin
			sd_addr    <= SSDB_BASE + {1'b0, ssdB_addr};
			sd_rd      <= 1;
			pend_sb_rd <= 0;
			inflight   <= OP_SB_R;
		end
		else if (pend_sb_wr) begin
			sd_addr    <= SSDB_BASE + {1'b0, ssdB_addr};
			sd_din     <= ssdB_din;
			sd_we      <= 1;
			pend_sb_wr <= 0;
			inflight   <= OP_SB_W;
		end
		else if (pend_bk) begin             // last: a queued pack write goes first
			sd_addr  <= (bk_packB ? SSDB_BASE : SSDA_BASE) + {2'b00, bk_addr};
			sd_rd    <= 1;
			pend_bk  <= 0;
			inflight <= OP_BK;
		end
	end

	if (init) begin
		pend_dl <= 0; pend_rom <= 0; rom_busy <= 0;
		pend_sa_rd <= 0; pend_sa_wr <= 0; pend_sb_rd <= 0; pend_sb_wr <= 0;
		pend_ram_rd <= 0; pend_ram_wr <= 0; ram_busy <= 0;
		ssdA_valid <= 0; ssdB_valid <= 0; pend_bk <= 0; bk_valid <= 0;
		inflight <= OP_NONE;
		wait_cnt <= 0;
	end
end

endmodule
