`timescale 1ns/1ps
// The Enter and Ctrl keys a PC has twice: either one holds the Psion key down.
module tb_keyboard;
reg clk = 0; always #5 clk = ~clk;
reg reset = 1; reg [10:0] k = 0; reg [7:0] col = 0; reg [3:0] scan = 0; reg jot = 0;
wire [10:0] rows; wire [7:0] rows3; wire on, on3; integer tests = 0, fails = 0;
psion_keyboard  a(.clk(clk), .reset(reset), .ps2_key(k), .has_jotter(jot), .col_sel(col), .row_or(rows), .on_key(on));
psion3_keyboard b(.clk(clk), .reset(reset), .ps2_key(k), .col_scan(scan), .rows(rows3), .on_key(on3));
task key(input [8:0] c, input down); begin @(negedge clk); k = {~k[10], down, c}; repeat (2) @(negedge clk); end endtask
task is(input [31:0] got, input [31:0] want, input [8*30-1:0] what);
	begin #1 tests = tests + 1; if (got !== want) begin fails = fails + 1; $display("FAIL %0s: %h want %h", what, got, want); end end
endtask
task pair(input [8:0] one, input [8:0] two, input [7:0] c, input [10:0] r, input [3:0] s, input [7:0] r3);
	begin
		col = c; scan = s;
		key(one, 1); is({rows, rows3}, {r, r3}, "first");
		key(two, 1); is({rows, rows3}, {r, r3}, "both");
		key(one, 0); is({rows, rows3}, {r, r3}, "second still held");
		col = 8'hFF; scan = 15; is({rows, rows3}, {r, r3}, "all columns");
		col = c; scan = s; key(two, 0); is({rows, rows3}, 0, "both released");
	end
endtask
initial begin
	repeat (3) @(negedge clk); reset = 0;
	pair(9'h05A, 9'h15A, 8'h01, 11'h001, 4'd7, 8'h40);   // Enter
	pair(9'h014, 9'h114, 8'h04, 11'h080, 4'd7, 8'h04);   // Ctrl
	key(9'h076, 1); is({on, on3}, 2'b11, "Esc/On"); key(9'h076, 0); is({on, on3}, 0, "Esc/On up");
	key(9'h001, 1); is(on, 0, "no Jotter on a 3a"); key(9'h001, 0);
	jot = 1; key(9'h001, 1); is(on, 1, "Jotter on a 3c"); key(9'h001, 0); is(on, 0, "Jotter up");
	$display("keyboard: %0d checks, %0d failures", tests, fails);
	if (fails) $fatal(1, "keyboard failed"); $finish(0);
end
endmodule
