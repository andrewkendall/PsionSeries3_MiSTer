//============================================================================
//  rtl/sdram.sv against a chip model with real nanosecond timing.
//
//  The chip drives DQ only while a real part guarantees it (tAC after one clock
//  edge until tOH after the next) and X at all other times, so sampling on the
//  wrong edge returns X. Every JEDEC interval the controller depends on is
//  measured. PAD is the round trip clock-pad + board + data-pad delay, swept
//  over the Cyclone V fast and slow corners by sim/build.sh sdram.
//============================================================================
`timescale 1ns/1ps

module tb_sdram_timing;

parameter integer CLK_KHZ = 73728;
parameter integer CL      = 2;
parameter real    PAD_OUT = 3.0;
parameter real    PAD_IN  = 1.0;

real period;
reg clk = 0, clk_chip = 0;
always @(clk) clk_chip <= #(CLK_KHZ > 100000 ? 0.283 : 0.0) clk;       // pll_mx output 2
initial begin period = 1.0e6 / CLK_KHZ; forever #(period / 2.0) clk = ~clk; end

reg         init = 1, we = 0, rd = 0;
reg  [24:0] addr = 0;
reg   [7:0] din = 0;
wire  [7:0] dout;
wire        ready;
tri  [15:0] pad_dq;              // at the FPGA
wire [12:0] pa; wire [1:0] pba;
wire pql, pqh, pcs, pwe, pras, pcas, pcke, pck;

sdram #(.CLK_KHZ(CLK_KHZ), .CAS_LATENCY(CL)) dut (
	.init(init), .clk(clk), .clk_chip(clk_chip), .SDRAM_DQ(pad_dq), .SDRAM_A(pa), .SDRAM_DQML(pql), .SDRAM_DQMH(pqh),
	.SDRAM_BA(pba), .SDRAM_nCS(pcs), .SDRAM_nWE(pwe), .SDRAM_nRAS(pras), .SDRAM_nCAS(pcas),
	.SDRAM_CKE(pcke), .SDRAM_CLK(pck),
	.addr(addr), .dout(dout), .din(din), .we(we), .rd(rd), .ready(ready));

// ------------------------------------------------------------------ the chip
localparam real TRCD = 20, TRAS = 45, TRC = 67.5, TRP = 20, TRFC = 67.5,  TOH = 1.8;
localparam real TAC = (CL == 2) ? 7.5 : 5.4;   // slowest -6A at CL2
// with auto-precharge: one clock and 7.5 ns, but never less than 15 ns
real TWR; initial TWR = (1.0e6 / CLK_KHZ + 7.5 > 15) ? 1.0e6 / CLK_KHZ + 7.5 : 15;
reg [12:0] a; reg [1:0] ba, dqm; reg [2:0] cmd = 3'b111; reg ck = 0; reg [15:0] dq_w;
reg [15:0] chip_dq = 'z, dq_r = 'z;
always @(pa)               a    <= #(PAD_OUT) pa;      // transport delays
always @(pba)              ba   <= #(PAD_OUT) pba;
always @(pqh, pql)         dqm  <= #(PAD_OUT) {pqh, pql};
always @(pras, pcas, pwe)  cmd  <= #(PAD_OUT) {pras, pcas, pwe};
always @(pck)              ck   <= #(PAD_OUT) pck;
always @(pad_dq)           dq_w <= #(PAD_OUT) pad_dq;
always @(chip_dq)          dq_r <= #(PAD_IN)  chip_dq;
assign pad_dq = dq_r;

reg [15:0] mem[0:65535];         // enough: the test keeps to 16 rows x 512 x 4 banks
reg [12:0] row[0:3];
real t_act[0:3], t_pre[0:3], t_ref, t_ref_last, worst_ref;
integer errors = 0, reads = 0, n;
reg ready_seen = 0;
reg [15:0] pipe[0:3]; reg [3:0] pipe_v = 0;
initial begin
	for (n = 0; n < 4; n = n + 1) begin t_act[n] = -1000; t_pre[n] = -1000; end
	t_ref = -1000; t_ref_last = 0; worst_ref = 0;
	for (n = 0; n < 65536; n = n + 1) mem[n] = 16'h0;
end

task need(input real got, input real want, input [8*24-1:0] what);
	if (got + 0.001 < want) begin
		errors = errors + 1;
		if (errors < 12) $display("  %0s: %0.2f ns, needs %0.2f", what, got, want);
	end
endtask

wire [15:0] cell_a = {ba, row[ba][4:0], a[8:0]};
always @(posedge ck) begin
	// read data: this edge ends one beat (after tOH) and starts the next (after tAC)
	if (pipe_v[0]) begin chip_dq <= #(TOH) 16'hxxxx; chip_dq <= #(TAC) pipe[0]; end
	else chip_dq <= #(TOH) (pipe_v == 0 && cmd != 3'b101) ? 16'hzzzz : 16'hxxxx;
	pipe_v <= pipe_v >> 1;
	pipe[0] <= pipe[1]; pipe[1] <= pipe[2]; pipe[2] <= pipe[3];

	case (cmd)
	3'b011: begin                                         // ACTIVE
		for (n = 0; n < 4; n = n + 1) if (n == ba) begin
			need($realtime - t_act[n], TRC, "ACTIVE to ACTIVE");
			need($realtime - t_pre[n], TRP, "precharge to ACTIVE");
		end
		need($realtime - t_ref, TRFC, "refresh to ACTIVE");
		row[ba] <= a; t_act[ba] = $realtime;
	end
	3'b101: begin                                         // READ, auto-precharge
		need($realtime - t_act[ba], TRCD, "ACTIVE to READ");
		need($realtime + period - t_act[ba], TRAS, "ACTIVE to precharge (R)");
		if (!a[10] || dqm != 0) begin errors = errors + 1; $display("  bad READ"); end
		pipe[CL-2] <= mem[cell_a]; pipe_v[CL-2] <= 1;
		t_pre[ba] = $realtime + period;
		reads = reads + 1;
	end
	3'b100: begin                                         // WRITE, auto-precharge
		need($realtime - t_act[ba], TRCD, "ACTIVE to WRITE");
		need($realtime + TWR - t_act[ba], TRAS, "ACTIVE to precharge (W)");
		if (!dqm[0]) mem[cell_a][7:0]  <= dq_w[7:0];
		if (!dqm[1]) mem[cell_a][15:8] <= dq_w[15:8];
		t_pre[ba] = $realtime + TWR;
	end
	3'b001: begin                                         // refresh
		for (n = 0; n < 4; n = n + 1) begin
			need($realtime - t_pre[n], TRP, "precharge to refresh");
			need($realtime - t_act[n], TRC, "ACTIVE to refresh");
		end
		need($realtime - t_ref, TRFC, "refresh to refresh");
		if (!init && t_ref_last > 0 && ready_seen && $realtime - t_ref_last > worst_ref) worst_ref = $realtime - t_ref_last;
		t_ref = $realtime; if (ready_seen) t_ref_last = $realtime;
	end
	default: ;
	endcase
end

// --------------------------------------------------------------- the traffic
reg  [7:0] want[0:131071];
integer i, k, seed = 7, bad = 0;
reg [16:0] ix;
task go(input w, input [16:0] x, input [7:0] d);
	begin
		// x = {bank, row[4:0], col[8:0], byte}: the controller's row is addr[13:1]
		@(posedge clk); #0.1 addr = {x[16:15], x[9:1], 8'd0, x[14:10], x[0]};
		din = d; we = w; rd = ~w;
		@(posedge clk); #0.1 we = 0; rd = 0;
		@(posedge clk);
		while (!ready) @(posedge clk);
	end
endtask
initial begin
	for (i = 0; i < 131072; i = i + 1) want[i] = 0;
	repeat (4) @(posedge clk); #0.1 init = 0;
	@(posedge clk); wait (ready === 1); ready_seen = 1;
	for (i = 0; i < 6000; i = i + 1) begin
		seed = seed * 1103515245 + 12345;
		ix = {seed[30:28], 9'd0, seed[20:16]};
		if (i % 97 == 0) repeat (seed[15:8] * 4) @(posedge clk);  // idle stretches
		if (seed[9]) begin go(1, ix, seed[27:20]); want[ix] = seed[27:20]; end
		else begin
			go(0, ix, 0);
			if (dout !== want[ix]) begin
				bad = bad + 1;
				if (bad < 4) $display("  read %h: %h want %h", ix, dout, want[ix]);
			end
		end
	end
	if (worst_ref > 7812.5) begin errors = errors + 1; $display("  refresh gap %0.1f ns", worst_ref); end
	$display("SDRAM %0d kHz CL%0d pads %0.1f+%0.1f: %0d reads, %0d wrong, %0d timing errors, worst refresh gap %0.0f ns",
	         CLK_KHZ, CL, PAD_OUT, PAD_IN, reads, bad, errors, worst_ref);
	if (bad != 0 || errors != 0 || reads == 0) $fatal(1, "SDRAM timing");
	$finish(0);
end
endmodule
