//============================================================================
//  Psion Series 3a for MiSTer — ASIC9 (the mega-ASIC)
//
//  Memory controller + paging, I/O register file, 8-source interrupt
//  controller + NMI, timers (32Hz tick / FRC1 / FRC2 / watchdog / RTC),
//  keyboard column strobe, sound FIFO, and the frame-level SIBO serial host.
//  Follows MAME psion_asic9.cpp; its line references are cited per register below.
//
//  I/O is byte-wise (the V30MZ core issues byte accesses on its RegBus):
//  ASIC9's 16-bit registers live at even port addresses, high byte at odd.
//  io_dout is combinational; read/write side effects fire once per access
//  via strobe + address-change detection (the CPU holds rden/wren across
//  several clocks and changes the address for the second byte of a word).
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//============================================================================

module psion_asic9
(
	input             clk,           // 36.864 MHz
	input             reset,

	// clock enables from psion_ce_gen
	input             ce_32k,        // 32768 Hz
	input             ce_frc,        // 512 kHz
	input             ce_snd,        // 8 kHz nominal codec rate
	input       [1:0] fitted_ram,     // 0=256K, 1=512K, 2=1M, 3=2M
	input             mx_ram_geometry,// ASIC9MX programmed device sizes are 4x
	input       [8:0] busy_clks,      // 12 ASIC half-clock SIBO busy interval
	input             paused,         // CPU held for a RAM save: hold the watchdog
	input      [31:0] host_seconds,   // MiSTer local time, seconds since 1970
	input             host_valid,

	// CPU I/O (RegBus): byte data, 16-bit port address, combinational read
	input      [15:0] io_addr,
	input       [7:0] io_din,
	input             io_rden,
	input             io_wren,
	input             io_second,     // this is the second byte of a word access
	output      [7:0] io_dout,

	// CPU memory translation (combinational; a9.cpp:511-578)
	input      [19:0] cpu_la,        // logical byte address
	output     [23:0] cpu_pa,        // translated physical byte address
	output            cpu_isrom,     // 1 = ROM space (logical bit19)
	output            cpu_rom_hit,   // ... and the page selects fitted ROM
	output            cpu_ram_hit,   // RAM space decode hit (banked, a9.cpp:460-481)
	output     [20:0] cpu_ram_off,   // byte offset into the fitted RAM (up to 2MB)
	output            cpu_wr_allowed,// protection verdict for this write addr
	input             cpu_wr_stb,    // a CPU write is being committed (for NMI)

	// interrupts to the CPU
	output reg        irq,           // level INTR
	output reg  [9:0] irq_vector,    // (0x78 + n) * 4, for the vector fetch
	output            nmi,           // level (CPU edge-detects)
	output reg        poll_ready,    // NEC /POLL: 1 = SIBO engine idle

	// keyboard (psion_keyboard)
	output reg  [7:0] kbd_col_sel,   // column strobe mask (a9.cpp:1031-1043)
	input      [10:0] kbd_row_in,    // OR of strobed columns, active high
	input             kbd_on_key,    // any wake key held -> EINT0 (3a.cpp:416)

	// machine status
	input             mains_present,
	input             low_battery,

	// LCD (psion_lcd)
	output            lcd_enable,    // A9WControl b10
	output     [15:0] lcd_size,      // A9WLcdSize
	output            grey_zero_mode,// A9WControl b7 (unused by MAME renderer)

	// sound (psion_codec)
	output reg  [7:0] snd_pcm,       // A-law byte popped from the FIFO (play)
	output reg        snd_pcm_valid, // pulse per popped byte
	output reg        buzzer,        // 1-bit buzzer level
	output     [15:0] portcd,        // Port CD latch (b3 AMPEN, b7:6 VOL, ...)

	// SIBO frame-level host interface (psion_sibo bus / psion_ssd slaves)
	output reg  [7:0] sibo_frame,    // frame payload byte
	output reg  [1:0] sibo_ftype,    // 0=NULL 1=CONTROL 2=DATA (a9.h:166)
	output reg        sibo_tx_stb,
	output reg        sibo_rx_stb,   // arm a receive; result latched at busy end
	input       [7:0] sibo_rx_data,  // wire-OR of enabled channels
	input             sibo_rx_busy,  // a pack is still fetching its reply
	output            sibo_wait,     // hold the CPU: a reply is on its way
	output reg  [7:0] sibo_ch_sel,   // ChannelSelect (b0-4 = Pack1-5 enable)
	input             sibo_slave_int,// expansion interrupt (level) -> IRQ2
	input             eint1,         // expansion interrupt A (Condor on 3c)
	input             eint2,         // expansion interrupt B
	input             door_nmi_in,   // SSD door/media-change (level)
	input             door_switch,   // SSD door state -> status b4

	// debug / bring-up
	output reg  [7:0] post_code      // last POST byte written to IO 0x00
);

