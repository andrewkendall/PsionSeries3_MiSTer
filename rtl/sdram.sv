//
// sdram.v
//
// Static RAM controller implementation using SDRAM MT48LC16M16A2
//
// Copyright (c) 2015-2019 Sorgelig
//
// Some parts of SDRAM code used from project:
// http://hamsterworks.co.nz/mediawiki/index.php/Simple_SDRAM_Controller
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. 
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of 
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the 
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License 
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
// ------------------------------------------
//
// v2.1 - Add universal 8/16 bit mode.
//
// Changes for the Psion Series 3 core (2026):
//  - every command interval is derived from the clock frequency
//  - the refresh interval includes the longest wait for a running access
//  - read data is captured inside the chip's guaranteed window, on the clock
//    edge that suits the frequency (sim/tb_sdram_timing.sv measures all of it)
//

module sdram #(
   parameter integer CLK_KHZ = 73728,
   parameter integer CAS_LATENCY = 3   // 3 suits every part; CL2 data is late on some
)
(
   input             init,        // reset to initialize RAM
   input             clk,         // CLK_KHZ
   input             clk_chip,    // clk, or a slightly later copy, for SDRAM_CLK
                                  //
                                  // SDRAM_* - signals to the MT48LC16M16 chip
   inout      [15:0] SDRAM_DQ,    // 16 bit bidirectional data bus
   output reg [12:0] SDRAM_A,     // 13 bit multiplexed address bus
   output reg        SDRAM_DQML,  // two byte masks
   output reg        SDRAM_DQMH,  // 
   output reg  [1:0] SDRAM_BA,    // two banks
   output            SDRAM_nCS,   // a single chip select
   output            SDRAM_nWE,   // write enable
   output            SDRAM_nRAS,  // row address select
   output            SDRAM_nCAS,  // columns address select
   output            SDRAM_CKE,   // clock enable
	output            SDRAM_CLK,
                                  //
   input      [24:0] addr,        // 25 bit address for 8bit mode. addr[0] = 0 for 16bit mode for correct operations.
   output      [7:0] dout,        // data output to cpu
   input       [7:0] din,         // data input from cpu
   input             we,          // cpu requests write
   input             rd,          // cpu requests read
   output reg        ready        // dout is valid. Ready to accept new read/write.
);

reg  [2:0] command = 3'b111;   // power up as NOP
assign SDRAM_CKE  = 1;
assign SDRAM_nCS  = 0;
assign SDRAM_nRAS = command[2];
assign SDRAM_nCAS = command[1];
assign SDRAM_nWE  = command[0];
assign {SDRAM_DQMH,SDRAM_DQML} = SDRAM_A[12:11];


