//============================================================================
//  Psion ASIC1 — original Series 3 main system controller
//
//  Register, timer, interrupt and protection behaviour follows MAME's
//  psion_asic1_device.  The CPU memory decoder itself is direct on Series 3;
//  this block supplies only the write-protection verdict.
//============================================================================

module psion_asic1
(
	input             clk,
	input             reset,
	input             ce_32k,
	input             ce_frc,
	input             paused,         // CPU held for a RAM save: hold the watchdog

	input      [15:0] io_addr,
	input       [7:0] io_din,
	input             io_rden,
	input             io_wren,
	input             io_second,      // second byte of a word access
	output      [7:0] io_dout,

	input      [19:0] cpu_addr,
	input             cpu_wr_stb,
	output            cpu_wr_allowed,

	input             asic2_irq,
	input             asic2_nmi,
	output reg        frc_ovl,
	output reg        irq,
	output reg  [9:0] irq_vector,
	output            nmi,

	output            lcd_enable,
	output     [15:0] lcd_size,
	output     [15:0] lcd_control
);

reg [15:0] status;
reg [15:0] lcd_size_r, lcd_control_r;
reg  [7:0] int_status, int_mask;
reg        prot_on;
reg [15:0] prot_lower_raw, prot_upper_raw;
reg [15:0] frc_count, frc_reload;
reg  [1:0] watchdog_count;
reg [12:0] tick4_div;
reg  [9:0] tick32_div;
reg        addr_trap;

assign lcd_enable  = status[5];
assign lcd_size    = lcd_size_r;
assign lcd_control = lcd_control_r;
assign nmi = status[8] | status[9] | addr_trap;

// The bounds include the first word of a process: EPOC16 keeps a marker there to
// find stray writes, and Scrabble writes to it (MAME traps that write).
wire [19:0] prot_lower = {prot_lower_raw,4'h0};
wire [19:0] prot_upper = {prot_upper_raw,4'hF};
wire [19:0] prot_pa = {cpu_addr[19:1],1'b0};   // the bus word, as the ASIC sees it
assign cpu_wr_allowed = !prot_on || (prot_pa >= prot_lower && prot_pa <= prot_upper);

reg rden_1, wren_1;
reg [15:0] addr_1;
wire rd_stb = io_rden && (!rden_1 || io_addr != addr_1);
wire wr_stb = io_wren && (!wren_1 || io_addr != addr_1);
wire [15:0] reg_sel = {io_addr[15:1],1'b0};
wire hi_byte = io_addr[0];

wire [7:0] pending = int_status & int_mask;
always @(*) begin
	irq = |pending;
	casez (pending)
		8'bzzzzzzz1: irq_vector = 10'd480;
		8'bzzzzzz10: irq_vector = 10'd484;
		8'bzzzzz100: irq_vector = 10'd488;
		8'bzzzz1000: irq_vector = 10'd492;
		8'bzzz10000: irq_vector = 10'd496;
		8'bzz100000: irq_vector = 10'd500;
		8'bz1000000: irq_vector = 10'd504;
		8'b10000000: irq_vector = 10'd508;
		default: irq_vector = 10'd480;
	endcase
end

// A word is moved as two bytes but is one access: take the whole register with
// the first byte and hold its high half for the second.
wire word_hi = io_second & io_addr[0];
reg [15:0] rd_word;
reg  [7:0] rd_held;
always @(*) begin
	case (reg_sel)
		16'h0002: rd_word = status;
		16'h0006: rd_word = {8'h00,pending};
		16'h0008: rd_word = {8'h00,int_mask};
		16'h0012: rd_word = frc_count;
		16'h0014: rd_word = 16'h0000;
		default:  rd_word = 16'hFFFF;
	endcase
end
assign io_dout = word_hi ? rd_held : hi_byte ? rd_word[15:8] : rd_word[7:0];
always @(posedge clk) if (rd_stb && !word_hi) rd_held <= rd_word[15:8];

always @(posedge clk) begin
	rden_1 <= io_rden;
	wren_1 <= io_wren;
	addr_1 <= io_addr;
	addr_trap <= 0;

	// ASIC2 interrupt/NMI are level inputs to ASIC1.
	int_status[4] <= asic2_irq;
	status[9] <= asic2_nmi;

	// 4Hz base drives the watchdog and the slow tick mode.
	if (ce_32k) begin
		tick4_div <= tick4_div + 1'd1;
		if (tick4_div == 13'd8191) begin
			tick4_div <= 0;
			watchdog_count <= watchdog_count + 1'd1;
			if (watchdog_count == 2'd2 && !paused) status[8] <= 1;
		end
		// 32.768Hz tick is ce_32k / 1000.
		if (status[1]) begin
			tick32_div <= (tick32_div == 10'd999) ? 10'd0 : tick32_div + 1'd1;
		end else tick32_div <= 0;
	end

	if (paused) watchdog_count <= 0;

	if (ce_frc) begin
		frc_count <= frc_count - 1'd1;
		if (frc_count == 16'h0001) begin
			frc_ovl <= ~frc_ovl;
		end
		if (frc_count == 16'h0000 && status[0]) frc_count <= frc_reload;
	end

	if (wr_stb) begin
		case (reg_sel)
			16'h0002: begin
				if (!hi_byte) status[7:0] <= io_din;
			end
			16'h0004: begin
				if (hi_byte) lcd_size_r[15:8] <= io_din;
				else lcd_size_r[7:0] <= io_din;
			end
			16'h0006: begin
				if (hi_byte) lcd_control_r[15:8] <= io_din;
				else lcd_control_r[7:0] <= io_din;
			end
			16'h0008: if (!hi_byte) int_mask <= io_din;
			// one event per access: not again for the high half of a word
			16'h000C: if (!word_hi) int_status[0] <= 0;
			16'h000E: if (!word_hi) int_status[5] <= 0;
			16'h0010: if (!word_hi) watchdog_count <= 0;
			16'h0012: begin
				if (hi_byte) begin
					frc_reload <= {io_din,frc_reload[7:0]};
					frc_count  <= {io_din,frc_reload[7:0]};
				end else frc_reload[7:0] <= io_din;
			end
			16'h0014: prot_on <= 1;
			16'h0016: begin
				if (hi_byte) prot_upper_raw[15:8] <= io_din;
				else prot_upper_raw[7:0] <= io_din;
			end
			16'h0018: begin
				if (hi_byte) prot_lower_raw[15:8] <= io_din;
				else prot_lower_raw[7:0] <= io_din;
			end
			default: ; // sound registers are not yet connected by MAME either
		endcase
	end

	if (rd_stb && reg_sel == 16'h0014) prot_on <= 0;

	// An event on the same clock as its EOI is a new interrupt: apply it last.
	if (ce_32k && (status[1] ? tick32_div == 10'd999 : tick4_div == 13'd8191))
		int_status[0] <= 1;
	if (ce_frc && frc_count == 16'h0001) int_status[5] <= 1;

	if (cpu_wr_stb && !cpu_wr_allowed) addr_trap <= 1;

	if (reset) begin
		status<=0; lcd_size_r<=0; lcd_control_r<=0;
		int_status<=0; int_mask<=0;
		prot_on<=0; prot_lower_raw<=0; prot_upper_raw<=0;
		frc_count<=0; frc_reload<=0; frc_ovl<=0;
		watchdog_count<=0; tick4_div<=0; tick32_div<=0;
		addr_trap<=0; rden_1<=0; wren_1<=0; addr_1<=0;
	end
end

endmodule