// ------------------------------------------------------------------ registers
reg [15:0] control /*verilator public_flat_rd*/;
reg [15:0] lcd_size_r;       // 0x04W A9WLcdSize
reg [15:0] lcd_control;      // 0x06W A9WLcdControl (timing hints; unused)
reg  [7:0] int_status /*verilator public_flat_rd*/;
reg  [7:0] int_mask /*verilator public_flat_rd*/;
reg [15:0] status;           // 0x04R A9WStatus
reg  [7:0] psel_6000, psel_7000, psel_8000, psel_9000;
reg        prot_on;
reg [15:0] prot_upper_raw, prot_lower_raw;
reg [15:0] ab_data, ab_ddr;  // Port AB (DDR: 1 = output)
reg [15:0] cd_data, cd_ddr;  // Port CD (DDR INVERTED: 1 = input, a9.cpp:693)
reg [15:0] control_extra;    // 0x2C A9WControlExtra
reg [31:0] rtc;              // 1 Hz seconds counter
reg [31:0] rtc_was;          // the counter without a half-written word
reg  [7:0] rtc_lo;
reg [15:0] frc1_count /*verilator public_flat_rd*/, frc1_reload;
reg [15:0] frc2_count, frc2_reload;
reg  [1:0] watchdog_count;
reg        buz_toggle;
reg  [7:0] serial_control;   // 0x8C
reg  [7:0] serial_data;      // 0x8A

assign lcd_enable     = control[10];
assign grey_zero_mode = control[7];
// A9WLcdSize resets to the 3a panel geometry (480x160 -> 0x7257) rather than
// MAME's "undefined": the LCD needs sane numbers before the ROM writes it.
assign lcd_size       = lcd_size_r;
assign portcd         = cd_data;
// A9WControl b8/b9 enable the door and low-battery sources. MAME ignores them,
// but every EPOC16 ROM installs its NMI vector first and sets them afterwards,
// so an ungated door pulse during start-up would vector through blank RAM.
assign nmi            = status[0] | status[1] | (status[2] & control[8])
                                              | (status[3] & control[9]);

