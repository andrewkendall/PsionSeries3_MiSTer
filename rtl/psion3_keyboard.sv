//============================================================================
//  Original Psion Series 3 / 3s / Pocket Book keyboard
//
//  Ten 8-bit columns, transcribed from MAME psion3.cpp.  ASIC2 Control1 low
//  nibble selects 1..10 for COL0..COL9, 15 for all columns and 0/11..14 for
//  no column.  Esc/On is a separate wake input rather than a matrix cell.
//============================================================================

module psion3_keyboard
(
	input             clk,
	input             reset,
	input      [10:0] ps2_key,
	input       [3:0] col_scan,
	output reg  [7:0] rows,
	output            on_key
);

reg [7:0] matrix[0:9];
reg       enter2, ctrl2;       // keypad Enter and right Ctrl, held separately
wire [7:0] col6 = matrix[6] | {1'b0, enter2, 3'd0, ctrl2, 2'd0};
reg       esc_on;
assign on_key = esc_on;

always @(*) begin
	rows = 8'h00;
	if (col_scan >= 1 && col_scan <= 10)
		rows = (col_scan == 7) ? col6 : matrix[col_scan - 1'd1];
	else if (col_scan == 15)
		for (integer scan_col = 0; scan_col < 10; scan_col = scan_col + 1)
			rows = rows | ((scan_col == 6) ? col6 : matrix[scan_col]);
end

// {valid, column[3:0], row[2:0]}
function [7:0] keymap(input extended, input [7:0] code);
	reg [7:0] m;
	begin
		m = 0;
		if (!extended) begin
			case (code)
				8'h16: m={1'b1,4'd0,3'd0}; // 1
				8'h15: m={1'b1,4'd0,3'd1}; // Q
				8'h2B: m={1'b1,4'd0,3'd2}; // F
				8'h2D: m={1'b1,4'd0,3'd3}; // R
				8'h41: m={1'b1,4'd0,3'd4}; // comma
				8'h42: m={1'b1,4'd0,3'd5}; // K
				8'h4A: m={1'b1,4'd0,3'd6}; // slash

				8'h1E: m={1'b1,4'd1,3'd0}; // 2
				8'h1C: m={1'b1,4'd1,3'd1}; // A
				8'h2A: m={1'b1,4'd1,3'd2}; // V
				8'h25: m={1'b1,4'd1,3'd3}; // 4
				8'h09: m={1'b1,4'd1,3'd4}; // F10 Help
				8'h43: m={1'b1,4'd1,3'd5}; // I
				8'h4E: m={1'b1,4'd1,3'd6}; // minus
				8'h59: m={1'b1,4'd1,3'd7}; // RShift

				8'h36: m={1'b1,4'd2,3'd0}; // 6
				8'h1A: m={1'b1,4'd2,3'd1}; // Z
				8'h21: m={1'b1,4'd2,3'd2}; // C
				8'h2E: m={1'b1,4'd2,3'd3}; // 5
				8'h3A: m={1'b1,4'd2,3'd4}; // M
				8'h3E: m={1'b1,4'd2,3'd5}; // 8
				8'h55: m={1'b1,4'd2,3'd6}; // equals
				8'h35: m={1'b1,4'd2,3'd7}; // Y

				8'h49: m={1'b1,4'd3,3'd0}; // stop
				8'h78: m={1'b1,4'd3,3'd1}; // F11 Menu
				8'h23: m={1'b1,4'd3,3'd2}; // D
				8'h2C: m={1'b1,4'd3,3'd3}; // T
				8'h3B: m={1'b1,4'd3,3'd4}; // J
				8'h46: m={1'b1,4'd3,3'd5}; // 9
				8'h45: m={1'b1,4'd3,3'd6}; // 0

				8'h58: m={1'b1,4'd4,3'd1}; // Caps
				8'h24: m={1'b1,4'd4,3'd2}; // E
				8'h34: m={1'b1,4'd4,3'd3}; // G
				8'h3C: m={1'b1,4'd4,3'd4}; // U
				8'h44: m={1'b1,4'd4,3'd5}; // O
				8'h4D: m={1'b1,4'd4,3'd6}; // P

				8'h33: m={1'b1,4'd5,3'd0}; // H
				8'h22: m={1'b1,4'd5,3'd1}; // X
				8'h26: m={1'b1,4'd5,3'd2}; // 3
				8'h32: m={1'b1,4'd5,3'd3}; // B
				8'h3D: m={1'b1,4'd5,3'd4}; // 7
				8'h4B: m={1'b1,4'd5,3'd5}; // L
				8'h4C: m={1'b1,4'd5,3'd6}; // colon
				8'h31: m={1'b1,4'd5,3'd7}; // N

				8'h1D: m={1'b1,4'd6,3'd0}; // W
				8'h1B: m={1'b1,4'd6,3'd1}; // S
				8'h14: m={1'b1,4'd6,3'd2}; // Control
				8'h12: m={1'b1,4'd6,3'd3}; // LShift
				8'h11: m={1'b1,4'd6,3'd4}; // Psion/Acorn
				8'h66: m={1'b1,4'd6,3'd5}; // Delete
				8'h5A: m={1'b1,4'd6,3'd6}; // Enter
				8'h29: m={1'b1,4'd6,3'd7}; // Space

				8'h06: m={1'b1,4'd7,3'd0}; // F2 Data/Cards
				8'h03: m={1'b1,4'd7,3'd1}; // F5 Time
				8'h0A: m={1'b1,4'd7,3'd2}; // F8 Program/Sheet
				8'h0D: m={1'b1,4'd7,3'd7}; // Tab
				8'h04: m={1'b1,4'd8,3'd0}; // F3 Word/Write
				8'h0B: m={1'b1,4'd8,3'd1}; // F6 World/Calc
				8'h05: m={1'b1,4'd9,3'd0}; // F1 System/Desktop
				8'h0C: m={1'b1,4'd9,3'd1}; // F4 Agenda/Abacus
				8'h83: m={1'b1,4'd9,3'd2}; // F7 Calc/Key1
				default: ;
			endcase
		end else begin
			case (code)
				8'h74: m={1'b1,4'd0,3'd7}; // Right
				8'h6B: m={1'b1,4'd3,3'd7}; // Left
				8'h75: m={1'b1,4'd4,3'd0}; // Up
				8'h72: m={1'b1,4'd4,3'd7}; // Down
				default: ;
			endcase
		end
		keymap=m;
	end
endfunction

reg old_toggle;
always @(posedge clk) begin
	reg [7:0] map;
	old_toggle <= ps2_key[10];
	if (old_toggle != ps2_key[10]) begin
		map = keymap(ps2_key[8], ps2_key[7:0]);
		if (map[7]) matrix[map[6:3]][map[2:0]] <= ps2_key[9];
		if (ps2_key[8:0] == 9'h076) esc_on <= ps2_key[9];
		if (ps2_key[8:0] == 9'h15A) enter2 <= ps2_key[9];
		if (ps2_key[8:0] == 9'h114) ctrl2  <= ps2_key[9];
	end
	if (reset) begin
		matrix[0]<=0; matrix[1]<=0; matrix[2]<=0; matrix[3]<=0; matrix[4]<=0;
		matrix[5]<=0; matrix[6]<=0; matrix[7]<=0; matrix[8]<=0; matrix[9]<=0;
		esc_on<=0; enter2<=0; ctrl2<=0;
		old_toggle<=0;
	end
end

endmodule
