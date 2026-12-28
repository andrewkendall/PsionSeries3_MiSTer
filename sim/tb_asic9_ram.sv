`timescale 1ns/1ps
// Vector checks for MAME psion_asic9_device::configure_ram geometry.  These
// cover both actual device sizes, one/two-device fittings, every programmed
// A9WControl device type, missing banks and the deliberate DRAM aliases used
// by EPOC's memory probe.
module tb_asic9_ram;
	reg clk = 0;
	always #5 clk = ~clk;

	reg reset = 1;
	reg [1:0] fitted_ram = 1;
	reg mx_ram_geometry = 0;
	reg [15:0] io_addr = 0;
	reg [7:0] io_din = 0;
	reg io_rden = 0, io_wren = 0;
	wire [7:0] io_dout;
	reg [19:0] cpu_la = 0;
	wire [23:0] cpu_pa;
	wire cpu_isrom, cpu_ram_hit;
	wire [20:0] cpu_ram_off;
	integer tests = 0, fails = 0;

	psion_asic9 dut (
		.clk(clk), .reset(reset), .ce_32k(1'b0), .ce_frc(1'b0), .ce_snd(1'b0),
		.fitted_ram(fitted_ram), .mx_ram_geometry(mx_ram_geometry), .busy_clks(9'd115), .paused(1'b0),
		.host_seconds(32'd0), .host_valid(1'b0),
		.io_addr(io_addr), .io_din(io_din), .io_rden(io_rden), .io_wren(io_wren),
		.io_second(1'b0), .io_dout(io_dout), .cpu_la(cpu_la), .cpu_pa(cpu_pa), .cpu_isrom(cpu_isrom), .cpu_rom_hit(),
		.cpu_ram_hit(cpu_ram_hit), .cpu_ram_off(cpu_ram_off),
		.cpu_wr_allowed(), .cpu_wr_stb(1'b0), .irq(), .irq_vector(), .nmi(),
		.poll_ready(), .kbd_col_sel(), .kbd_row_in(11'd0), .kbd_on_key(1'b0),
		.mains_present(1'b1), .low_battery(1'b0), .lcd_enable(), .lcd_size(),
		.grey_zero_mode(), .snd_pcm(), .snd_pcm_valid(), .buzzer(), .portcd(),
		.sibo_frame(), .sibo_ftype(), .sibo_tx_stb(), .sibo_rx_stb(),
		.sibo_rx_data(8'd0), .sibo_rx_busy(1'b0), .sibo_wait(), .sibo_ch_sel(), .sibo_slave_int(1'b0),
		.eint1(1'b0), .eint2(1'b0),
		.door_nmi_in(1'b0), .door_switch(1'b0), .post_code()
	);

	task automatic write8(input [15:0] a, input [7:0] d);
		begin
			@(negedge clk); io_addr = a; io_din = d; io_wren = 1;
			@(negedge clk); io_wren = 0;
		end
	endtask

	task automatic check(input [1:0] fit, input [1:0] dtype,
	                     input [23:0] pa, input want_hit, input [20:0] want_off);
		begin
			fitted_ram = fit;
			write8(16'h0002, {3'd0, dtype, 3'd0});
			write8(16'h0028, pa[23:16]);
			cpu_la = {4'h6, pa[15:0]};
			#1; tests = tests + 1;
			if (cpu_pa !== pa || cpu_isrom !== 1'b0 || cpu_ram_hit !== want_hit ||
			    (want_hit && cpu_ram_off !== want_off)) begin
				$display("FAIL fit=%0d dt=%0d pa=%06x got pa=%06x hit=%b off=%06x want hit=%b off=%06x",
					fit, dtype, pa, cpu_pa, cpu_ram_hit, cpu_ram_off, want_hit, want_off);
				fails = fails + 1;
			end
		end
	endtask

	initial begin
		repeat (4) @(negedge clk); reset = 0;

		// 512KB = two 256KB devices.
		check(1, 0, 24'h000123, 1, 21'h000123);
		check(1, 0, 24'h010123, 1, 21'h040123);
		check(1, 0, 24'h020123, 0, 21'h000000);
		check(1, 0, 24'h040123, 1, 21'h000123);
		check(1, 1, 24'h040123, 1, 21'h040123);
		check(1, 1, 24'h080123, 0, 21'h000000);
		check(1, 2, 24'h040123, 1, 21'h000123);
		check(1, 2, 24'h100123, 1, 21'h040123);
		check(1, 3, 24'h100123, 1, 21'h000123);
		check(1, 3, 24'h400123, 1, 21'h040123);

		// 2MB = two 1MB devices.
		check(3, 0, 24'h010123, 1, 21'h100123);
		check(3, 0, 24'h020123, 0, 21'h000000);
		check(3, 1, 24'h040123, 1, 21'h100123);
		check(3, 1, 24'h080123, 0, 21'h000000);
		check(3, 2, 24'h100123, 1, 21'h100123);
		check(3, 2, 24'h200123, 0, 21'h000000);
		check(3, 3, 24'h100123, 1, 21'h000123);
		check(3, 3, 24'h400123, 1, 21'h100123);

		// One-device fittings expose no bank 1.
		check(0, 1, 24'h040123, 0, 21'h000000); // 256KB
		check(2, 2, 24'h100123, 0, 21'h000000); // 1MB

		// ASIC9MX shifts the programmed device table by one step.  Its 2MB
		// fitting is still two physical 1MB devices, selected at a 1MB stride
		// when EPOC programs type 1.
		mx_ram_geometry = 1;
		check(3, 1, 24'h000123, 1, 21'h000123);
		check(3, 1, 24'h100123, 1, 21'h100123);
		check(3, 1, 24'h200123, 0, 21'h000000);
		check(3, 0, 24'h040123, 1, 21'h100123);
		check(3, 3, 24'hF00123, 1, 21'h000123);

		$display("asic9_ram: %0d vectors, %0d failures", tests, fails);
		if (fails) $fatal(1, "ASIC9 RAM geometry failed");
		$finish;
	end
endmodule
