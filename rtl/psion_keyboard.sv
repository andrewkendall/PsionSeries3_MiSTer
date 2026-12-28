//============================================================================
//  Psion Series 3a for MiSTer — keyboard matrix
//
//  8 columns x 11 rows, active-high (pressed = 1), read through ASIC9 Port AB
//  with the column strobe decoded from A9WControlExtra[3:0] (matrix
//  transcribed from MAME psion3a.cpp:142-230 INPUT_PORTS).
//
//  PS/2 mapping: positional for typewriter keys; special keys:
//    Psion (system) key  = Left Alt          Menu       = F11
//    diamond (Caps) key  = Caps Lock         Help/Dial  = F10
//    Esc/On              = Esc
//    App keys: F1 System, F2 Data, F3 Word, F4 Agenda, F5 Time, F6 World,
//              F7 Calc, F8 Sheet, F9 Jotter (3c and 3mx only)
//  The app keys + Esc/On are the machine's wake keys: any of them held
//  drives EINT0 (on_key), per 3a.cpp:416-419.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_keyboard
(
	input             clk,
	input             reset,

	input      [10:0] ps2_key,      // {toggle, pressed, extended, code[7:0]}
	input             has_jotter,   // 3c/3mx: ninth app key, on F9

	input       [7:0] col_sel,      // ASIC9 column strobe mask
	output     [10:0] row_or,       // OR of strobed columns (Port AB bits 0-10)
	output            on_key        // any wake key held -> EINT0
);

reg [10:0] matrix[0:7];
// A PC keyboard has two Enter and two Ctrl keys for one Psion key each. They are
// held separately so that releasing one does not release the other.
reg        enter2, ctrl2;

// wake cells: COL0-2 rows 8/9/10 (the app keys) + COL7 row 8 (Esc/On)
assign on_key = |(matrix[0][10:8]) | |(matrix[1][10:8]) | |(matrix[2][10:8])
              | matrix[7][8];

