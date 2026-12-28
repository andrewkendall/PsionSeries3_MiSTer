//============================================================================
//  Psion ASIC2 — original Series 3 peripheral/SIBO controller
//============================================================================

module psion_asic2
(
	input             clk,
	input             reset,
	input      [15:0] io_addr,
	input       [7:0] io_din,
	input             io_rden,
	input             io_wren,
	output reg  [7:0] io_dout,
	output            selected,

	input       [7:0] kbd_rows,
	output      [3:0] kbd_col_scan,
	input             on_key,
	input             sibo_slave_int,
	input             door_nmi,
	input             expansion_nmi,
	input             frc_ovl,

	output            irq,
	output            nmi,
	output reg        poll_ready,
	output            buzzer,
	output            buzzer_loud,

	output reg  [7:0] sibo_frame,
	output reg  [1:0] sibo_ftype,
	output reg        sibo_tx_stb,
	output reg        sibo_rx_stb,
	input       [7:0] sibo_rx_data,
	input             sibo_rx_busy,  // a pack is still fetching its reply
	output            sibo_wait,     // hold the CPU: a reply is on its way
	output reg  [7:0] sibo_ch_sel
);

// Low byte of eight 16-bit words at 0x0080..0x008f.
assign selected = (io_addr[15:4] == 12'h008) && !io_addr[0];
wire [2:0] reg_sel = io_addr[3:1];

reg [1:0] index;
reg [7:0] icontrol0, icontrol1, iddr;
reg [7:0] control1, control2, control3;
reg [7:0] serial_data, serial_control;
reg [7:0] int_status, status, channel_control;
reg       on_key_1;
reg [8:0] busy_cnt;
reg       rx_armed;
reg [1:0] rx_settle;         // see psion_asic9: the reply is there at once
assign    sibo_wait = rx_armed;

assign kbd_col_scan = control1[3:0];
assign irq = |(status & 8'h21); // On key or slave-data interrupt
assign nmi = |(int_status[1:0] & control3[5:4]);
assign buzzer = control2[4] ? frc_ovl : control2[2];
assign buzzer_loud = control2[3];

always @(*) begin
	sibo_ch_sel = 0;
	if (channel_control[6:4] == 3'd4) sibo_ch_sel[0] = 1;
	sibo_ch_sel[4:1] = channel_control[3:0];
	if (channel_control[6:4] == 3'd5) sibo_ch_sel[5] = 1;
	if (channel_control[6:4] == 3'd6) sibo_ch_sel[6] = 1;
	if (channel_control[6:4] == 3'd7) sibo_ch_sel[7] = 1;
end

reg rden_1, wren_1;
reg [15:0] addr_1;
wire rd_stb = selected && io_rden && (!rden_1 || io_addr != addr_1);
wire wr_stb = selected && io_wren && (!wren_1 || io_addr != addr_1);

always @(*) begin
	io_dout = 0;
	case (reg_sel)
		3'd0: io_dout = {6'd0,index};
		3'd1: begin
			case (index)
				2'd0: io_dout=icontrol0;
				2'd1: io_dout=icontrol1;
				2'd2: io_dout=0;
				2'd3: io_dout=iddr;
			endcase
		end
		3'd2: io_dout=kbd_rows;
		3'd3: io_dout=int_status;
		3'd4: io_dout=status;
		3'd5: io_dout=serial_data;
		3'd6: io_dout=8'h03; // main + backup battery good
		3'd7: io_dout=0;
	endcase
end

task automatic start_tx(input [1:0] ftype, input [7:0] data);
	begin
		sibo_frame  <= data;
		sibo_ftype  <= ftype;
		sibo_tx_stb <= 1;
		status[4]   <= 1;
		poll_ready  <= 0;
		busy_cnt    <= 9'd115;
	end
endtask

task automatic start_rx;
	begin
		sibo_rx_stb <= 1;
		rx_armed    <= 1;
		rx_settle   <= 2'd3;
		status[4]   <= 1;
		poll_ready  <= 0;
		busy_cnt    <= 9'd115;
	end
endtask

always @(posedge clk) begin
	sibo_tx_stb<=0;
	sibo_rx_stb<=0;
	rden_1 <= selected && io_rden;
	wren_1 <= selected && io_wren;
	if ((selected && io_rden) || (selected && io_wren)) addr_1<=io_addr;

	on_key_1 <= on_key;
	status[5] <= sibo_slave_int;
	int_status[0] <= door_nmi;
	int_status[1] <= expansion_nmi;

	if (busy_cnt != 0) begin
		busy_cnt <= busy_cnt - 1'd1;
		if (busy_cnt == 1) begin
			status[4]<=0;
			poll_ready<=1;
		end
	end
	if (rx_settle != 0) rx_settle <= rx_settle - 1'd1;
	if (rx_armed && ((rx_settle == 0 && !sibo_rx_busy) || busy_cnt == 1)) begin
		serial_data<=sibo_rx_data; rx_armed<=0;
	end

	if (wr_stb) begin
		case (reg_sel)
			3'd0: index<=io_din[1:0];
			3'd1: begin
				case (index)
					2'd0: icontrol0<=io_din;
					2'd1: icontrol1<=io_din;
					2'd2: ; // external output port (unused)
					2'd3: iddr<=io_din;
				endcase
			end
			3'd2: control1<=io_din;
			3'd3: control2<=io_din;
			3'd4: begin
				control3<=io_din;
				if (io_din[0]) start_tx(2'd0,8'h00);
			end
			3'd5: if (serial_control[7:6] == 2'b10)
				start_tx(2'd2,io_din);
			3'd6: begin
				serial_control<=io_din;
				start_tx(2'd1,io_din);
				if (io_din[6]) start_rx();
			end
			3'd7: channel_control<=io_din;
		endcase
	end

	if (rd_stb) begin
		if (reg_sel==3'd4) begin status[0]<=0; status[2]<=0; end
		if (reg_sel==3'd5 && serial_control[4]) start_rx();
	end

	// A key press on the clock of a read-to-clear is a new event: apply it last.
	if (on_key && !on_key_1) status[0]<=1;

	if (reset) begin
		index<=0; icontrol0<=0; icontrol1<=0; iddr<=0;
		control1<=0; control2<=0; control3<=0;
		serial_data<=0; serial_control<=0; int_status<=0; status<=0;
		channel_control<=0; on_key_1<=0; busy_cnt<=0; rx_armed<=0; rx_settle<=0;
		poll_ready<=1; sibo_frame<=0; sibo_ftype<=0;
		sibo_tx_stb<=0; sibo_rx_stb<=0; rden_1<=0; wren_1<=0; addr_1<=0;
	end
end

endmodule
