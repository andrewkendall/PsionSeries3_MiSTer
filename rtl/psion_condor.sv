//============================================================================
//  Psion Series 3c Condor communications ASIC
//
//  Condor occupies the low byte of I/O words 0x0100-0x011e on the Series 3c.
//  The register behaviour below follows MAME's psion_condor_device, including
//  its deliberately incomplete serial engine: UART THR writes do not start a
//  transmission and the interrupt output consequently remains inactive.  The
//  separate eight-byte FIFOs, divisor latch, modem lines and status/control
//  registers are modelled so the 3c ROM sees the correct hardware probes.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_condor
(
	input             clk,
	input             reset,
	input             active,         // Series 3c profile selected
	input      [15:0] io_addr,
	input       [7:0] io_din,
	input             io_rden,
	input             io_wren,
	output reg  [7:0] io_dout,
	output            selected,

	// Honda/RS-232 modem signals.  The top-level currently represents an
	// empty Honda slot, hence its tied-high modem inputs.
	input             cts,
	input             dsr,
	input             ri,
	input             dcd,
	output            dtr,
	output            rts,
	output            txd,
	output            irq
);

// MAME maps read8sm/write8sm with umask16(0x00ff): one register on the low
// byte of each 16-bit I/O word.  Odd/high-byte accesses are not Condor cycles.
assign selected = active && (io_addr[15:5] == 11'h008) && !io_addr[0];
wire [3:0] reg_sel = io_addr[4:1];

reg [15:0] uart_divisor;
reg  [7:0] uart_line_control;
reg  [7:0] uart_modem_control;
reg  [7:0] int_mask;
reg  [7:0] control1;
reg  [7:0] parallel_ddr;

/* verilator lint_off UNDRIVEN */  // nothing is connected to the receiver
reg [7:0] rx_fifo [0:7];
/* verilator lint_on UNDRIVEN */
reg [7:0] tx_fifo [0:7];
reg [2:0] rx_rd, rx_wr, tx_rd, tx_wr;
reg [3:0] rx_count, tx_count;

wire rx_empty = (rx_count == 0);
wire tx_empty = (tx_count == 0);
wire rx_full  = (rx_count == 8);
wire tx_full  = (tx_count == 8);

assign dtr = uart_modem_control[0];
assign rts = uart_modem_control[1];
assign txd = 1'b1;                 // transmit_byte() is stubbed in the model
assign irq = 1'b0;                 // no Condor interrupt source is implemented

// The V30 RegBus holds its enables for several clocks.  Fire side effects
// once per byte access, and again if the address changes without a gap.
reg rden_1, wren_1;
reg [15:0] addr_1;
wire rd_stb = selected && io_rden && (!rden_1 || (io_addr != addr_1));
wire wr_stb = selected && io_wren && (!wren_1 || (io_addr != addr_1));

always @(posedge clk) begin
	rden_1 <= selected && io_rden;
	wren_1 <= selected && io_wren;
	if ((selected && io_rden) || (selected && io_wren)) addr_1 <= io_addr;

	if (wr_stb) begin
		case (reg_sel)
			4'h0: begin                                           // THR / DLL
				if (uart_line_control[7]) uart_divisor[7:0] <= io_din;
				// THR is intentionally a stub, matching MAME.
			end
			4'h1: begin                                           // IER / DLM
				if (uart_line_control[7]) uart_divisor[15:8] <= io_din;
				// IER is not retained by MAME's current implementation.
			end
			4'h3: uart_line_control  <= io_din;
			4'h4: uart_modem_control <= io_din;
			4'h7: ;                                                // scratch stub
			4'h8: if (!tx_full) begin                              // FIFO data
				tx_fifo[tx_wr] <= io_din;
				tx_wr          <= tx_wr + 1'd1;
				tx_count       <= tx_count + 1'd1;
			end
			4'h9: begin                                            // control 1
				control1 <= io_din;
				if (io_din[0]) begin tx_rd <= 0; tx_wr <= 0; tx_count <= 0; end
				if (io_din[1]) begin rx_rd <= 0; rx_wr <= 0; rx_count <= 0; end
			end
			4'hA: ;                                                // parallel data stub
			4'hB: parallel_ddr <= io_din;
			4'hD: int_mask <= io_din;
			4'hF: ;                                                // control 2 clears (stub)
			default: ;
		endcase
	end

	if (rd_stb && (reg_sel == 4'h8) && !rx_empty) begin
		rx_rd    <= rx_rd + 1'd1;
		rx_count <= rx_count - 1'd1;
	end

	if (reset) begin
		uart_divisor      <= 0;
		uart_line_control <= 0;
		uart_modem_control<= 0;
		int_mask          <= 0;
		control1          <= 0;
		parallel_ddr      <= 0;
		rx_rd             <= 0;
		rx_wr             <= 0;
		rx_count          <= 0;
		tx_rd             <= 0;
		tx_wr             <= 0;
		tx_count          <= 0;
		rden_1            <= 0;
		wren_1            <= 0;
		addr_1            <= 0;
	end
end

always @(*) begin
	io_dout = 8'h00;
	if (selected) begin
		case (reg_sel)
			4'h0: io_dout = 8'h00;                               // receive buffer
			4'h1: io_dout = 8'h00;                               // IER
			4'h2: io_dout = 8'h00;                               // IIR
			4'h5: io_dout = 8'h40;                               // TEMT
			4'h6: io_dout = {dcd, ri, dsr, cts, 4'h0};           // modem status
			4'h8: io_dout = rx_empty ? 8'h00 : rx_fifo[rx_rd];
			4'hA: io_dout = 8'h00;                               // parallel data
			4'hC: io_dout = 8'h00;                               // interrupt status
			4'hE: io_dout = {3'b000, 2'b00, 1'b0, tx_empty, rx_empty};
			default: io_dout = 8'h00;
		endcase
	end
end

endmodule
