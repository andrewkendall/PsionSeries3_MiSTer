//============================================================================
//  Psion Series 3a for MiSTer — Solid State Disk pack (ASIC5 PACK_MODE)
//
//  Frame-level model of an SSD: an ASIC5 in PACK_MODE wrapping a flat byte
//  array (MAME psion_ssd.cpp + psion_asic5.cpp). EPOC16 mounts packs through the
//  ASIC5 protocol, not ASIC4.
//
//  Protocol state per ASIC5:
//    CONTROL frame: latch sibo_control; 0x93 (WriteMulti reg3) re-arms the
//                   Port D->C address sequence.
//    DATA frame, dispatch on control[3:0]:
//      0 Port A write  : mem[latched_addr] = data; counter mode: ++counter
//                        -> latch[7:0] (sequential write auto-increment)
//      1 Port B write  : latch mode only: latch[7:0] = data
//      2 Port B mode   : counter/latch mode select
//      3 Port D then C : latch[15:8] (+counter reset), then latch[23:16]
//    Read (data_r):
//      Select reg 2    : info byte (pack identity/size)
//      Read   reg 0    : mem[latched_addr]; counter mode: ++counter
//      Read   reg 1    : port B latch;   reg 2: ++counter, returns 0
//    NULL frame        : reset the ASIC5 state
//    latched_addr = (latch & ((1<<mem_width)-1)) | (latch[23:22] << mem_width)
//
//  Media: the pack array lives outside (BRAM/SDRAM/sim array) behind a
//  simple read/write port. After a machine reset and on every pack change the
//  door line pulses for DOOR_CLKS (real: 200 ms), as in MAME; the ASICs pass it
//  on only while the firmware has the door interrupt enabled. The info byte is
//  derived from the image size + flash flag (psion_ssd.cpp:225-246).
//  Flash images report write-protected (0xE0), matching MAME.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_ssd #(parameter DOOR_CLKS = 32'd7_372_800)   // 200 ms @ 36.864 MHz
(
	input             clk,
	input             reset,

	// SIBO frame bus (from psion_asic9), gated by this slot's channel enable
	input             sel,
	input       [7:0] frame,
	input       [1:0] ftype,        // 0=NULL 1=CONTROL 2=DATA
	input             tx_stb,
	input             rx_stb,
	output      [7:0] rx_data,      // wire-OR upstream; 0 when idle/deselected
	output            rx_busy,      // rx_data is still on its way from memory

	// pack storage port (psion_core: sim array / SDRAM region)
	output reg [23:0] mem_addr,
	output reg        mem_rd,       // pulse; respond with mem_valid+mem_q
	output reg        mem_wr,       // pulse; mem_addr/mem_din valid
	output reg  [7:0] mem_din,
	input       [7:0] mem_q,
	input             mem_valid,

	// media
	input             mount_stb,    // pack inserted or removed
	input      [23:0] img_size,     // bytes, power of two 64K..8M; 0 = no pack
	input             img_protect,  // Flash pack or read-only image
	output            door          // -> ASIC9 medchng (DoorNMI)
);

// ------------------------------------------------------------- ASIC5 state
reg [7:0]  sibo_control;
reg [7:0]  port_b_mode;
reg [7:0]  port_b_counter;
reg [7:0]  port_b_latch;
reg        port_dc_select;
reg [23:0] port_latch;
reg [7:0]  rx_out;


// info byte + memory width from image size (psion_ssd.cpp:243-266). The size
// changes together with mount_stb; zero (or an impossible size) is an empty slot.
reg [7:0] info_byte = 0;
reg [4:0] mem_width = 0;
wire mounted = (info_byte[2:0] != 0);
assign rx_data = (sel && mounted) ? rx_out : 8'h00;   // an empty slot reads 0
always @(posedge clk) begin
	if (mount_stb) begin
		info_byte[7:5] <= img_protect ? 3'b111 : 3'b000;
		case (img_size)
			24'h010000: begin info_byte[4:0] <= 5'h09; mem_width <= 5'd15; end
			24'h020000: begin info_byte[4:0] <= 5'h03; mem_width <= 5'd17; end
			24'h040000: begin info_byte[4:0] <= 5'h0B; mem_width <= 5'd17; end
			24'h080000: begin info_byte[4:0] <= 5'h0C; mem_width <= 5'd18; end
			24'h100000: begin info_byte[4:0] <= 5'h1C; mem_width <= 5'd18; end
			24'h200000: begin info_byte[4:0] <= 5'h1D; mem_width <= 5'd19; end
			24'h400000: begin info_byte[4:0] <= 5'h1E; mem_width <= 5'd20; end
			24'h800000: begin info_byte[4:0] <= 5'h1F; mem_width <= 5'd21; end
			default:    begin info_byte      <= 8'h00; mem_width <= 5'd0;  end
		endcase
	end
end

