//============================================================================
//  Psion Series 3 family for MiSTer — host wall clock
//
//  MiSTer sends its local time as seconds since 1970-01-01, the same epoch as
//  the ASIC9 seconds counter. bit 32 toggles once each new value is complete.
//  Between updates the time is carried forward here, through machine resets.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_host_clock #(parameter integer CLK_HZ = 36_864_000)
(
	input             clk,
	input      [32:0] timestamp,
	output reg [31:0] seconds,
	output reg        valid
);

localparam integer LAST_INT = CLK_HZ - 1;
localparam [26:0] LAST = LAST_INT[26:0];

reg [26:0] div = 0;
reg        toggle = 0;
initial begin seconds = 0; valid = 0; end

always @(posedge clk) begin
	toggle <= timestamp[32];
	div    <= div + 1'd1;
	if (div == LAST) begin
		div     <= 0;
		seconds <= seconds + 1'd1;
	end
	if (toggle != timestamp[32]) begin
		div     <= 0;
		seconds <= timestamp[31:0];
		valid   <= 1;
	end
end

endmodule
