`timescale 1ns/1ps
// Door pulse on machine reset and pack change, and the ASIC5 reset by a NULL frame.
module tb_ssd_door;
reg clk = 0, reset = 1, mount_stb = 0;
reg sel = 0, tx = 0, rx = 0; reg [23:0] size = 24'h020000;
reg [7:0] frame = 0; reg [1:0] ftype = 0;
wire door; wire [7:0] rx_data; wire [23:0] mem_addr; wire mem_rd, mem_wr;

always #5 clk = ~clk;

psion_ssd #(.DOOR_CLKS(8)) dut (
	.clk(clk), .reset(reset),
	.sel(sel), .frame(frame), .ftype(ftype), .tx_stb(tx), .rx_stb(rx),
	.rx_data(rx_data), .mem_addr(mem_addr), .mem_rd(mem_rd), .mem_wr(mem_wr), .mem_din(),
	.mem_q(8'd0), .mem_valid(1'b0),
	.mount_stb(mount_stb), .img_size(size), .img_protect(1'b0), .door(door)
);

task expect_door(input value, input [127:0] where);
	if (door !== value) $fatal(1, "%0s: door=%b, expected %b", where, door, value);
endtask
task send(input [1:0] t, input [7:0] d, input r);
	begin
		@(negedge clk); sel = 1; ftype = t; frame = d; tx = 1; rx = r;
		@(negedge clk); tx = 0; rx = 0;
	end
endtask
task expect_rx(input [7:0] want, input [127:0] where);
	if (rx_data !== want) $fatal(1, "%0s: rx=%h, expected %h", where, rx_data, want);
endtask

initial begin
	repeat (3) @(posedge clk);
	#1 expect_door(0, "during reset");
	reset = 0;
	@(posedge clk); #1 expect_door(1, "after reset release");
	repeat (7) @(posedge clk); #1 expect_door(1, "last reset cycle");
	@(posedge clk); #1 expect_door(0, "after reset pulse");
	mount_stb = 1; @(posedge clk); #1 mount_stb = 0;
	expect_door(1, "after mount");
	repeat (7) @(posedge clk); #1 expect_door(1, "last mount cycle");
	@(posedge clk); #1 expect_door(0, "after mount pulse");

	send(2'd1, 8'h82, 0); send(2'd2, 8'h02, 0);    // port B mode = latch
	send(2'd1, 8'h81, 0); send(2'd2, 8'h5A, 0);    // latch 5A
	send(2'd1, 8'hC1, 1); expect_rx(8'h5A, "port B latch");
	send(2'd0, 8'h00, 0);                          // NULL
	send(2'd1, 8'hC0, 1);                          // the pack's own address latch stays
	if (mem_addr[7:0] !== 8'h5A) $fatal(1, "address after NULL: %h", mem_addr);
	send(2'd1, 8'h82, 0); send(2'd2, 8'h02, 0);
	send(2'd1, 8'hC1, 1); expect_rx(8'h00, "latch after NULL");
	send(2'd1, 8'h42, 1); expect_rx(8'h03, "pack id");
	// Eject: the empty slot reads zero at once, and so does a late read
	size = 0; mount_stb = 1; @(posedge clk); #1 mount_stb = 0;
	@(posedge clk); #1 expect_rx(8'h00, "empty slot");
	send(2'd1, 8'h42, 1); expect_rx(8'h00, "id of an empty slot");
	size = 24'h020000; mount_stb = 1; @(posedge clk); #1 mount_stb = 0;
	@(posedge clk); #1 expect_rx(8'h00, "nothing left over from the last pack");
	send(2'd1, 8'h42, 1); expect_rx(8'h03, "new pack id");
	// A 128K pack is one chip: selecting another reaches nothing, not old data
	send(2'd1, 8'h93, 0); send(2'd2, 8'h00, 0); send(2'd2, 8'h40, 0);
	send(2'd1, 8'hC0, 1); if (mem_rd) $fatal(1, "read of an absent chip"); #1 expect_rx(8'h00, "absent chip");
	send(2'd1, 8'h80, 0); send(2'd2, 8'h55, 0); if (mem_wr) $fatal(1, "write to an absent chip");
	send(2'd1, 8'h93, 0); send(2'd2, 8'h01, 0); send(2'd2, 8'h01, 0);
	send(2'd1, 8'hC0, 1); if (!mem_rd || mem_addr != 24'h010100) $fatal(1, "read of the fitted chip %h", mem_addr);
	$display("ssd door and null frame: PASS");
	$finish(0);
end
endmodule
