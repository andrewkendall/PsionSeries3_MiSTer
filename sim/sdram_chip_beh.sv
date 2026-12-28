// Pin-level behavioral MT48LC16M16A2 (4 banks x 8192 rows x 512 cols x 16),
// just enough JEDEC to exercise the REAL rtl/sdram.sv controller: command
// decode (ACTIVE/READ/WRITE/PRECHARGE/AUTO_REFRESH/LOAD_MODE), CL2/CL3 read
// latency with a one-cycle BL=1 drive window, DQM byte masking on writes,
// auto-precharge tracking. The existing sdram_beh.sv replaces the controller
// entirely; this model sits behind it, closing the gap where the controller's
// own pin timing and command sequencing were never simulated.
//
// The board clock is the DDIO-inverted fabric clock, so the chip's rising
// edges coincide with fabric FALLING edges: the model is clocked on negedge clk.
// This model has whole-clock timing only; tb_sdram_timing.sv checks nanoseconds.
module sdram_chip_beh #(parameter integer CAS_LATENCY = 3, parameter bit FAST = 0)
(
	input             clk,        // FABRIC clock (chip modelled on its falling edge)
	inout      [15:0] dq,
	input      [12:0] a,
	input       [1:0] ba,
	input             dqml,
	input             dqmh,
	input             ncs,
	input             nras,
	input             ncas,
	input             nwe,
	input             cke
);

// {bank, row, col} -> 16-bit word (32MB)
reg [15:0] mem [0:(1<<24)-1] /*verilator public_flat_rw*/;
reg [12:0] open_row [0:3];
reg  [3:0] row_open;

localparam [2:0] CMD_ACTIVE       = 3'b011,
                 CMD_READ         = 3'b101,
                 CMD_WRITE        = 3'b100,
                 CMD_PRECHARGE    = 3'b010,
                 CMD_AUTO_REFRESH = 3'b001,
                 CMD_LOAD_MODE    = 3'b000;

wire [2:0] cmd = {nras, ncas, nwe};

// BL=1: the beat is driven for one clock around chip edge CL after the READ.
// tAC is most of a half clock at 73.728 MHz and more than one at 110.592 MHz (FAST), so the beat starts half a clock later there.
reg [15:0] rd_pipe_d [0:3];
reg  [3:0] rd_pipe_v;
reg [15:0] dq_out;
reg        dq_oe;
assign dq = dq_oe ? dq_out : 16'bz;

generate
if (!FAST) begin : out_early
	always @(posedge clk) begin dq_oe <= rd_pipe_v[0]; dq_out <= rd_pipe_d[0]; end
end
else begin : out_late
	always @(negedge clk) begin dq_oe <= rd_pipe_v[0]; dq_out <= rd_pipe_d[0]; end
end
endgenerate

wire [23:0] widx = {ba, open_row[ba], a[8:0]};

always @(negedge clk) begin
	// pipeline shift: slot 0 feeds the posedge output stage above
	rd_pipe_v    <= {1'b0, rd_pipe_v[3:1]};
	rd_pipe_d[0] <= rd_pipe_d[1];
	rd_pipe_d[1] <= rd_pipe_d[2];
	rd_pipe_d[2] <= rd_pipe_d[3];

	if (!ncs && cke) begin
		case (cmd)
			CMD_ACTIVE: begin
				open_row[ba]  <= a;
				row_open[ba]  <= 1;
			end
			CMD_READ: begin
				if (!row_open[ba]) $display("sdram_chip_beh: READ on closed bank %0d", ba);
				rd_pipe_d[CAS_LATENCY-1] <= mem[widx];
				rd_pipe_v[CAS_LATENCY-1] <= 1;
`ifdef SDRAM_CHIP_TRACE
				if (a[8:0] >= 9'd64) $display("chip RD widx=%h data=%h", widx, mem[widx]);
`endif
				if (a[10]) row_open[ba] <= 0;      // auto-precharge
			end
			CMD_WRITE: begin
				if (!row_open[ba]) $display("sdram_chip_beh: WRITE on closed bank %0d", ba);
				if (!dqml) mem[widx][7:0]  <= dq[7:0];
				if (!dqmh) mem[widx][15:8] <= dq[15:8];
				if (a[10]) row_open[ba] <= 0;      // auto-precharge
`ifdef SDRAM_CHIP_TRACE
				if (1)
					$display("chip WR widx=%h row=%h col=%h dq=%h dqml=%b dqmh=%b",
					         widx, open_row[ba], a[8:0], dq, dqml, dqmh);
`endif
			end
			CMD_PRECHARGE: begin
				if (a[10]) row_open <= '0;         // all banks
				else       row_open[ba] <= 0;
			end
			CMD_AUTO_REFRESH: ;                    // retention not modelled
			CMD_LOAD_MODE: begin
				if (a[6:4] != CAS_LATENCY[2:0] || a[2:0] != 3'd0)
					$display("sdram_chip_beh: unexpected mode (CL=%0d BL=2^%0d)", a[6:4], a[2:0]);
			end
			default: ;                             // NOP
		endcase
	end
end

endmodule
