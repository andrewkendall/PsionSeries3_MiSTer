//============================================================================
//  Psion Series 3a for MiSTer — sound: A-law CODEC playback + 1-bit buzzer
//
//  ASIC9 pops one A-law byte from its 16-byte FIFO per 8 kHz tick (play
//  direction); this module expands it to linear PCM (G.711 A-law, the math
//  in MAME codec.cpp), applies the Port CD volume/amp controls
//  (psion3a.cpp:436-457: b3 AMPEN, b7:6 VOL -> {1, 3/4, 1/2, 1/4}), holds
//  the sample between ticks, and mixes in the buzzer. Output is signed.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_codec
(
	input             clk,
	input             reset,

	input       [7:0] pcm_in,        // A-law byte from the ASIC9 FIFO
	input             pcm_valid,     // pulse per popped byte (8 kHz)
	input             buzzer,        // ASIC9 buzzer level
	input      [15:0] portcd,        // b3 AMPEN, b7:6 VOL, b14 CODEN
	input             has_coden,     // 3a/3c: CODEN low powers the codec down

	output reg signed [15:0] audio   // mono, signed
);

// ---------------------------------------------------------- A-law expand
// codec.cpp: data ^= 0x55; pcm = (data & 0x0F) << 4; seg = (data & 0x70) >> 4;
// seg 0: pcm += 0x008; seg 1: pcm += 0x108; else: pcm = (pcm + 0x108) << (seg-1);
// sign: bit7 set = positive.
function signed [15:0] alaw_expand(input [7:0] a);
	reg [7:0]  d;
	reg [15:0] pcm;
	reg [2:0]  seg;
	begin
		d   = a ^ 8'h55;
		pcm = {8'd0, d[3:0], 4'd0};
		seg = d[6:4];
		case (seg)
			3'd0:    pcm = pcm + 16'h008;
			3'd1:    pcm = pcm + 16'h108;
			default: pcm = (pcm + 16'h108) << (seg - 1);
		endcase
		alaw_expand = d[7] ? $signed(pcm) : -$signed(pcm);
	end
endfunction

reg signed [15:0] sample;
always @(posedge clk) begin
	if (pcm_valid) sample <= alaw_expand(pcm_in);
	if (reset)     sample <= 0;
end

// ------------------------------------------------------- volume + mixing
// VOL gain {1, 3/4, 1/2, 1/4}; AMPEN clear = mute. The codec's 13-bit range
// is scaled x4 toward 16-bit; the buzzer adds a modest square wave on top.
wire ampen = portcd[3];
wire [1:0] vol = portcd[7:6];

reg signed [17:0] scaled;
always @(*) begin
	case (vol)
		2'd0: scaled = {sample, 2'b00};                              // x4
		2'd1: scaled = {sample, 2'b00} - {{2{sample[15]}}, sample};  // x3
		2'd2: scaled = {sample[15], sample, 1'b0};                   // x2
		2'd3: scaled = {{2{sample[15]}}, sample};                    // x1
	endcase
end

wire signed [15:0] codec_out = (ampen && (portcd[14] || !has_coden)) ? scaled[17:2] : 16'sd0;
wire signed [15:0] buz_out   = buzzer ? 16'sd6144 : 16'sd0;

// Saturating mix: codec_out (full-scale) + buzzer can exceed 16 bits; clamp
// instead of wrapping (a wrap is an audible click), matching MAME's mixer.
wire signed [16:0] mix = {codec_out[15], codec_out} + {buz_out[15], buz_out};
always @(posedge clk)
	audio <= (mix >  17'sd32767) ?  16'sd32767 :
	         (mix < -17'sd32768) ? -16'sd32768 : mix[15:0];

endmodule
