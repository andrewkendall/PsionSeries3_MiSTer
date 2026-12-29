`timescale 1ns/1ps
//============================================================================
//  ASIC9 and ASIC1 register access: a 16-bit port access is one event.
//
//  The CPU core moves words as two bytes. These checks make sure a counter
//  never changes between them, that nothing with a side effect happens twice,
//  and that memory protection and ROM decoding use the whole bus word.
//============================================================================
module tb_asic_io;
reg clk = 0; always #5 clk = ~clk;
reg reset = 1, ce_frc = 0, ce_32k = 0, ce_snd = 0;
reg [15:0] adr = 0; reg [7:0] din = 0; reg rden = 0, wren = 0, second = 0;
reg [19:0] la = 0; reg wr_stb = 0; reg door = 0, host_valid = 0;
wire [7:0] q9, q1; wire nmi9, nmi1, rom_hit, isrom, ok9, ok1; wire tx, rx, sv; wire [7:0] pcm;
integer tests = 0, fails = 0, rxs = 0, txs = 0, i;

psion_asic9 a9 (
	.clk(clk), .reset(reset), .ce_32k(ce_32k), .ce_frc(ce_frc), .ce_snd(ce_snd),
	.fitted_ram(2'd1), .mx_ram_geometry(1'b0), .busy_clks(9'd5), .paused(1'b0),
	.host_seconds(32'h1234_5678), .host_valid(host_valid),
	.io_addr(adr), .io_din(din), .io_rden(rden), .io_wren(wren), .io_second(second), .io_dout(q9),
	.cpu_la(la), .cpu_pa(), .cpu_isrom(isrom), .cpu_rom_hit(rom_hit), .cpu_ram_hit(), .cpu_ram_off(),
	.cpu_wr_allowed(ok9), .cpu_wr_stb(wr_stb), .irq(), .irq_vector(), .nmi(nmi9), .poll_ready(),
	.kbd_col_sel(), .kbd_row_in(11'd0), .kbd_on_key(1'b0), .mains_present(1'b1), .low_battery(1'b0),
	.lcd_enable(), .lcd_size(), .grey_zero_mode(), .snd_pcm(pcm), .snd_pcm_valid(sv), .buzzer(), .portcd(),
	.sibo_frame(), .sibo_ftype(), .sibo_tx_stb(tx), .sibo_rx_stb(rx), .sibo_rx_data(8'h77), .sibo_rx_busy(1'b0), .sibo_wait(),
	.sibo_ch_sel(), .sibo_slave_int(1'b0), .eint1(1'b0), .eint2(1'b0),
	.door_nmi_in(door), .door_switch(1'b0), .post_code());
psion_asic1 a1 (
	.clk(clk), .reset(reset), .ce_32k(ce_32k), .ce_frc(ce_frc), .paused(1'b0),
	.io_addr(adr), .io_din(din), .io_rden(rden), .io_wren(wren), .io_second(second), .io_dout(q1),
	.cpu_addr(la), .cpu_wr_stb(wr_stb), .cpu_wr_allowed(ok1), .asic2_irq(1'b0), .asic2_nmi(1'b0),
	.frc_ovl(), .irq(), .irq_vector(), .nmi(nmi1), .lcd_enable(), .lcd_size(), .lcd_control());
always @(posedge clk) begin rxs <= rxs + rx; txs <= txs + tx; end

// One byte transfer the way the CPU does it: strobe one clock, sample on the next.
reg [15:0] r9, r1;
task rbyte(input [15:0] a, input s, output [7:0] v9, output [7:0] v1);
	begin
		@(negedge clk); adr = a; second = s; rden = 1;
		@(negedge clk); v9 = 0; v1 = 0; rden = 0;
	end
endtask
reg [7:0] c9, c1; always @(posedge clk) if (rden) begin c9 <= q9; c1 <= q1; end
task rb(input [15:0] a); begin rbyte(a, 0, r9[15:8], r1[15:8]); r9 = {8'h0, c9}; r1 = {8'h0, c1}; end endtask
task rw(input [15:0] a);
	begin
		rbyte(a, 0, r9[7:0], r1[7:0]); r9[7:0] = c9; r1[7:0] = c1;
		repeat (3) begin @(negedge clk); end
		rbyte(a + 16'd1, 1, r9[15:8], r1[15:8]); r9[15:8] = c9; r1[15:8] = c1;
		@(negedge clk);
	end
endtask
task wb(input [15:0] a, input [7:0] d, input s);
	begin @(negedge clk); adr = a; din = d; second = s; wren = 1; @(negedge clk); wren = 0; end
endtask
task ww(input [15:0] a, input [15:0] d); begin wb(a, d[7:0], 0); wb(a + 16'd1, d[15:8], 1); @(negedge clk); end endtask
task is(input [31:0] got, input [31:0] want, input [8*36-1:0] what);
	begin
		tests = tests + 1;
		if (got !== want) begin fails = fails + 1; $display("FAIL %0s: %h, want %h", what, got, want); end
	end
endtask
task store(input [19:0] a);
	begin @(negedge clk); la = a; wr_stb = 1; @(negedge clk); wr_stb = 0; @(negedge clk); end
endtask

initial begin
	repeat (4) @(negedge clk); reset = 0;
	// Reset flag: cleared by reading either half, or the word, once
	rb(16'h0004); rw(16'h0004); is(r9[13], 0, "reset flag after a low-byte read");

	// Free-running counters: 0100 -> 00FF between the two bytes must not tear
	ww(16'h0002, 16'hA000); wb(16'h0002, 8'h00, 0);
	for (i = 0; i < 6; i = i + 1) begin
		ww(16'h0012, 16'h0101); ww(16'h001E, 16'h0101);
		ce_frc = 1; repeat (i) @(negedge clk);
		rw(16'h0012);
		is((r9[15:8] == 8'h01) == (r9[7:0] <= 8'h01), 1, "FRC1 word not torn");
		is((r1[15:8] == 8'h01) == (r1[7:0] <= 8'h01), 1, "ASIC1 FRC word not torn");
		ce_frc = 0; @(negedge clk);
	end
	ww(16'h0080, 16'hFFFF); ww(16'h0082, 16'h0001);
	rw(16'h0080); is(r9, 16'hFFFF, "RTC low word"); rw(16'h0082); is(r9, 16'h0001, "RTC high word");

	// Sound FIFO: one push per access, 16 deep, high byte ignored
	ww(16'h002C, 16'h0080);
	for (i = 0; i < 15; i = i + 1) ww(16'h001A, 16'hEE00 + i);
	rb(16'h0005); is(r9[3], 0, "FIFO not full at 15");
	ww(16'h001A, 16'hEE0F); rb(16'h0005); is(r9[3], 1, "FIFO full at 16");
	for (i = 0; i < 16; i = i + 1) begin rw(16'h001A); is(r9, i, "FIFO word pop"); end
	rb(16'h0005); is(r9[3], 0, "FIFO empty again");

	// SIBO: a word read of SerialData fetches one frame; high halves read zero
	wb(16'h008C, 8'hD0, 0); repeat (8) @(negedge clk); rxs = 0; txs = 0;
	rw(16'h008A); repeat (8) @(negedge clk);
	is(r9, 16'h0077, "SerialData word"); is(rxs, 1, "one frame per word read");
	wb(16'h008E, 8'h03, 0); rw(16'h008E); is(r9, 16'h0003, "ChannelSelect word");
	wb(16'h008C, 8'h90, 0); repeat (8) @(negedge clk); txs = 0;
	ww(16'h008A, 16'h1234); repeat (8) @(negedge clk); is(txs, 1, "one frame per word write");

	// Protection works on the bus word and comes before the ROM/RAM choice
	ww(16'h0018, 16'h0100); ww(16'h0016, 16'h01FF); wb(16'h0014, 8'h00, 0);
	la = 20'h00FFF; #1 is({ok9, ok1}, 2'b00, "below the lower bound");
	la = 20'h01000; #1 is({ok9, ok1}, 2'b11, "first word of the process");
	la = 20'h01001; #1 is({ok9, ok1}, 2'b11, "second byte of the process");
	la = 20'h01FFF; #1 is({ok9, ok1}, 2'b11, "last writable byte");
	la = 20'h02000; #1 is({ok9, ok1}, 2'b00, "above the upper bound");
	is(nmi9, 0, "no trap yet"); store(20'hF0000); is(nmi9, 1, "store to ROM traps");
	wb(16'h0009, 8'h00, 0); @(negedge clk); is(nmi9, 0, "trap cleared");
	wb(16'h0015, 8'h00, 0); store(20'h00000); is(nmi9, 0, "protection off");

	// ROM pages below 0x800000 are not ROM
	wb(16'h002A, 8'h85, 0); la = 20'h81234; #1 is({isrom, rom_hit}, 2'b11, "ROM page 85");
	wb(16'h002A, 8'h05, 0); #1 is({isrom, rom_hit}, 2'b10, "page 05 is not ROM");
	la = 20'hFFFF0; #1 is(rom_hit, 1, "reset vector");

	// The door reaches the CPU only when the firmware has enabled it
	ww(16'h0002, 16'h0000); door = 1; repeat (3) @(negedge clk); is(nmi9, 0, "door before enable");
	ww(16'h0002, 16'h0100); @(negedge clk); is(nmi9, 1, "door after enable"); door = 0;

	// Zero means "clock not set": the counter takes the host time instead
	host_valid = 1; ww(16'h0080, 0); ww(16'h0082, 0);
	rw(16'h0080); is(r9, 16'h5678, "host time low"); rw(16'h0082); is(r9, 16'h1234, "host time high");

	// ... also when a second ticks between the two words
	force a9.sec_div = 15'd32767;
	ww(16'h0080, 0); @(negedge clk) ce_32k = 1; @(negedge clk) ce_32k = 0; ww(16'h0082, 0);
	rw(16'h0080); is(r9, 16'h5678, "host time after a tick between the words");
	// ... and a tick between two bytes never reaches the other half
	ww(16'h0082, 16'h0001); ww(16'h0080, 16'hFFFF);
	wb(16'h0080, 8'hFF, 0); @(negedge clk) ce_32k = 1; @(negedge clk) ce_32k = 0; wb(16'h0081, 8'h12, 1);
	rw(16'h0080); is(r9, 16'h12FF, "RTC low word written whole");
	rw(16'h0082); is(r9, 16'h0002, "the tick itself is kept");
	ww(16'h0082, 16'h0001); ww(16'h0080, 16'h0000);
	wb(16'h0082, 8'h34, 0); @(negedge clk) ce_32k = 1; @(negedge clk) ce_32k = 0; wb(16'h0083, 8'h12, 1);
	rw(16'h0082); is(r9, 16'h1234, "RTC high word written whole");
	rw(16'h0080); is(r9, 16'h0001, "RTC low word ticked once");
	release a9.sec_div;

	// ASIC1: an event between the two bytes of an EOI word is a new event
	wb(16'h000E, 8'h00, 0); force a1.frc_count = 16'h0001; @(negedge clk) ce_frc = 1; @(negedge clk) ce_frc = 0;
	wb(16'h000F, 8'h00, 1); @(negedge clk); is(a1.int_status[5], 1, "FRC interrupt not lost to the high half");
	release a1.frc_count; wb(16'h000E, 8'h00, 0); @(negedge clk); is(a1.int_status[5], 0, "FRC EOI");

	$display("asic_io: %0d checks, %0d failures", tests, fails);
	if (fails) $fatal(1, "ASIC register access failed");
	$finish(0);
end
endmodule