wire [23:0] width_mask   = (24'd1 << mem_width) - 1'd1;
wire [23:0] latched_addr = (port_latch & width_mask)
                         | ({22'd0, port_latch[23:22]} << mem_width);

wire        absent       = (latched_addr >= img_size);   // selects a chip this pack does not have

wire counter_mode = (port_b_mode[2:1] == 2'b00);
wire latch_mode   = (port_b_mode[2:1] == 2'b01);

// The host (ASIC9) sets sibo_tx_stb (CONTROL frame) and sibo_rx_stb (arm the
// receive) on the SAME clock in the SerialControl write, so the CONTROL byte a
// Select/Read is asking about arrives at the SAME edge the receive is evaluated.
// MAME latches the control into the slave BEFORE reading it back
// (psion_asic9.cpp:1085-1088 -> psion_asic5.cpp:171 then data_r at :320). Mirror
// that: the receive path must see the control being sent THIS cycle, not the
// previously latched one — else info-byte Select and Port-A reads evaluate the
// stale control (the info byte reads back 0 and EPOC treats the pack as empty).
wire [7:0] eff_ctrl = (sel && tx_stb && ftype == 2'd1) ? frame : sibo_control;

// --------------------------------------------------------------- door pulse
reg [31:0] door_cnt;
reg        reset_1;
assign door = (door_cnt != 0);
always @(posedge clk) begin
	reset_1 <= reset;
	if (mount_stb)          door_cnt <= DOOR_CLKS;
	else if (reset_1 && !reset) door_cnt <= DOOR_CLKS;
	else if (door_cnt != 0) door_cnt <= door_cnt - 1'd1;
	if (reset) door_cnt <= 0;
end

// ------------------------------------------------------------ frame engine
reg rd_pending /*verilator public_flat_rd*/;   // Port A read in flight toward rx_out
assign rx_busy = rd_pending;
// mem_valid stays high from the previous read until the arbiter has seen the
// new request, two clocks later when it shares this clock (the MX image).
reg [1:0] rd_settle;

always @(posedge clk) begin
	mem_rd <= 0;
	mem_wr <= 0;

	if (rd_settle != 0) rd_settle <= rd_settle - 1'd1;
	if (rd_pending && rd_settle == 0 && mem_valid) begin
		rx_out     <= mem_q;
		rd_pending <= 0;
	end

	if (sel && tx_stb && mounted) begin
		case (ftype)
			2'd0: begin                                   // NULL: reset slave
				sibo_control   <= 0;
				port_b_mode    <= 0;
				port_b_counter <= 0;
				port_b_latch   <= 0;
				port_dc_select <= 0;
				// port_latch is the pack's own address latch, not the ASIC5's
			end

			2'd1: begin                                   // CONTROL
				sibo_control <= frame;
				if (frame == 8'h93) port_dc_select <= 0;  // WriteMulti D->C
			end

			2'd2: begin                                   // DATA
				case (sibo_control[3:0])
					4'h0: begin                           // Port A write
						mem_addr <= latched_addr;
						mem_din  <= frame;
						mem_wr   <= ~info_byte[7] & ~absent;   // write-protect honored
						if (counter_mode) begin
							port_b_counter  <= port_b_counter + 1'd1;
							port_latch[7:0] <= port_b_counter + 1'd1;
						end
					end
					4'h1: if (latch_mode) begin           // Port B write
						port_b_latch    <= frame;
						port_latch[7:0] <= frame;
					end
					4'h2: port_b_mode <= frame;           // Port B mode
					4'h3: begin                           // Port D, then Port C
						if (port_dc_select)
							port_latch[23:16] <= frame;
						else begin
							port_latch[15:8] <= frame;
							if (counter_mode) begin
								port_b_counter  <= 0;
								port_latch[7:0] <= 0;
							end
						end
						port_dc_select <= 1;
					end
					default: ;
				endcase
			end
			default: ;
		endcase
	end

	// data_r: host armed a receive; eff_ctrl reflects a CONTROL frame arriving
	// on this same clock (see eff_ctrl above), matching MAME's transmit-then-read.
	if (sel && rx_stb && mounted) begin
		rx_out <= 8'h00;
		case (eff_ctrl[7:6])
			2'b01:                                        // SerialSelect
				// Asic5PackId (reg 2, bit0=0) matches PACK_MODE
				if (eff_ctrl[3:0] == 4'h2)
					rx_out <= info_byte;

			2'b11:                                        // SerialRead
				case (eff_ctrl[3:0])
					4'h0: begin                           // Port A read
						mem_addr   <= latched_addr;
						mem_rd     <= ~absent;            // reads 0
						rd_pending <= ~absent;
						rd_settle  <= 2'd3;
						if (counter_mode) begin
							port_b_counter  <= port_b_counter + 1'd1;
							port_latch[7:0] <= port_b_counter + 1'd1;
						end
					end
					4'h1: if (latch_mode) rx_out <= port_b_latch;
					4'h2: if (counter_mode) begin         // returns 0 (MAME quirk)
						port_b_counter  <= port_b_counter + 1'd1;
						port_latch[7:0] <= port_b_counter + 1'd1;
					end
					default: ;
				endcase
			default: ;
		endcase
	end

	if (reset || mount_stb) begin       // a pack just plugged in starts afresh
		mem_rd         <= 0;
		mem_wr         <= 0;
		sibo_control   <= 0;
		port_b_mode    <= 0;
		port_b_counter <= 0;
		port_b_latch   <= 0;
		port_dc_select <= 0;
		port_latch     <= 0;
		rx_out         <= 0;
		rd_pending     <= 0;
		rd_settle      <= 0;
	end
end

endmodule
