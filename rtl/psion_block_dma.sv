//============================================================================
//  Psion Series 3 family for MiSTer — storage engine
//
//  Moves 512-byte blocks between MiSTer's three mounted images and SDRAM:
//
//    drive 0  battery RAM (<ROM>.sav, mounted by the ROM file slot)
//             restored before the firmware runs, saved on request
//    drive 1  SSD pack A      loaded when mounted; blocks the machine has
//    drive 2  SSD pack B      written go back to the image by themselves
//
//  Rules that keep data safe:
//   - Every new ROM gets the whole of RAM initialised before it runs: the part
//     its .sav covers is restored and the rest cleared, whatever machine is
//     selected now or later. Nothing can be saved until that has finished.
//   - A .sav that is not a whole number of blocks is not ours: it is neither
//     used nor written.
//   - A new mount or ROM abandons any transfer still running for that drive:
//     the remaining blocks belong to the old file.
//   - A download from the HPS goes first: loading pauses between bytes.
//   - A pack is "out of the machine" from the moment its image changes until
//     the new one is completely loaded.
//   - A changed block's flag is cleared before the block is read. A write that
//     lands during the read sets it again and the block is written once more.
//   - Changed blocks are written after a short quiet spell, and at once while
//     the OSD is open, because MiSTer replaces a pack's file without asking.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_block_dma #(
	parameter integer QUIET_CLKS = 18_432_000,
	parameter integer RAM_BLOCKS = 4096      // initialised for every ROM
)
(
	input             clk,
	input             reset,        // SDRAM contents lost: forget everything in it

	// MiSTer image mounts (img_size/img_readonly valid with img_mounted)
	input       [2:0] img_mounted,
	input             img_readonly,
	input      [63:0] img_size,

	input             rom_start,    // a ROM download is in progress
	input             ram_enable,   // a complete ROM and its profile are known
	input             flush_now,    // write changed blocks without waiting
	input             host_busy,    // a ROM/profile download owns the memory port

	output reg [31:0] sd_lba,
	output reg  [2:0] sd_rd,
	output reg  [2:0] sd_wr,
	input       [2:0] sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	output      [7:0] sd_buff_din,
	input             sd_buff_wr,

	input             save_trig,
	input       [1:0] fitted_ram,   // 0=256K, 1=512K, 2=1M, 3=2M

	// SDRAM byte writes, through psion_mem's download port
	output            mem_writing,  // port in use: hold the HPS
	output      [1:0] mem_target,   // 1 = pack A, 2 = pack B, 3 = battery RAM
	output reg [22:0] mem_addr,     // also the address of every read
	output reg        mem_we,
	output reg  [7:0] mem_wdata,
	input             mem_wait,

	// battery RAM reads, through the machine's save port
	input       [7:0] ram_q,
	input             ram_q_wait,

	// pack reads, through psion_mem's backup port
	output reg        pack_rd,
	input       [7:0] pack_q,
	input             pack_q_valid,

	// the machine's writes to the packs
	input             packA_wr,
	input      [22:0] packA_addr,
	input             packB_wr,
	input      [22:0] packB_addr,

	// pack state for the machine; *_change pulses on removal and insertion
	output reg [23:0] packA_size,   // 0 = no pack
	output reg [23:0] packB_size,
	output reg        packA_protect,
	output reg        packB_protect,
	output reg        packA_change,
	output reg        packB_change,

	output            loading,      // battery RAM not ready: hold the machine in reset
	output            saving,       // battery RAM save: hold the CPU
	output            busy
);

localparam [4:0]
	S_IDLE    = 5'd0,
	S_LD_BLK  = 5'd1,  S_LD_REQ  = 5'd2,  S_LD_ACK  = 5'd3,  S_LD_END  = 5'd4,
	S_LD_ADDR = 5'd5,  S_LD_WR   = 5'd6,  S_LD_HI   = 5'd7,  S_LD_LO   = 5'd8,
	S_FL_ADDR = 5'd9,  S_FL_READ = 5'd10, S_FL_TEST = 5'd11, S_FL_CLR  = 5'd12,
	S_SV_ADDR = 5'd13, S_SV_WAIT = 5'd14, S_SV_BUF  = 5'd15, S_SV_NEXT = 5'd16,
	S_SV_REQ  = 5'd17, S_SV_ACK  = 5'd18, S_SV_END  = 5'd19;