assign row_or = (col_sel[0] ? matrix[0] | {10'd0, enter2} : 11'd0) | (col_sel[1] ? matrix[1] : 11'd0)
              | (col_sel[2] ? matrix[2] | {3'd0, ctrl2, 7'd0} : 11'd0) | (col_sel[3] ? matrix[3] : 11'd0)
              | (col_sel[4] ? matrix[4] : 11'd0) | (col_sel[5] ? matrix[5] : 11'd0)
              | (col_sel[6] ? matrix[6] : 11'd0) | (col_sel[7] ? matrix[7] : 11'd0);

// scancode -> {valid, col[2:0], row[3:0]}
function [7:0] keymap(input extended, input [7:0] code);
	reg [7:0] m;
	begin
		m = 8'h00;
		if (!extended) begin
			case (code)
				// --- letters (positional) ---
				8'h15: m = {1'b1, 3'd6, 4'd1};  // Q
				8'h1D: m = {1'b1, 3'd6, 4'd5};  // W
				8'h24: m = {1'b1, 3'd5, 4'd5};  // E
				8'h2D: m = {1'b1, 3'd4, 4'd1};  // R
				8'h2C: m = {1'b1, 3'd4, 4'd4};  // T
				8'h35: m = {1'b1, 3'd0, 4'd3};  // Y
				8'h3C: m = {1'b1, 3'd3, 4'd5};  // U
				8'h43: m = {1'b1, 3'd2, 4'd2};  // I
				8'h44: m = {1'b1, 3'd2, 4'd5};  // O
				8'h4D: m = {1'b1, 3'd1, 4'd5};  // P
				8'h1C: m = {1'b1, 3'd6, 4'd2};  // A
				8'h1B: m = {1'b1, 3'd6, 4'd4};  // S
				8'h23: m = {1'b1, 3'd5, 4'd4};  // D
				8'h2B: m = {1'b1, 3'd5, 4'd1};  // F
				8'h34: m = {1'b1, 3'd4, 4'd5};  // G
				8'h33: m = {1'b1, 3'd7, 4'd6};  // H
				8'h3B: m = {1'b1, 3'd3, 4'd4};  // J
				8'h42: m = {1'b1, 3'd2, 4'd1};  // K
				8'h4B: m = {1'b1, 3'd2, 4'd6};  // L
				8'h1A: m = {1'b1, 3'd6, 4'd3};  // Z
				8'h22: m = {1'b1, 3'd6, 4'd6};  // X
				8'h21: m = {1'b1, 3'd5, 4'd3};  // C
				8'h2A: m = {1'b1, 3'd5, 4'd2};  // V
				8'h32: m = {1'b1, 3'd4, 4'd6};  // B
				8'h31: m = {1'b1, 3'd0, 4'd6};  // N
				8'h3A: m = {1'b1, 3'd3, 4'd3};  // M
				// --- digits ---
				8'h16: m = {1'b1, 3'd7, 4'd1};  // 1 !
				8'h1E: m = {1'b1, 3'd7, 4'd2};  // 2 "
				8'h26: m = {1'b1, 3'd5, 4'd6};  // 3 £
				8'h25: m = {1'b1, 3'd4, 4'd2};  // 4 $
				8'h2E: m = {1'b1, 3'd4, 4'd3};  // 5 %
				8'h36: m = {1'b1, 3'd7, 4'd3};  // 6 ^
				8'h3D: m = {1'b1, 3'd3, 4'd6};  // 7 &
				8'h3E: m = {1'b1, 3'd2, 4'd3};  // 8
				8'h46: m = {1'b1, 3'd2, 4'd4};  // 9 (
				8'h45: m = {1'b1, 3'd1, 4'd4};  // 0 )
				// --- punctuation ---
				8'h41: m = {1'b1, 3'd3, 4'd1};  // , <
				8'h49: m = {1'b1, 3'd7, 4'd4};  // . >
				8'h4A: m = {1'b1, 3'd1, 4'd1};  // / ;
				8'h4E: m = {1'b1, 3'd1, 4'd2};  // - _
				8'h55: m = {1'b1, 3'd1, 4'd3};  // + =
				8'h4C: m = {1'b1, 3'd1, 4'd6};  // ; -> * :
				// --- controls ---
				8'h5A: m = {1'b1, 3'd0, 4'd0};  // Enter
				8'h29: m = {1'b1, 3'd4, 4'd0};  // Space
				8'h0D: m = {1'b1, 3'd0, 4'd2};  // Tab
				8'h66: m = {1'b1, 3'd2, 4'd0};  // Backspace -> Delete
				8'h76: m = {1'b1, 3'd7, 4'd8};  // Esc -> Esc/On (wake)
				8'h12: m = {1'b1, 3'd1, 4'd7};  // Left Shift
				8'h59: m = {1'b1, 3'd3, 4'd7};  // Right Shift
				8'h14: m = {1'b1, 3'd2, 4'd7};  // Left Ctrl -> Control
				8'h11: m = {1'b1, 3'd0, 4'd7};  // Left Alt -> Psion key
				8'h58: m = {1'b1, 3'd4, 4'd7};  // Caps Lock -> diamond
				// --- function/app keys ---
				8'h05: m = {1'b1, 3'd1, 4'd10}; // F1  System (wake)
				8'h06: m = {1'b1, 3'd0, 4'd10}; // F2  Data   (wake)
				8'h04: m = {1'b1, 3'd2, 4'd10}; // F3  Word   (wake)
				8'h0C: m = {1'b1, 3'd1, 4'd9};  // F4  Agenda (wake)
				8'h03: m = {1'b1, 3'd0, 4'd9};  // F5  Time   (wake)
				8'h0B: m = {1'b1, 3'd2, 4'd9};  // F6  World  (wake)
				8'h83: m = {1'b1, 3'd1, 4'd8};  // F7  Calc   (wake)
				8'h0A: m = {1'b1, 3'd0, 4'd8};  // F8  Sheet  (wake)
				8'h01: m = {has_jotter, 3'd2, 4'd8}; // F9 Jotter (wake)
				8'h09: m = {1'b1, 3'd3, 4'd2};  // F10 Help
				8'h78: m = {1'b1, 3'd5, 4'd7};  // F11 Menu
				default: ;
			endcase
		end
		else begin
			case (code)
				8'h74: m = {1'b1, 3'd0, 4'd1};  // Right arrow (->/End)
				8'h6B: m = {1'b1, 3'd0, 4'd4};  // Left arrow  (<-/Home)
				8'h72: m = {1'b1, 3'd0, 4'd5};  // Down arrow  (PgDn)
				8'h75: m = {1'b1, 3'd7, 4'd5};  // Up arrow    (PgUp)
				default: ;
			endcase
		end
		keymap = m;
	end
endfunction

reg old_toggle;
always @(posedge clk) begin
	reg [7:0] map;
	old_toggle <= ps2_key[10];

	if (old_toggle != ps2_key[10]) begin
		map = keymap(ps2_key[8], ps2_key[7:0]);
		if (map[7]) matrix[map[6:4]][map[3:0]] <= ps2_key[9];
		if (ps2_key[8:0] == 9'h15A) enter2 <= ps2_key[9];   // keypad Enter
		if (ps2_key[8:0] == 9'h114) ctrl2  <= ps2_key[9];   // right Ctrl
	end

	if (reset) begin
		matrix[0] <= 0; matrix[1] <= 0; matrix[2] <= 0; matrix[3] <= 0;
		matrix[4] <= 0; matrix[5] <= 0; matrix[6] <= 0; matrix[7] <= 0;
		enter2 <= 0; ctrl2 <= 0;
	end
end

endmodule
