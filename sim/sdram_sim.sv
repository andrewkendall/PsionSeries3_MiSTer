//============================================================================
//  Psion Series 3a for MiSTer — behavioral SDRAM model for Verilator
//
//  Drop-in replacement for sdram.sv's *host-visible* interface
//  (init/clk/addr/dout/din/we/rd/ready) so the sim exercises the REAL
//  psion_mem arbiter instead of a C++ ROM array. It reproduces the handshake
//  behavior psion_mem depends on:
//    - `ready` is a level: high while idle, dropped one clock AFTER the rd/we
//      edge is registered, raised again when the access completes.
//
//  Backing store is a flat byte array, public so the testbench preloads ROM /
//  RAM / SSD images into it (matching the HW SDRAM layout).
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module sdram_sim #(parameter LAT = 4)   // read/write latency in clks (cosmetic)
(
	input             init,
	input             clk,
	input      [24:0] addr,
	output      [7:0] dout,
	input       [7:0] din,
	input             we,
	input             rd,
	output reg        ready
);

// 32 MB byte space (ROM/SSD/RAM regions), public for testbench preload
localparam SIZE = 32 * 1024 * 1024;
reg [7:0] mem [0:SIZE-1] /*verilator public_flat_rw*/;

reg [15:0] data;        // last 16-bit word read (both bytes)
reg [24:0] save_addr;
reg        save_we = 1'b1;
reg        old_rd, old_we;
reg [3:0]  lat;
reg        busy;

// byte select out of the latched word, exactly like sdram.sv
assign dout = save_addr[0] ? data[15:8] : data[7:0];

always @(posedge clk) begin
	old_rd <= rd;
	old_we <= we;

	// finish an in-flight access
	if (busy) begin
		if (lat != 0) lat <= lat - 1'd1;
		else begin
			if (!save_we)
				data <= {mem[{save_addr[24:1], 1'b1}], mem[{save_addr[24:1], 1'b0}]};
			ready <= 1'b1;
			busy  <= 1'b0;
		end
	end

	// new write request (edge)
	if (we & ~old_we) begin
		mem[addr] <= din;
		save_addr <= addr;
		save_we   <= 1'b1;
		ready     <= 1'b0;
		busy      <= 1'b1;
		lat       <= LAT[3:0];
	end
	// new read request (edge); every byte is a complete transaction, matching
	// rtl/sdram.sv and giving every request an unambiguous ready transition.
	else if (rd & ~old_rd) begin
		save_addr <= addr;
		save_we   <= 1'b0;
		ready     <= 1'b0;
		busy      <= 1'b1;
		lat       <= LAT[3:0];
	end

	if (init) begin
		ready   <= 1'b1;
		busy    <= 1'b0;
		old_rd  <= 1'b0;
		old_we  <= 1'b0;
		save_we <= 1'b1;
	end
end

endmodule