// no burst configured
localparam BURST_LENGTH        = 3'b000;   // 000=1, 001=2, 010=4, 011=8
localparam ACCESS_TYPE         = 1'b0;     // 0=sequential, 1=interleaved
localparam [2:0] CAS_MODE      = CAS_LATENCY[2:0]; 
localparam OP_MODE             = 2'b00;    // only 00 (standard operation) allowed
localparam NO_WRITE_BURST      = 1'b1;     // 0= write burst enabled, 1=only single access write
localparam MODE                = {3'b000, NO_WRITE_BURST, OP_MODE, CAS_MODE, ACCESS_TYPE, BURST_LENGTH};

// Command intervals in clocks, from the slowest common parts (-75/-7E grades).
function automatic integer cyc(input integer tenths_ns);   // rounded up
	cyc = (tenths_ns * CLK_KHZ + 9_999_999) / 10_000_000;
endfunction
localparam integer T_RCD = cyc(200), T_RAS = cyc(450), T_RC = cyc(675),
                   T_RP  = cyc(200), T_RFC = cyc(675), T_WR = cyc(150);
// The chip precharges one clock after a READ, so tRAS also sets how soon the
// column command may follow ACTIVE.
localparam integer OPEN  = (T_RCD > T_RAS - 1) ? T_RCD : T_RAS - 1;
localparam integer AFTER_RD = (T_RC - OPEN > 1 + T_RP)    ? T_RC - OPEN : 1 + T_RP;
localparam integer AFTER_WR = (T_RC - OPEN > T_WR + T_RP) ? T_RC - OPEN : T_WR + T_RP;

localparam sdram_startup_cycles= 14'd12100;// >=100us @ up to 110MHz (longer is safe when slower)
// 8192 rows in 64 ms is one refresh per 7.8125 us; leave room for an access.
localparam integer REFRESH = (CLK_KHZ / 128) - 24;
localparam startup_refresh_max = 14'b11111111111111;

// SDRAM commands
wire [2:0] CMD_NOP             = 3'b111;
wire [2:0] CMD_ACTIVE          = 3'b011;
wire [2:0] CMD_READ            = 3'b101;
wire [2:0] CMD_WRITE           = 3'b100;
wire [2:0] CMD_PRECHARGE       = 3'b010;
wire [2:0] CMD_AUTO_REFRESH    = 3'b001;
wire [2:0] CMD_LOAD_MODE       = 3'b000;

reg [13:0] refresh_count = startup_refresh_max - sdram_startup_cycles;
reg [24:0] save_addr;

// The chip clock is the inverted fabric clock, so a READ issued at 0T is seen at
// 0.5T and its data is guaranteed from (CL-0.5)T + tAC until (CL+0.5)T + tOH,
// both seen here one pad-and-board round trip later (about 3 to 6 ns). At
// 73.728 MHz the falling edge (CL+0.5)T is inside that window over the whole
// range; at 110.592 MHz it comes too early and the rising edge (CL+1)T is right.
// Either way dq_in is ready for the rising edge (CL+2)T. At 110.592 MHz the chip's
// clock is also 0.28 ns late (pll_mx), which centres that edge in the window.
reg [15:0] dq_in;
generate
if (CLK_KHZ < 100000) begin : cap_fall
	reg [15:0] dq_cap;
	always @(negedge clk) dq_cap <= SDRAM_DQ;
	always @(negedge clk) dq_in  <= dq_cap;     // a whole clock to leave the I/O cell
end
else begin : cap_rise
	always @(posedge clk) dq_in <= SDRAM_DQ;
end
endgenerate

// A continuous tristate with an explicit enable is the canonical FPGA I/O
// form and is also modelled correctly by Verilator's resolved pin nets.
reg [15:0] dq_out;
reg        dq_drive;
assign SDRAM_DQ = dq_drive ? dq_out : 16'bZ;

reg [15:0] data;
assign dout = save_addr[0] ? data[15:8] : data[7:0];

localparam [1:0] STATE_STARTUP = 2'd0, STATE_IDLE = 2'd1, STATE_OPEN = 2'd2;
reg  [1:0] state = STATE_STARTUP;
reg  [3:0] hold = 0;                  // clocks until the next command is allowed

reg        old_we = 0, old_rd = 0;
reg        new_we = 0, new_rd = 0, save_we = 0;
reg  [7:0] new_data;
reg [CAS_LATENCY+1:0] data_ready_delay = 0;

always @(posedge clk) begin
	dq_drive <= 0;
	command  <= CMD_NOP;
	refresh_count  <= refresh_count+1'b1;
	if (hold != 0) hold <= hold - 1'd1;

	data_ready_delay <= {1'b0, data_ready_delay[CAS_LATENCY+1:1]};
	if(data_ready_delay[0]) {ready, data}  <= {1'b1, dq_in};

	case(state)
		STATE_STARTUP: begin
			SDRAM_A    <= 0;
			SDRAM_BA   <= 0;

			if (refresh_count == startup_refresh_max-40) begin
				command     <= CMD_PRECHARGE;
				SDRAM_A[10] <= 1;  // all banks
			end
			if (refresh_count == startup_refresh_max-32) command <= CMD_AUTO_REFRESH;
			if (refresh_count == startup_refresh_max-20) command <= CMD_AUTO_REFRESH;
			if (refresh_count == startup_refresh_max-8) begin
				command     <= CMD_LOAD_MODE;
				SDRAM_A     <= MODE;
			end

			if(refresh_count == 0) begin
				state   <= STATE_IDLE;
				ready   <= 1;
			end
		end

		STATE_IDLE: if (hold == 0) begin
			if(refresh_count >= REFRESH[13:0]) begin
				command       <= CMD_AUTO_REFRESH;
				refresh_count <= 0;
				hold          <= T_RFC[3:0] - 1'd1;
			end
			else if(new_rd | new_we) begin
				new_we   <= 0;
				new_rd   <= 0;
				save_addr<= addr;
				save_we  <= new_we;
				state    <= STATE_OPEN;
				hold     <= OPEN[3:0] - 1'd1;
				command  <= CMD_ACTIVE;
				SDRAM_A  <= addr[13:1];
				SDRAM_BA <= addr[24:23];
			end
		end

		STATE_OPEN: if (hold == 0) begin
			SDRAM_A     <= {save_we & ~save_addr[0], save_we & save_addr[0], 2'b10, save_addr[22:14]};
			state       <= STATE_IDLE;
			if(save_we) begin
				command  <= CMD_WRITE;
				dq_out   <= {new_data[7:0], new_data[7:0]};
				dq_drive <= 1;
				ready    <= 1;
				hold     <= AFTER_WR[3:0] - 1'd1;
			end
			else begin
				command  <= CMD_READ;
				data_ready_delay[CAS_LATENCY+1] <= 1;
				hold     <= AFTER_RD[3:0] - 1'd1;
			end
		end

		default: state <= STATE_STARTUP;
	endcase

	old_we <= we;
	if(we & ~old_we) {ready, new_we, new_data} <= {1'b0, 1'b1, din};

	old_rd <= rd;
	// Every request drops ready and performs a complete access. Serving the
	// other byte of the previous word while holding ready high leaves upstream
	// adapters with no unambiguous completion edge and can deadlock sequential
	// reads such as a RAM/card save.
	if(rd & ~old_rd) {ready, new_rd} <= {1'b0, 1'b1};

	if(init) begin
		state            <= STATE_STARTUP;
		refresh_count    <= startup_refresh_max - sdram_startup_cycles;
		ready            <= 0;
		new_we           <= 0;
		new_rd           <= 0;
		hold             <= 0;
		data_ready_delay <= 0;
	end
end

altddio_out
#(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
)
sdramclk_ddr
(
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(clk_chip),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);

endmodule
