//============================================================================
//  Testbench wrapper for psion_codec: drive one A-law byte / buzzer level /
//  Port CD control and read back the mixed `audio` output, so codec_test.cpp
//  can check the G.711 A-law expansion, the volume scaling and the saturating
//  mix against a C reference for every input.
//============================================================================

module tb_codec
(
	input             has_coden,
	input             clk,
	input             reset,
	input       [7:0] pcm_in,
	input             pcm_valid,
	input             buzzer,
	input      [15:0] portcd,
	output signed [15:0] audio
);

psion_codec codec
(
	.clk(clk),
	.reset(reset),
	.pcm_in(pcm_in),
	.pcm_valid(pcm_valid),
	.buzzer(buzzer),
	.portcd(portcd),
	.has_coden(has_coden),
	.audio(audio)
);

endmodule