reg  [4:0] state = S_IDLE;
reg  [1:0] drv = 0;
reg [13:0] lba = 0;
reg [14:0] blocks = 0;        // blocks in this transfer
reg [14:0] file_blocks = 0;   // of which come from the image; the rest is zero
reg  [8:0] ba = 0;
reg        fill = 0;
reg        flash_lo = 0, flash = 0;
reg  [1:0] settle = 0;

// ---------------------------------------------------------------- mounts
reg  [2:0] mounted_1 = 0, pend = 0, writable = 0;
reg [23:0] size[0:2];
reg        save_pend = 0;
reg        ram_ready = 0;     // RAM holds this ROM's memory
reg        rom_1 = 0;
integer n;
initial begin
	for (n = 0; n < 3; n = n + 1) size[n] = 0;
	{sd_lba, sd_rd, sd_wr} = 0;
	{mem_addr, mem_we, mem_wdata, pack_rd} = 0;
	{packA_size, packB_size, packA_protect, packB_protect, packA_change, packB_change} = 0;
end

wire [2:0] mount_ev  = img_mounted & ~mounted_1;
wire [2:0] drv_bit   = 3'd1 << drv;
wire       abandon   = |(pend & drv_bit);
wire       acked     = |(sd_ack & drv_bit);
wire [14:0] ram_blocks = 15'd512 << fitted_ram;

