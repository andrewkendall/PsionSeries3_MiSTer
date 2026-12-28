//============================================================================
//  Psion Series 3 family for MiSTer — battery-RAM save handover
//
//  Saving reads the fitted RAM through the same SDRAM word port as the CPU.
//  The two may only be swapped between CPU bus cycles: a request already in
//  flight must keep its own address, and a word the CPU has been handed but
//  not yet consumed must survive the thousands of reads a save performs.
//
//    1. save_rd stops the CPU clock enables (stall) straight away.
//    2. The port is taken only after it has been quiet for four clocks, which
//       covers a request issued on the last enable that was already on its way.
//    3. The CPU's last read word is kept and returned to it until its next read.
//    4. The CPU is released once the last save read has left the SDRAM port.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_save_port
(
	input             clk,
	input             reset,        // SDRAM lost: let go of everything

	// save engine: byte reads, address held while sav_wait is high
	input             save_rd,
	input      [20:0] save_addr,
	output      [7:0] save_dout,
	output            sav_wait,

	// CPU side
	input             cpu_req,      // a CPU memory request strobe (read or write)
	input             cpu_read,     // ... that is a read
	input             mem_busy,     // any CPU-visible memory cycle outstanding
	output            stall,        // hold the CPU clock enables
	output     [15:0] cpu_ram_q,    // RAM read data as the CPU should see it

	// SDRAM word port
	output            take,         // the save owns the address
	output reg        ram_rd,
	input      [15:0] ram_q,
	input             ram_busy
);

localparam [1:0] S_IDLE = 2'd0, S_ISSUED = 2'd1, S_BUSY = 2'd2;

reg        owned = 0;
reg  [1:0] quiet = 0;
reg  [1:0] state = S_IDLE;
reg        held = 0;
reg [15:0] held_q;
reg        word_valid = 0;
reg [19:0] word_addr;
reg [15:0] word;

wire have = owned && word_valid && (word_addr == save_addr[20:1]);

assign take      = owned;
assign stall     = save_rd | owned;
assign sav_wait  = save_rd & ~have;
assign save_dout = save_addr[0] ? word[15:8] : word[7:0];
assign cpu_ram_q = held ? held_q : ram_q;

always @(posedge clk) begin
	ram_rd <= 0;

	if (cpu_req & cpu_read) held <= 0;

	if (!owned) begin
		word_valid <= 0;
		quiet      <= 0;
		if (save_rd && !cpu_req && !mem_busy) begin
			quiet <= quiet + 1'd1;
			if (quiet == 2'd3) begin
				owned <= 1;
				if (!held) held_q <= ram_q;
				held  <= 1;
			end
		end
	end
	else case (state)
		S_IDLE:
			if (!save_rd) owned <= 0;
			else if (!have) begin ram_rd <= 1; state <= S_ISSUED; end
		S_ISSUED:
			if (ram_busy) state <= S_BUSY;
		S_BUSY:
			if (!ram_busy) begin
				word       <= ram_q;
				word_addr  <= save_addr[20:1];
				word_valid <= 1;
				state      <= S_IDLE;
			end
		default: state <= S_IDLE;
	endcase

	if (reset) begin
		owned      <= 0;
		held       <= 0;
		quiet      <= 0;
		word_valid <= 0;
		state      <= S_IDLE;
	end
end

endmodule
