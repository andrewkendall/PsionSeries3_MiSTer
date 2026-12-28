//============================================================================
//  Psion Series 3a for MiSTer — generic true dual-port BRAM, 16-bit + byte
//  enables (the V30 is a 16-bit machine; port B feeds the LCD scan-out).
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_dpram #(parameter ADDRWIDTH = 18)   // word address; 18 = 512KB
(
	input                       clock,

	input       [ADDRWIDTH-1:0] address_a,
	input                [15:0] data_a,
	input                 [1:0] be_a,
	input                       wren_a,
	output reg           [15:0] q_a,

	input       [ADDRWIDTH-1:0] address_b,
	input                [15:0] data_b,
	input                 [1:0] be_b,
	input                       wren_b,
	output reg           [15:0] q_b
);

reg [7:0] mem_l[(1<<ADDRWIDTH)-1:0] /*verilator public_flat_rw*/;
reg [7:0] mem_h[(1<<ADDRWIDTH)-1:0] /*verilator public_flat_rw*/;

always @(posedge clock) begin
	if (wren_a & be_a[0]) mem_l[address_a] <= data_a[7:0];
	if (wren_a & be_a[1]) mem_h[address_a] <= data_a[15:8];
	q_a <= {mem_h[address_a], mem_l[address_a]};
end

always @(posedge clock) begin
	if (wren_b & be_b[0]) mem_l[address_b] <= data_b[7:0];
	if (wren_b & be_b[1]) mem_h[address_b] <= data_b[15:8];
	q_b <= {mem_h[address_b], mem_l[address_b]};
end

endmodule
