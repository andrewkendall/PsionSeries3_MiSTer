//============================================================================
//  Psion Series 3 family for MiSTer — ROM file receiver
//
//  Passes a ROM file from the HPS to SDRAM and decides whether the machine may
//  run it. A ROM is accepted only if every byte arrived in order, was written,
//  and the length is exactly that of a supported ROM.
//
//  The framework may deliver a byte while its wait line is already up, and the
//  storage engine may be finishing a byte of its own when a download starts, so
//  each byte is held here until the memory port is free.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_rom_loader #(
	parameter integer SIZE_1 = 32'h100000,
	parameter integer SIZE_2 = 32'h200000    // the larger; may equal SIZE_1
)
(
	input             clk,
	input             lost,        // SDRAM contents lost

	input             download,    // this file is being sent
	input             wr,
	input      [26:0] addr,
	input       [7:0] data,
	output            hold,        // back-pressure

	input             port_busy,   // another writer, or a write in progress
	output reg        mem_wr,
	output reg [20:0] mem_addr,
	output reg  [7:0] mem_data,

	output            busy,        // downloading or still writing
	output reg        loaded,      // a complete ROM is in SDRAM
	output reg        is_2m
);

initial {mem_wr, mem_addr, mem_data, loaded, is_2m} = 0;

reg        download_1 = 0;
reg        pending = 0, bad = 0, check = 0;
reg  [2:0] settle = 0;             // until port_busy reflects our own write
reg [21:0] count = 0;

localparam [21:0] LEN_1 = SIZE_1[21:0], LEN_2 = SIZE_2[21:0];

assign busy = download | check;
assign hold = pending | (settle != 0) | port_busy;

always @(posedge clk) begin
	download_1 <= download;
	mem_wr     <= 0;
	if (settle != 0) settle <= settle - 1'd1;

	if (pending && settle == 0 && !port_busy) begin
		mem_wr  <= 1;
		pending <= 0;
		settle  <= 3'd7;
	end

	if (download && !download_1) begin
		loaded  <= 0;
		is_2m   <= 0;
		check   <= 1;
		bad     <= 0;
		pending <= 0;
		count   <= 0;
	end

	if (download && wr) begin
		// The first byte may share the clock on which the download starts.
		if (addr != {5'd0, download_1 ? count : 22'd0} || (pending && download_1) || addr[26:21] != 0)
			bad <= 1;
		else begin
			mem_addr <= addr[20:0];
			mem_data <= data;
			pending  <= 1;
			count    <= addr[21:0] + 1'd1;
		end
	end

	if (check && !download && download_1 == 0 && !pending && settle == 0 && !port_busy) begin
		check  <= 0;
		loaded <= !bad && (count == LEN_1 || count == LEN_2);
		is_2m  <= (count == 22'h200000);
	end

	if (lost) begin
		loaded  <= 0;
		bad     <= 1;              // sticky until the next file starts
		pending <= 0;
	end
end

endmodule
