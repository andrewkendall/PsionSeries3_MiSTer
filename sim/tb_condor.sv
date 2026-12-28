`timescale 1ns/1ps
// Register-level checks for the Series 3c Condor ASIC.  Expected values follow
// MAME's psion_condor_device, including its currently stubbed UART/interrupts.
module tb_condor;
	reg clk = 0;
	always #5 clk = ~clk;

	reg reset = 1, active = 1;
	reg [15:0] io_addr = 0;
	reg [7:0] io_din = 0;
	reg io_rden = 0, io_wren = 0;
	wire [7:0] io_dout;
	wire selected, dtr, rts, txd, irq;
	integer tests = 0, fails = 0;

	psion_condor dut (
		.clk(clk), .reset(reset), .active(active),
		.io_addr(io_addr), .io_din(io_din), .io_rden(io_rden), .io_wren(io_wren),
		.io_dout(io_dout), .selected(selected),
		.cts(1'b1), .dsr(1'b0), .ri(1'b1), .dcd(1'b0),
		.dtr(dtr), .rts(rts), .txd(txd), .irq(irq)
	);

	task automatic check8(input [15:0] a, input [7:0] want);
		begin
			io_addr = a; #1; tests = tests + 1;
			if (io_dout !== want) begin
				$display("FAIL read %04x got=%02x want=%02x", a, io_dout, want);
				fails = fails + 1;
			end
		end
	endtask

	task automatic write8(input [15:0] a, input [7:0] d);
		begin
			@(negedge clk); io_addr = a; io_din = d; io_wren = 1;
			@(negedge clk); io_wren = 0;
		end
	endtask

	initial begin
		repeat (3) @(negedge clk); reset = 0;

		// Low-byte word mapping: 0x0100 + register*2.
		io_addr = 16'h0100; #1; tests = tests + 1;
		if (!selected) begin $display("FAIL base select"); fails = fails + 1; end
		io_addr = 16'h0101; #1; tests = tests + 1;
		if (selected) begin $display("FAIL odd lane selected"); fails = fails + 1; end
		active = 0; io_addr = 16'h0100; #1; tests = tests + 1;
		if (selected) begin $display("FAIL inactive profile selected"); fails = fails + 1; end
		active = 1;

		check8(16'h010a, 8'h40); // line status: TEMT
		check8(16'h010c, 8'h50); // DCD RI DSR CTS = 0 1 0 1
		check8(16'h011c, 8'h03); // RXFE + TXFE
		check8(16'h0118, 8'h00); // interrupt status stub

		write8(16'h0106, 8'h80); // line control: DLAB
		write8(16'h0100, 8'h34);
		write8(16'h0102, 8'h12);
		tests = tests + 1;
		if (dut.uart_divisor !== 16'h1234) begin
			$display("FAIL divisor got=%04x", dut.uart_divisor); fails = fails + 1;
		end

		write8(16'h0108, 8'h03); // DTR + RTS
		tests = tests + 1;
		if (!dtr || !rts || !txd || irq) begin
			$display("FAIL serial pins dtr=%b rts=%b txd=%b irq=%b", dtr,rts,txd,irq);
			fails = fails + 1;
		end

		write8(16'h0110, 8'hA5); // one FIFO enqueue despite held wren
		tests = tests + 1;
		if (dut.tx_count !== 1) begin
			$display("FAIL tx count got=%0d", dut.tx_count); fails = fails + 1;
		end
		check8(16'h011c, 8'h01); // RX empty, TX non-empty
		write8(16'h0112, 8'h01); // TFCLR
		check8(16'h011c, 8'h03);

		$display("condor: %0d vectors, %0d failures", tests, fails);
		if (fails) $fatal(1, "Condor register test failed");
		$finish;
	end
endmodule