// psion_ssd.cpp call_load: 64K..8M, powers of two only.
function pack_ok(input [23:0] s);
	pack_ok = (s[15:0] == 0) && (s[23:16] != 0) && ((s & (s - 1'd1)) == 0);
endfunction

// ------------------------------------------------- changed-block flags
reg  [1:0] dirty = 0;
reg        mapA_q, mapB_q;
reg        mapA[0:16383];
reg        mapB[0:16383];
initial for (n = 0; n < 16384; n = n + 1) begin mapA[n] = 0; mapB[n] = 0; end
localparam integer QW = $clog2(QUIET_CLKS + 1);
localparam [QW-1:0] QUIET = QUIET_CLKS[QW-1:0];
reg [QW-1:0] quiet = 0;

wire map_clr  = (state == S_FL_CLR) || (state == S_LD_BLK);
wire clr_done = (drv == 2'd1) ? !packA_wr : (drv == 2'd2) ? !packB_wr : 1'b1;

always @(posedge clk) begin
	if (packA_wr)                     mapA[packA_addr[22:9]] <= 1'b1;
	else if (map_clr && drv == 2'd1)  mapA[lba] <= 1'b0;
	mapA_q <= mapA[lba];
end
always @(posedge clk) begin
	if (packB_wr)                     mapB[packB_addr[22:9]] <= 1'b1;
	else if (map_clr && drv == 2'd2)  mapB[lba] <= 1'b0;
	mapB_q <= mapB[lba];
end

// ---------------------------------------------------------- block buffer
wire [15:0] buf_q_a, buf_q_b;
reg         buf_wr_b = 0;
psion_dpram #(.ADDRWIDTH(9)) blockbuf
(
	.clock(clk),
	.address_a(sd_buff_addr), .data_a({8'd0, sd_buff_dout}),
	.be_a(2'b01), .wren_a(sd_buff_wr & acked), .q_a(buf_q_a),
	.address_b(ba), .data_b({8'd0, (drv == 0) ? ram_q : pack_q}),
	.be_b(2'b01), .wren_b(buf_wr_b), .q_b(buf_q_b)
);
assign sd_buff_din = buf_q_a[7:0];

assign mem_writing = (state > S_LD_ADDR) && (state <= S_LD_LO);
assign mem_target  = (drv == 0) ? 2'd3 : drv;
assign loading     = !ram_ready;
assign saving      = (state >= S_SV_ADDR) && (drv == 0);
assign busy        = (state != S_IDLE) || (dirty != 0);

wire       ram_first = pend[0] && ram_enable;
wire       go_ram    = ram_first && !host_busy;
wire [1:0] next_pack = pend[1] ? 2'd1 : 2'd2;
wire last_block = ({1'b0, lba} == blocks - 1'd1);

always @(posedge clk) begin
	mem_we       <= 0;
	pack_rd      <= 0;
	buf_wr_b     <= 0;
	packA_change <= 0;
	packB_change <= 0;
	if (settle != 0) settle <= settle - 1'd1;

	case (state)
	S_IDLE: begin
		lba <= 0;
		ba  <= 0;
		if (go_ram) begin
			drv         <= 2'd0;
			pend[0]     <= 0;
			blocks      <= RAM_BLOCKS[14:0];
			file_blocks <= size[0][23:9];
			state       <= S_LD_BLK;
		end
		else if (ram_first) ;       // nothing may run ahead of a due restore
		else if (save_pend) begin
			save_pend <= 0;
			if (writable[0] && ram_ready) begin
				drv      <= 2'd0;
				blocks   <= ram_blocks;
				mem_addr <= 0;      // valid before `saving` reaches the save port
				state    <= S_SV_ADDR;
			end
		end
		else if (pend[2:1] != 0 && !host_busy) begin
			drv         <= next_pack;
			pend[next_pack] <= 0;
			blocks      <= size[next_pack][23:9];
			file_blocks <= size[next_pack][23:9];
			if (pack_ok(size[next_pack])) state <= S_LD_BLK;
		end
		else if (dirty != 0 && (quiet == 0 || flush_now)) begin
			drv    <= dirty[0] ? 2'd1 : 2'd2;
			blocks <= dirty[0] ? size[1][23:9] : size[2][23:9];
			if (dirty[0]) dirty[0] <= 0; else dirty[1] <= 0;
			state  <= S_FL_ADDR;
		end
	end

	// ---- image -> buffer -> SDRAM ------------------------------------------
	S_LD_BLK: if (abandon) state <= S_IDLE;
		else if (clr_done) begin
			fill  <= ({1'b0, lba} >= file_blocks);
			ba    <= 0;
			state <= ({1'b0, lba} >= file_blocks) ? S_LD_ADDR : S_LD_REQ;
		end
	S_LD_REQ: begin sd_lba <= {18'd0, lba}; sd_rd <= drv_bit; state <= S_LD_ACK; end
	S_LD_ACK: if (acked) begin sd_rd <= 0; state <= S_LD_END; end
		else if (abandon) begin sd_rd <= 0; state <= S_IDLE; end
	S_LD_END: if (!acked) state <= S_LD_ADDR;
	S_LD_ADDR: if (abandon) state <= S_IDLE; else if (!host_busy) state <= S_LD_WR;
	S_LD_WR: begin
		mem_addr  <= {lba, ba};
		mem_wdata <= fill ? 8'h00 : buf_q_b[7:0];
		mem_we    <= 1;
		if (lba == 0 && ba == 9'd0) flash_lo <= (buf_q_b[7:0] == 8'hA5);
		if (lba == 0 && ba == 9'd1) flash    <= flash_lo && (buf_q_b[7:0] == 8'hF1);
		state     <= S_LD_HI;
	end
	S_LD_HI: if (mem_wait) state <= S_LD_LO;
	S_LD_LO: if (!mem_wait) begin
		ba <= ba + 1'd1;
		if (ba != 9'd511) state <= S_LD_ADDR;
		else if (abandon) state <= S_IDLE;
		else if (!last_block) begin lba <= lba + 1'd1; state <= S_LD_BLK; end
		else begin
			if (drv == 2'd0) ram_ready <= 1;
			if (drv == 2'd1) begin
				packA_size <= size[1]; packA_change <= 1;
				packA_protect <= flash | ~writable[1];
			end
			if (drv == 2'd2) begin
				packB_size <= size[2]; packB_change <= 1;
				packB_protect <= flash | ~writable[2];
			end
			state <= S_IDLE;
		end
	end

	// ---- find the next changed block of a pack ------------------------------
	S_FL_ADDR: state <= abandon ? S_IDLE : S_FL_READ;
	S_FL_READ: state <= S_FL_TEST;
	S_FL_TEST: if ((drv == 2'd1) ? mapA_q : mapB_q) state <= S_FL_CLR;
		else if (last_block) state <= S_IDLE;
		else begin lba <= lba + 1'd1; state <= S_FL_ADDR; end
	S_FL_CLR: if (clr_done) begin ba <= 0; state <= S_SV_ADDR; end

	// ---- SDRAM -> buffer -> image ------------------------------------------
	S_SV_ADDR: begin
		mem_addr <= {lba, ba};
		pack_rd  <= (drv != 0);
		settle   <= 2'd3;       // pack_q_valid is stale until the read is seen
		state    <= abandon ? S_IDLE : S_SV_WAIT;
	end
	S_SV_WAIT: if ((drv == 0) ? !ram_q_wait : (settle == 0 && pack_q_valid)) state <= S_SV_BUF;
	S_SV_BUF:  begin buf_wr_b <= 1; state <= S_SV_NEXT; end
	S_SV_NEXT: begin
		ba    <= ba + 1'd1;
		state <= (ba == 9'd511) ? S_SV_REQ : S_SV_ADDR;
	end
	S_SV_REQ: if (abandon) state <= S_IDLE;
		else begin sd_lba <= {18'd0, lba}; sd_wr <= drv_bit; state <= S_SV_ACK; end
	S_SV_ACK: if (acked) begin sd_wr <= 0; state <= S_SV_END; end
		else if (abandon) begin sd_wr <= 0; state <= S_IDLE; end
	S_SV_END: if (!acked) begin
		if (last_block || abandon) state <= S_IDLE;
		else begin lba <= lba + 1'd1; state <= (drv == 0) ? S_SV_ADDR : S_FL_ADDR; end
	end

	default: state <= S_IDLE;
	endcase

	if (save_trig && ram_ready) save_pend <= 1;

	// Only a complete, writable pack can have changed blocks.
	if (quiet != 0) quiet <= quiet - 1'd1;
	if (packA_wr && packA_size != 0 && !packA_protect) begin dirty[0] <= 1; quiet <= QUIET; end
	if (packB_wr && packB_size != 0 && !packB_protect) begin dirty[1] <= 1; quiet <= QUIET; end

	// A new ROM: MiSTer sends the file, then mounts its save, then ends the
	// download. Until that mount there is no save.
	rom_1 <= rom_start;
	if (rom_start && !rom_1) begin
		pend[0]     <= 1;
		size[0]     <= 0;
		writable[0] <= 0;
	end

	// A mount pulse lasts many clocks; act on its first.
	mounted_1 <= img_mounted;
	for (n = 0; n < 3; n = n + 1) if (mount_ev[n]) begin
		pend[n]     <= 1;
		size[n]     <= (img_size[63:24] != 0) ? 24'd0 : img_size[23:0];
		writable[n] <= ~img_readonly;
	end
	if (mount_ev[0] && (img_size[8:0] != 0 || img_size > 64'h200000)) begin
		size[0]     <= 0;
		writable[0] <= 0;
	end
	if (mount_ev[0] || (rom_start && !rom_1)) begin ram_ready <= 0; save_pend <= 0; end
	if (mount_ev[1]) begin packA_size <= 0; packA_change <= 1; dirty[0] <= 0; end
	if (mount_ev[2]) begin packB_size <= 0; packB_change <= 1; dirty[1] <= 0; end

	if (reset) begin                // every image has to be mounted again
		state        <= S_IDLE;
		pend         <= 0;
		writable     <= 0;
		dirty        <= 0;
		save_pend    <= 0;
		ram_ready    <= 0;
		sd_rd        <= 0;
		sd_wr        <= 0;
		packA_size   <= 0;
		packB_size   <= 0;
		packA_change <= 1;
		packB_change <= 1;
	end
end

endmodule