// ---------------------------------------------------------- memory translate
// a9.cpp:511-539: page = top nibble of the 20-bit logical address; 64KB pages.
// Device select is LOGICAL bit 19 (a9.cpp:541-578): 0-7 RAM space, 8-F ROM.
wire [15:0] la_off = cpu_la[15:0];
assign cpu_isrom = cpu_la[19];
assign cpu_rom_hit = cpu_la[19] && cpu_pa[23];   // ROM is fitted from 0x800000 up
assign cpu_pa =
	(cpu_la[19:16] == 4'h6) ? {psel_6000, la_off} :
	(cpu_la[19:16] == 4'h7) ? {psel_7000, la_off} :
	(cpu_la[19:16] == 4'h8) ? {psel_8000, la_off} :
	(cpu_la[19:16] == 4'h9) ? {psel_9000, la_off} :
	(cpu_la[19:16] >= 4'hA) ? {4'hF, cpu_la} :     // fixed band -> 0xFxxxxx
	                          {4'h0, cpu_la};      // 0x00000-0x5FFFF identity

// RAM space banking (a9.cpp:426-481 configure_ram). ASIC9 RAM is fitted as one
// or two devices: 256/512KB use 256KB devices (type 1), while 1/2MB use 1MB
// devices (type 2). A9WControl[4:3] selects the *programmed* device geometry;
// EPOC deliberately changes it while probing. Address bits between the fitted
// and programmed device size alias exactly as real DRAM, while the bank select
// remains at the programmed stride. Keeping fitted and programmed geometry
// separate is essential: the kernel continues to use the probed bank layout.
wire [1:0] ram_dt = control[4:3];
// ASIC9:   64K/256K/1M/4M bytes per device for programmed types 0..3.
// ASIC9MX: 256K/1M/4M/16M, i.e. the same decode shifted by one step.
// A 24-bit physical address cannot select a second 16M device, so effective
// type 4 has a constant slot zero and aliases within the fitted first device.
wire [2:0] ram_geom = {1'b0, ram_dt} + {2'b00, mx_ram_geometry};
wire [1:0] ram_slot = (ram_geom == 3'd0) ? cpu_pa[17:16] :
                      (ram_geom == 3'd1) ? cpu_pa[19:18] :
                      (ram_geom == 3'd2) ? cpu_pa[21:20] :
                      (ram_geom == 3'd3) ? cpu_pa[23:22] : 2'd0;
wire ram_two_devices = fitted_ram[0];
wire ram_1m_device   = fitted_ram[1];
wire [19:0] ram_bank_off = (ram_geom == 3'd0) ? {4'b0000, cpu_pa[15:0]} :
                           (ram_geom == 3'd1) ? {2'b00, cpu_pa[17:0]} :
                           ram_1m_device    ? cpu_pa[19:0] :
                                              {2'b00, cpu_pa[17:0]};
wire [20:0] ram_bank_base = ram_slot[0]
	? (ram_1m_device ? 21'h100000 : 21'h040000) : 21'd0;
assign cpu_ram_hit = ~cpu_isrom && ~ram_slot[1] &&
	                 (ram_two_devices || ~ram_slot[0]);
assign cpu_ram_off = ram_bank_base + {1'b0, ram_bank_off};

// Protection (a9.cpp:499-509): checked on the TRANSLATED address of the bus
// word; writable iff lower <= pa <= upper when enabled, 16-byte granularity.
// The first word of a process is inside: EPOC16 keeps a marker there to find
// stray writes, and Scrabble writes to it (MAME has lower < pa and traps).
// It comes before the RAM/ROM choice, so a stray write to ROM is caught too.
wire [23:0] prot_pa = {cpu_pa[23:1], 1'b0};
wire [23:0] prot_upper = {4'd0, prot_upper_raw, 4'hF};
wire [23:0] prot_lower = {4'd0, prot_lower_raw, 4'h0};
assign cpu_wr_allowed = !prot_on || (prot_pa >= prot_lower && prot_pa <= prot_upper);

// ------------------------------------------------------------- IO access strobes
// The CPU holds rden/wren high for several clocks per byte and switches the
// address for the second byte of a word access: fire once per (strobe, addr).
reg        rden_1, wren_1;
reg [15:0] addr_1;
wire rd_stb = io_rden & (~rden_1 | (io_addr != addr_1));
wire wr_stb = io_wren & (~wren_1 | (io_addr != addr_1));
always @(posedge clk) begin
	rden_1 <= io_rden;
	wren_1 <= io_wren;
	addr_1 <= io_addr;
end

wire [15:0] reg_sel = {io_addr[15:1], 1'b0};
wire        hi_byte = io_addr[0];
// The CPU moves a word as two bytes; the ASIC sees one access. The whole
// register is taken with the first byte and its high half is held for the
// second, so a counter cannot change in between and nothing happens twice.
wire        word_hi = io_second & io_addr[0];

// ------------------------------------------------------ keyboard column strobe
// a9.cpp:1031-1043: CtrlExtra[3:0]: 0x0 = ALL columns, 0x1-0x7 = none,
// 0x8..0xF = one-hot COL0..COL7.
always @(*) begin
	case (control_extra[3:0])
		4'h0:    kbd_col_sel = 8'hFF;
		4'h8, 4'h9, 4'hA, 4'hB,
		4'hC, 4'hD, 4'hE, 4'hF: kbd_col_sel = 8'h01 << control_extra[2:0];
		default: kbd_col_sel = 8'h00;
	endcase
end

// Port AB read value (a9.cpp:682-685): inputs where DDR=0; kbd on bits 0-10.
wire [15:0] port_ab_in = {5'd0, kbd_row_in};
wire [15:0] port_ab_r  = (ab_data & ab_ddr) | (port_ab_in & ~ab_ddr);
// Port CD read value (a9.cpp:692-695): INVERTED DDR (1 = input); no external
// CD inputs are modelled (codec status etc. read as 0).
wire [15:0] port_cd_r  = (cd_data & ~cd_ddr);

// --------------------------------------------------------------- sound FIFO
// 16 x 8-bit (a9.h:140). CPU pushes via IO 0x1A; the 8kHz tick pops toward
// the codec in play mode (ControlExtra b7=1) and raises IRQ0 (a9.cpp:312-335).
reg [7:0] fifo[0:15];
reg [3:0] fifo_rd, fifo_wr;
reg [4:0] fifo_cnt;
wire fifo_full  = (fifo_cnt == 16);
wire fifo_empty = (fifo_cnt == 0);

// ------------------------------------------------------------------- timers
// All divider chains are exact integers from clk:
// tick 32.768 Hz = ce_32k/1000; watchdog 4 Hz = ce_32k/8192; RTC 1 Hz =
// ce_32k/32768; FRC alt rates 1 Hz / 1024 Hz from ce_32k.
reg [9:0]  tick_div;     // /1000
reg [12:0] wdog_div;     // /8192
reg [14:0] sec_div;      // /32768
reg [4:0]  frc2_1k_div;  // /32 -> 1024 Hz
wire tick_pulse = ce_32k && (tick_div == 10'd999);
wire wdog_pulse = ce_32k && (wdog_div == 13'd8191);
wire sec_pulse  = ce_32k && (sec_div == 15'd32767);
wire [31:0] rtc_now   = rtc_was + {31'd0, sec_pulse};
wire [31:0] rtc_now_1 = rtc + {31'd0, sec_pulse};
wire frc2_1k    = ce_32k && (frc2_1k_div == 5'd31);
wire frc1_ce    = control[13] ? ce_frc : sec_pulse;          // a9.cpp:818-820
wire frc2_ce    = control[15] ? ce_frc : frc2_1k;            // a9.cpp:825-827

// ------------------------------------------------------------ interrupt logic
// int_status bits (a9.cpp:398-419): 0 Sound, 1 Timer, 2 Slave, 3 EINT0 (kbd
// wake), 4 EINT1, 5 EINT2, 6 Frc1, 7 Frc2. Level sources 2-5 mirror their
// inputs; 0/1/6/7 are latched until their EOI ports.
wire [7:0] pending = int_status & int_mask;
always @(posedge clk) begin
	irq <= |pending;
	// priority scan, bit 0 highest; vector byte address = (0x78+n)*4 = 480+4n
	casez (pending)
		8'bzzzzzzz1: irq_vector <= 10'd480;   // 0x78 CSINT
		8'bzzzzzz10: irq_vector <= 10'd484;   // 0x79 TINT
		8'bzzzzz100: irq_vector <= 10'd488;   // 0x7A SSINT
		8'bzzzz1000: irq_vector <= 10'd492;   // 0x7B EINT0
		8'bzzz10000: irq_vector <= 10'd496;   // 0x7C EINT1
		8'bzz100000: irq_vector <= 10'd500;   // 0x7D EINT2
		8'bz1000000: irq_vector <= 10'd504;   // 0x7E FRC1OI
		8'b10000000: irq_vector <= 10'd508;   // 0x7F FRC2OI
		default:     irq_vector <= 10'd480;
	endcase
end

// ------------------------------------------------------------- SIBO busy/POLL
// transmit/receive clear POLL and arm a busy one-shot; POLL re-asserts at
// expiry (a9.cpp:1129-1161, 424). The reply itself is there at once, as in MAME:
// the pack file system asks for a byte (OUT 8Ch) and takes it with the very next
// instruction (IN 8Ah), without a POLL. The CPU is held for the few clocks a
// pack in SDRAM needs, never longer than the busy window.
reg [8:0] busy_cnt;
reg       rx_armed;
reg [1:0] rx_settle;         // until the slaves have seen the request
assign    sibo_wait = rx_armed;
reg       door_1, lowbat_1;

// ------------------------------------------------------------- combinational read
// a9.cpp:585-760. Values are pre-side-effect; effects fire in the clocked block.
reg [15:0] rd_word;
reg  [7:0] rd_held;
always @(*) begin
	case (reg_sel)
		16'h0002: rd_word = control;
		16'h0004: rd_word = status;
		16'h0006: rd_word = {8'h00, int_status & int_mask};
		16'h0008: rd_word = {8'h00, int_mask};
		16'h0012: rd_word = frc1_count;
		16'h001A: rd_word = {8'h00, fifo[fifo_rd]};       // SoundData dequeue
		16'h001E: rd_word = frc2_count;
		16'h0020: rd_word = port_ab_r;
		16'h0022: rd_word = ab_ddr;
		16'h0024: rd_word = port_cd_r;
		16'h0026: rd_word = cd_ddr;
		16'h0028: rd_word = {psel_7000, psel_6000};
		16'h002A: rd_word = {psel_9000, psel_8000};
		16'h002C: rd_word = control_extra;
		16'h0080: rd_word = rtc[15:0];
		16'h0082: rd_word = rtc[31:16];
		16'h008A: rd_word = {8'h00, serial_data};
		16'h008E: rd_word = {8'h00, sibo_ch_sel};
		default:  rd_word = 16'h0000;   // Index, ProtectionOff, PumpControl, SlaveData
	endcase
end
assign io_dout = word_hi ? rd_held : hi_byte ? rd_word[15:8] : rd_word[7:0];
always @(posedge clk) if (rd_stb && !word_hi) rd_held <= rd_word[15:8];

// ------------------------------------------------------------- clocked engine
always @(posedge clk) begin
	reg push_ev, pop_ev;   // FIFO net-change flags (blocking temps, see below)
	push_ev = 1'b0;
	pop_ev  = 1'b0;

	// one-clock pulses
	snd_pcm_valid <= 0;
	sibo_tx_stb   <= 0;
	sibo_rx_stb   <= 0;

	// ---- timers -------------------------------------------------------
	if (ce_32k) begin
		tick_div    <= (tick_div    == 10'd999)   ? 10'd0 : tick_div + 1'd1;
		wdog_div    <= (wdog_div    == 13'd8191)  ? 13'd0 : wdog_div + 1'd1;
		sec_div     <= (sec_div     == 15'd32767) ? 15'd0 : sec_div + 1'd1;
		frc2_1k_div <= (frc2_1k_div == 5'd31)     ? 5'd0  : frc2_1k_div + 1'd1;
	end

	if (wdog_pulse) begin                                        // a9.cpp:295-306
		watchdog_count <= watchdog_count + 1'd1;
		if (watchdog_count == 2'd2 && !paused) status[0] <= 1'b1;// -> 3: WatchDogNMI
	end

	// The CPU cannot kick the watchdog while a RAM save holds it. Real hardware
	// has no such pause, so the count restarts when the CPU is released.
	if (paused) watchdog_count <= 2'd0;

	if (sec_pulse) rtc <= rtc + 1'd1;
	if (sec_pulse) rtc_was <= rtc_was + 1'd1;

	// FRC1/2: 16-bit down counters; IRQ at 0; reload at the 0xFFFF tick after
	// wrap when the prescale bit is set (a9.cpp:259-293).
	if (frc1_ce) begin
		frc1_count <= frc1_count - 1'd1;
		if (frc1_count == 16'h0001) begin                        // reaches 0
			if (control_extra[5]) buz_toggle <= ~buz_toggle;     // IRQ: see below
		end
		if (frc1_count == 16'h0000 && control[12])               // 0xFFFF tick
			frc1_count <= frc1_reload;
	end
	if (frc2_ce) begin
		frc2_count <= frc2_count - 1'd1;
		if (frc2_count == 16'h0000 && control[14])
			frc2_count <= frc2_reload;
	end

	// buzzer source select (ControlExtra b5: 0 = direct b4, 1 = FRC1 toggle)
	buzzer <= control_extra[5] ? buz_toggle : control_extra[4];

	// ---- sound tick (a9.cpp:312-335) -----------------------------------
	if (ce_snd && control[11]) begin                             // SoundEnable
		if (control_extra[7]) begin                              // play
			if (!fifo_empty) begin
				snd_pcm       <= fifo[fifo_rd];
				snd_pcm_valid <= 1;
				fifo_rd       <= fifo_rd + 1'd1;
				pop_ev        = 1'b1;
			end
		end
		else begin                                               // record: mic = silence
			if (!fifo_full) begin
				fifo[fifo_wr] <= 8'hD5;                          // A-law 0
				fifo_wr  <= fifo_wr + 1'd1;
				push_ev  = 1'b1;
			end
		end
	end

	// ---- level interrupt sources ---------------------------------------
	int_status[2] <= sibo_slave_int;                             // (EOI also clears below)
	int_status[3] <= kbd_on_key;                                 // EINT0 wake
	int_status[4] <= eint1;
	int_status[5] <= eint2;

	// NMI status sources: set on the input's rising edge, cleared when the
	// input drops (MAME medchng_w semantics) — NOT level-refreshed, so an
	// A9BNmiClear during a still-high pulse is not immediately re-asserted.
	door_1   <= door_nmi_in;
	lowbat_1 <= low_battery;
	if (door_nmi_in & ~door_1)   status[2] <= 1'b1;              // DoorNMI
	if (~door_nmi_in)            status[2] <= 1'b0;
	if (low_battery & ~lowbat_1) status[3] <= 1'b1;
	if (~low_battery)            status[3] <= 1'b0;
	status[4] <= door_switch;
	status[5] <= mains_present;

	// ---- SIBO busy window ----------------------------------------------
	if (busy_cnt != 0) begin
		busy_cnt <= busy_cnt - 1'd1;
		if (busy_cnt == 1) poll_ready <= 1'b1;                   // a9.cpp:424
	end
	if (rx_settle != 0) rx_settle <= rx_settle - 1'd1;
	if (rx_armed && ((rx_settle == 0 && !sibo_rx_busy) || busy_cnt == 1)) begin
		serial_data <= sibo_rx_data;
		rx_armed    <= 0;
	end

	// ---- IO write side effects -----------------------------------------
	if (wr_stb) begin
		case (reg_sel)
			16'h0000: if (!hi_byte) post_code <= io_din;         // POST (a9.cpp:775-788)

			16'h0002: begin                                      // A9WControl
				if (hi_byte) control[15:8] <= io_din;
				else         control[7:0]  <= io_din;
			end

			16'h0004: begin                                      // A9WLcdSize
				if (hi_byte) lcd_size_r[15:8] <= io_din;
				else         lcd_size_r[7:0]  <= io_din;
			end

			16'h0006: begin                                      // A9WLcdControl
				if (hi_byte) lcd_control[15:8] <= io_din;
				else         lcd_control[7:0]  <= io_din;
			end

			16'h0008: begin
				if (hi_byte) status[3:0] <= 4'h0;                // A9BNmiClear
				else         int_mask    <= io_din;
			end

			16'h000A: ;                                          // NonSpecificEoi: no-op (a9.cpp:868)

			16'h000C: begin
				if (hi_byte) int_status[2] <= 1'b0;              // SerialSlaveEoi
				else         int_status[1] <= 1'b0;              // TimerEoi
			end

			16'h000E: begin
				if (hi_byte) int_status[7] <= 1'b0;              // Frc2Eoi
				else         int_status[6] <= 1'b0;              // Frc1Eoi
			end

			16'h0010: watchdog_count <= 2'd0;                    // ResetWatchDog

			16'h0012: begin                                      // Frc1Data
				if (hi_byte) begin
					frc1_count  <= {io_din, frc1_reload[7:0]};
					frc1_reload <= {io_din, frc1_reload[7:0]};
				end
				else frc1_reload[7:0] <= io_din;
			end

			16'h0014: begin                                      // Protection on/off
				if (hi_byte) prot_on <= 1'b0;
				else         prot_on <= 1'b1;
			end

			16'h0016: begin                                      // ProtectionUpper
				if (hi_byte) prot_upper_raw[15:8] <= io_din;
				else         prot_upper_raw[7:0]  <= io_din;
			end

			16'h0018: begin                                      // ProtectionLower
				if (hi_byte) prot_lower_raw[15:8] <= io_din;
				else         prot_lower_raw[7:0]  <= io_din;
			end

			16'h001A: if (!hi_byte && !fifo_full) begin          // SoundData enqueue
				fifo[fifo_wr] <= io_din;
				fifo_wr  <= fifo_wr + 1'd1;
				push_ev  = 1'b1;
			end

			16'h001C: if (!hi_byte) int_status[0] <= 1'b0;       // SoundEoi

			16'h001E: begin                                      // Frc2Data
				if (hi_byte) begin
					frc2_count  <= {io_din, frc2_reload[7:0]};
					frc2_reload <= {io_din, frc2_reload[7:0]};
				end
				else frc2_reload[7:0] <= io_din;
			end

			16'h0020: begin                                      // Port AB drive
				if (hi_byte) ab_data[15:8] <= io_din;
				else         ab_data[7:0]  <= io_din;
			end
			16'h0022: begin
				if (hi_byte) ab_ddr[15:8] <= io_din;
				else         ab_ddr[7:0]  <= io_din;
			end
			16'h0024: begin                                      // Port CD drive
				if (hi_byte) cd_data[15:8] <= io_din;
				else         cd_data[7:0]  <= io_din;
			end
			16'h0026: begin
				if (hi_byte) cd_ddr[15:8] <= io_din;
				else         cd_ddr[7:0]  <= io_din;
			end

			16'h0028: begin
				if (hi_byte) psel_7000 <= io_din;
				else         psel_6000 <= io_din;
			end
			16'h002A: begin
				if (hi_byte) psel_9000 <= io_din;
				else         psel_8000 <= io_din;
			end

			16'h002C: begin                                      // A9WControlExtra
				if (hi_byte) control_extra[15:8] <= io_din;
				else         control_extra[7:0]  <= io_din;
			end

			16'h002E: ;                                          // PumpControl: log only

			// A word is one write: its high byte sets the whole register again, so
			// a second that ticks between the two bytes cannot carry through it.
			16'h0080: begin
				if (word_hi) begin
					rtc <= {rtc_now[31:16], io_din, rtc_lo};
				end
				else if (hi_byte) rtc[15:8] <= io_din;
				else begin rtc[7:0] <= io_din; rtc_lo <= io_din; rtc_was <= rtc_now_1; end
			end
			16'h0082: begin
				if (word_hi) begin
					rtc <= {io_din, rtc_lo, rtc_now[15:0]};
					// Every EPOC start-up zeroes the counter, then falls back to a
					// 1993 default date because the clock looks unset. Zero is not a
					// date a user can choose, so it means "unset": use MiSTer's time.
					// The low word was written first and may have ticked since.
					if (host_valid && {io_din, rtc_lo} == 16'd0 && rtc_now[15:1] == 15'd0)
						rtc <= host_seconds;
				end
				else if (hi_byte) rtc[31:24] <= io_din;
				else begin rtc[23:16] <= io_din; rtc_lo <= io_din; rtc_was <= rtc_now_1; end
			end

			// ---- SIBO host engine (a9.cpp:1065-1106) --------------------
			16'h0084: if (!hi_byte) begin                        // NullFrame
				sibo_frame  <= 8'h00;
				sibo_ftype  <= 2'd0;
				sibo_tx_stb <= 1;
				poll_ready  <= 0;
				busy_cnt    <= busy_clks;
			end

			16'h008A: if (!hi_byte) begin                        // SerialData W
				if (serial_control[7:6] == 2'b10) begin          // Write op
					sibo_frame  <= io_din;                       // DATA frame
					sibo_ftype  <= 2'd2;
					sibo_tx_stb <= 1;
					poll_ready  <= 0;
					busy_cnt    <= busy_clks;
				end
			end

			16'h008C: if (!hi_byte) begin                        // SerialControl
				serial_control <= io_din;
				sibo_frame     <= io_din;                        // CONTROL frame
				sibo_ftype     <= 2'd1;
				sibo_tx_stb    <= 1;
				poll_ready     <= 0;
				busy_cnt       <= busy_clks;
				// bit6 covers both Select (01) and Read (11) ops — both expect
				// a response frame (a9.cpp:1087: (control & 0x40) == 0x40)
				if (io_din[6]) begin
					sibo_rx_stb <= 1;
					rx_armed    <= 1;
					rx_settle   <= 2'd3;
				end
			end

			16'h008E: if (!hi_byte) sibo_ch_sel <= io_din;       // ChannelSelect

			default: ;
		endcase
	end

	// ---- IO read side effects ------------------------------------------
	if (rd_stb && !word_hi) begin
		case (reg_sel)
			16'h0004: status[13] <= 1'b0;                        // Reset self-clears
			16'h0014: if (!hi_byte) prot_on <= 1'b0;             // ProtectionOff read
			16'h001A: if (!hi_byte && !fifo_empty) begin         // SoundData dequeue
				fifo_rd  <= fifo_rd + 1'd1;
				pop_ev   = 1'b1;
			end
			16'h008A: if (serial_control[4]) begin               // Multi: prefetch next
				sibo_rx_stb <= 1;
				rx_armed    <= 1;
				rx_settle   <= 2'd3;
				poll_ready  <= 0;
				busy_cnt    <= busy_clks;
			end
			default: ;
		endcase
	end

	// ---- event beats EOI -------------------------------------------------
	// An event landing on the very clock an EOI clears its predecessor is a new
	// interrupt, not part of the old one: apply it last so it is never lost.
	if (tick_pulse)                       int_status[1] <= 1'b1;
	if (frc1_ce && frc1_count == 16'h0001) int_status[6] <= 1'b1;
	if (frc2_ce && frc2_count == 16'h0001) int_status[7] <= 1'b1;
	if (ce_snd && control[11])            int_status[0] <= 1'b1;

	// ---- protection violation -> NMI (a9.cpp:499-509) --------------------
	if (cpu_wr_stb && !cpu_wr_allowed)
		status[1] <= 1'b1;                                       // ProtectedModeNMI

	// ---- sound FIFO occupancy: one net update -----------------------------
	// fifo_cnt/FifoFull are touched by up to two sources in a single clk (an
	// 8 kHz tick pop and a CPU IO 0x1A push can coincide). Applying each as its
	// own `fifo_cnt <= fifo_cnt +/- 1` NBA loses one update (last-writer-wins),
	// so occupancy drifts. Collapse them into a single push/pop net change.
	// (Guards ensure push only when !full and pop only when !empty, so the
	//  5-bit result never under/overflows; push and pop are never doubled.)
	fifo_cnt   <= fifo_cnt + {4'd0, push_ev} - {4'd0, pop_ev};
	status[11] <= (fifo_cnt + {4'd0, push_ev} - {4'd0, pop_ev}) == 5'd16;   // FifoFull

	// ---- reset (a9.cpp:210-250) ------------------------------------------
	if (reset) begin
		post_code      <= 0;
		control        <= 0;          // [VERIFY] not cleared on warm reset in MAME
		lcd_size_r     <= 16'h7257;   // 480x160 (MAME leaves undefined)
		lcd_control    <= 0;
		int_status     <= 0;
		int_mask       <= 0;
		status         <= 16'hE020;   // Cold|PowerFail|Reset|MainsPresent
		psel_6000      <= 0;
		psel_7000      <= 0;
		psel_8000      <= 0;
		psel_9000      <= 0;
		prot_on        <= 0;
		prot_upper_raw <= 0;
		prot_lower_raw <= 0;
		ab_data        <= 0;
		ab_ddr         <= 0;
		cd_data        <= 0;
		cd_ddr         <= 0;
		control_extra  <= 0;
		rtc            <= host_valid ? host_seconds : 32'd0;
		rtc_was        <= 0;
		rtc_lo         <= 0;
		frc1_count     <= 0;
		frc1_reload    <= 0;
		frc2_count     <= 0;
		frc2_reload    <= 0;
		watchdog_count <= 0;
		buz_toggle     <= 0;
		buzzer         <= 0;
		serial_control <= 0;
		serial_data    <= 0;
		sibo_ch_sel    <= 0;
		door_1         <= 0;
		lowbat_1       <= 0;
		poll_ready     <= 1;
		busy_cnt       <= 0;
		rx_armed       <= 0;
		rx_settle      <= 0;
		fifo_rd        <= 0;
		fifo_wr        <= 0;
		fifo_cnt       <= 0;
		tick_div       <= 0;
		wdog_div       <= 0;
		sec_div        <= 0;
		frc2_1k_div    <= 0;
	end
end

endmodule
