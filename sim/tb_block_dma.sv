`timescale 1ns/1ps
// psion_block_dma against a model of MiSTer's block service, the back-pressured
// SDRAM byte port and the machine's own pack writes. Every rule in the module
// header has a case here. Run with: sim/build.sh dma
module tb_block_dma #(parameter integer RAM_BLOCKS = 4096, parameter bit PACKS = 0);
	reg clk = 0, reset = 0;
	always #5 clk = ~clk;

	localparam QUIET = 3000;
	localparam [22:0] A128 = 23'h020000;

	reg  [2:0] img_mounted = 0;
	reg        img_readonly = 0;
	reg [63:0] img_size = 0;
	reg        ram_enable = 0, host_busy = 0, rom_start = 0, flush_now = 0;
	wire [31:0] sd_lba;
	wire [2:0] sd_rd, sd_wr;
	reg  [2:0] sd_ack = 0;
	reg  [8:0] sd_buff_addr = 0;
	reg  [7:0] sd_buff_dout = 0;
	wire [7:0] sd_buff_din;
	reg        sd_buff_wr = 0;
	reg        save_trig = 0;
	reg  [1:0] fitted_ram = 1;
	wire       mem_writing, mem_we, pack_rd;
	wire [1:0] mem_target;
	wire [22:0] mem_addr;
	wire [7:0] mem_wdata;
	reg        mem_wait = 0;
	reg        packA_wr = 0, packB_wr = 0;
	reg [22:0] packA_addr = 0, packB_addr = 0;
	reg  [7:0] pack_wdata = 0;
	wire [23:0] packA_size, packB_size;
	wire packA_protect, packB_protect, packA_change, packB_change;
	wire loading, saving, busy;
	reg  [7:0] ram_q = 0, pack_q = 0;
	reg        ram_q_wait = 1, pack_q_valid = 0;

	// memories behind SDRAM, and the image files behind the HPS
	reg [7:0] ram [0:2097151];
	reg [7:0] pa  [0:1048575];
	reg [7:0] pb  [0:1048575];
	reg [7:0] f0  [0:2097151];
	reg [7:0] f1  [0:1048575];
	reg [7:0] f2  [0:1048575];
	integer writes [0:2];           // blocks the HPS has written per drive
	integer fails = 0, checks = 0, changesA = 0, changesB = 0;
	reg hps_on = 1;                 // 0 = HPS not polling

	psion_block_dma #(.QUIET_CLKS(QUIET), .RAM_BLOCKS(RAM_BLOCKS)) dut (.*);

	task automatic check(input ok, input string what);
		checks++;
		if (!ok) begin fails++; $display("FAIL %0t: %s", $time, what); end
	endtask

	always @(posedge clk) begin
		if (packA_change) changesA++;
		if (packB_change) changesB++;
		host_1 <= {host_1[1:0], host_busy};
		// a byte already under way is finished, no other is started
		if (mem_we && host_busy && host_1 == 3'b111) check(0, "byte written during a host download");
	end

	// download port: accept, then hold wait for a few clocks
	reg [2:0] wcnt = 0;
	reg [2:0] host_1 = 0;
	always @(posedge clk) begin
		if (mem_we) begin
			case (mem_target)
				2'd3: ram[mem_addr[20:0]] <= mem_wdata;
				2'd1: pa[mem_addr[19:0]]  <= mem_wdata;
				2'd2: pb[mem_addr[19:0]]  <= mem_wdata;
				default: check(0, "write to the ROM region");
			endcase
			mem_wait <= 1; wcnt <= 2;
		end
		else if (wcnt != 0) wcnt <= wcnt - 1'd1;
		else mem_wait <= 0;
	end

	// battery RAM read port (address-tagged, like psion_save_port)
	reg [20:0] rtag; reg rval = 0; reg [1:0] rdly = 0;
	always @(posedge clk) begin
		if (!saving) begin rval <= 0; rdly <= 0; end
		else if (rdly != 0) begin rdly <= rdly - 1'd1; if (rdly == 1) begin ram_q <= ram[rtag]; rval <= 1; end end
		else if (!rval || rtag != mem_addr[20:0]) begin rtag <= mem_addr[20:0]; rval <= 0; rdly <= 2; end
	end
	always @(*) ram_q_wait = !(saving && rval && rtag == mem_addr[20:0]);

	// pack backup read: valid stays high from the last read for two more clocks
	reg [1:0] pdly = 0; reg pk1 = 0; reg [22:0] pkadr;
	always @(posedge clk) begin
		pk1 <= pack_rd;
		if (pk1) begin pack_q_valid <= 0; pkadr <= mem_addr; pdly <= 3; end
		else if (pdly != 0) begin
			pdly <= pdly - 1'd1;
			if (pdly == 1) begin pack_q <= (mem_target == 1) ? pa[pkadr[19:0]] : pb[pkadr[19:0]]; pack_q_valid <= 1; end
		end
		if (packA_wr) pa[packA_addr[19:0]] <= pack_wdata;
		if (packB_wr) pb[packB_addr[19:0]] <= pack_wdata;
	end

	// HPS: one request at a time, whole block
	integer d, i, base;
	always begin
		@(negedge clk);
		if (hps_on) for (d = 0; d < 3; d++) begin
			base = sd_lba * 512;
			if (sd_rd[d]) begin
				sd_ack[d] = 1;
				for (i = 0; i < 512; i++) begin
					sd_buff_addr = i[8:0];
					sd_buff_dout = d == 0 ? f0[base+i] : d == 1 ? f1[base+i] : f2[base+i];
					sd_buff_wr = 1; @(negedge clk);
				end
				sd_buff_wr = 0; sd_ack = 0; @(negedge clk);
			end
			else if (sd_wr[d]) begin
				sd_ack[d] = 1;
				for (i = 0; i < 512; i++) begin
					sd_buff_addr = i[8:0]; @(posedge clk); @(negedge clk);
					if (d == 0) f0[base+i] = sd_buff_din;
					else if (d == 1) f1[base+i] = sd_buff_din;
					else f2[base+i] = sd_buff_din;
				end
				writes[d]++;
				sd_ack = 0; @(negedge clk);
			end
		end
	end

	task automatic mount(input integer drive, input [63:0] size, input ro);
		@(negedge clk); img_size = size; img_readonly = ro;
		img_mounted = 3'd1 << drive;
		repeat (20) @(negedge clk);    // MiSTer holds this for a whole SPI frame
		img_mounted = 0;
	endtask
	task automatic idle();
		repeat (8) @(negedge clk);
		while (dut.state != 0 || dut.pend != 0 || dut.save_pend) @(negedge clk);
		repeat (4) @(negedge clk);
	endtask
	task automatic settle_packs();
		while (busy) @(negedge clk);
		repeat (4) @(negedge clk);
	endtask
	task automatic poke(input integer pack, input [22:0] a, input [7:0] v);
		@(negedge clk); pack_wdata = v;
		if (pack == 1) begin packA_addr = a; packA_wr = 1; end
		else begin packB_addr = a; packB_wr = 1; end
		@(negedge clk); packA_wr = 0; packB_wr = 0;
	endtask

	function automatic [7:0] pat(input integer a, input integer k);
		pat = 8'((a * 13) ^ (a >> 5) ^ (a >> 11) ^ (k * 37));
	endfunction

	integer k, bad, w;
	initial begin
		for (k = 0; k < 3; k++) writes[k] = 0;
		for (k = 0; k < 2097152; k++) begin ram[k] = 8'hEE; f0[k] = pat(k, 1); end
		for (k = 0; k < 1048576; k++) begin pa[k] = 8'hEE; pb[k] = 8'hEE; f1[k] = pat(k, 2); f2[k] = pat(k, 3); end
		f2[0] = 8'hA5; f2[1] = 8'hF1;
		repeat (8) @(negedge clk);

		if (!PACKS) begin
		// A mount that arrives before the ROM waits, then restores all 2MB.
		fitted_ram = 3; mount(0, 2097152, 0);
		repeat (200) @(negedge clk);
		check(sd_rd == 0 && loading, "restore waits for the ROM, machine held");
		save_trig = 1; @(negedge clk); save_trig = 0; repeat (4) @(negedge clk);
		check(!dut.save_pend, "nothing to save before the restore");
		ram_enable = 1;
		idle();
		bad = 0; for (k = 0; k < 2097152; k++) if (ram[k] !== pat(k, 1)) bad++;
		check(bad == 0 && !loading, "2MB restore is exact");

		// Save: all of it, byte exact.
		for (k = 0; k < 2097152; k++) ram[k] = pat(k, 4);
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0;
		idle();
		bad = 0; for (k = 0; k < 2097152; k++) if (f0[k] !== pat(k, 4)) bad++;
		check(bad == 0 && writes[0] == 4096, "2MB save is exact");

		// No save file: RAM from the last machine must not survive.
		fitted_ram = 1; mount(0, 0, 0); idle();
		bad = 0; for (k = 0; k < 2097152; k++) if (ram[k] !== 8'h00) bad++;
		check(bad == 0, "all RAM cleared when the ROM has no save, whatever is fitted");

		// A save smaller than the fitted RAM: the rest is cleared.
		for (k = 0; k < 524288; k++) ram[k] = 8'hEE;
		mount(0, 262144, 0); idle();
		bad = 0; for (k = 0; k < 524288; k++) if (ram[k] !== (k < 262144 ? pat(k, 4) : 8'h00)) bad++;
		check(bad == 0, "short save restored and the rest cleared");

		// A save that is not whole blocks, or too long, is not ours.
		w = writes[0];
		mount(0, 100, 0); idle(); check(ram[0] === 8'h00, "100-byte save not used");
		mount(0, 64'h200200, 0); idle(); check(ram[0] === 8'h00, "oversized save not used");
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0; idle();
		check(writes[0] == w, "a file that is not ours is not written");

		// A larger save than the fitted RAM: restored, and only our part saved.
		mount(0, 2097152, 0); idle(); check(ram[1048576] === pat(1048576, 4), "larger save restored");
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0; idle();
		check(writes[0] == w + 1024, "save covers the fitted RAM");

		// The order MiSTer uses: download starts, ROM data, save mounted, download ends.
		// The last machine's save must not be loaded or written in between.
		w = writes[0];
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0;
		repeat (3000) @(negedge clk);
		ram_enable = 0; rom_start = 1; host_busy = 1;
		repeat (3000) @(negedge clk);
		check(loading && writes[0] <= w + 1 && dut.state == 0, "ROM download abandons the old save");
		w = writes[0]; save_trig = 1; @(negedge clk); save_trig = 0;
		mount(0, 1024, 0);
		rom_start = 0; host_busy = 0; repeat (20) @(negedge clk); ram_enable = 1; idle();
		check(ram[1023] === pat(1023, 4) && ram[1024] === 8'h00 && writes[0] == w && !loading, "new save restored once");
		// ... and the same with no save at all, on a card where MiSTer mounts nothing
		ram_enable = 0; rom_start = 1; repeat (20) @(negedge clk);
		rom_start = 0; repeat (20) @(negedge clk); ram_enable = 1; idle();
		check(ram[0] === 8'h00 && ram[1023] === 8'h00, "RAM cleared for a ROM with no save mount");
		save_trig = 1; @(negedge clk); save_trig = 0; idle();
		check(writes[0] == w, "no file, no save");

		// Read-only save: never written.
		w = writes[0]; mount(0, 524288, 1); idle();
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0; idle();
		check(writes[0] == w, "read-only save is not written");

		end
		else begin                  // RAM_BLOCKS covers the 512K fitted here
		mount(0, 0, 0); ram_enable = 1; idle();
		// Mount RAM pack A: removed at once, inserted when complete.
		changesA = 0; mount(1, A128, 0);
		check(changesA == 1 && packA_size == 0, "pack removed while loading");
		idle();
		bad = 0; for (k = 0; k < A128; k++) if (pa[k] !== pat(k, 2)) bad++;
		check(bad == 0, "pack A load is exact");
		// The same load with downloads arriving at any moment.
		for (k = 0; k < A128; k++) pa[k] = 8'hEE;
		changesA = 0; mount(1, A128, 0);
		for (k = 0; k < 400; k++) begin
			host_busy = 1; repeat (1 + k % 37) @(negedge clk);
			host_busy = 0; repeat (1 + (k * 7) % 91) @(negedge clk);
		end
		idle();
		bad = 0; for (k = 0; k < A128; k++) if (pa[k] !== pat(k, 2)) bad++;
		check(bad == 0, "pack load pauses for downloads and stays exact");
		check(changesA == 2 && packA_size == A128 && !packA_protect, "RAM pack inserted writable");
		// Flash pack B: header recognised.
		mount(2, 262144, 0); idle();
		check(packB_size == 262144 && packB_protect, "Flash pack is protected");
		// Read-only image: also protected.
		f2[0] = 0; mount(2, 262144, 1); idle();
		check(packB_size == 262144 && packB_protect, "read-only image is protected");
		mount(2, 262144, 0); idle();
		check(!packB_protect, "same image writable again");
		check(writes[1] == 0 && writes[2] == 0, "loading writes nothing");

		// Changed blocks, and only those, are written back after a quiet spell.
		poke(1, 23'h000005, 8'h11); poke(1, 23'h0003FF, 8'h22);
		poke(1, 23'h01FFFF, 8'h33); poke(2, 23'h012345, 8'h44);
		check(busy, "busy while blocks are waiting");
		repeat (QUIET / 2) @(negedge clk);
		check(writes[1] == 0, "waits for the machine to finish writing");
		settle_packs();
		check(writes[1] == 3 && writes[2] == 1, "only changed blocks are written");
		bad = 0; for (k = 0; k < A128; k++) if (f1[k] !== pa[k]) bad++;
		for (k = 0; k < 262144; k++) if (f2[k] !== pb[k]) bad++;
		check(bad == 0, "images match the packs");

		// The OSD opens: written at once.
		flush_now = 1; poke(1, 23'h000605, 8'h12); 
		while (dut.state == 0) @(negedge clk);
		w = 32'(dut.quiet); settle_packs();
		check(f1[32'h605] === 8'h12 && w > QUIET - 10, "open OSD flushes without waiting");
		flush_now = 0; repeat (QUIET) @(negedge clk);

		// Writes to a protected or absent pack change nothing.
		w = writes[2]; mount(2, 262144, 1); idle(); poke(2, 23'h000005, 8'h13);
		check(!busy, "protected pack cannot become dirty");
		mount(2, 0, 0); idle(); poke(2, 23'h000005, 8'h13);
		check(!busy, "absent pack cannot become dirty");
		mount(2, 262144, 0); poke(2, 23'h000005, 8'h13); idle(); settle_packs();
		check(writes[2] == w, "nor can one that is still loading");

		// A write into a block while that block is being copied out.
		poke(1, 23'h000805, 8'h55);
		while (!(dut.state == 14 && dut.ba == 300)) @(negedge clk);
		poke(1, 23'h000805, 8'h66);
		settle_packs();
		check(f1[32'h805] === 8'h66, "write during write-back is not lost");
		// ... and on the exact clock its flag is being cleared.
		poke(1, 23'h000A05, 8'h77);
		while (dut.state != dut.S_FL_CLR) @(negedge clk);
		pack_wdata = 8'h78; packA_addr = 23'h000A05; packA_wr = 1;
		@(negedge clk); packA_wr = 0;
		settle_packs();
		check(f1[32'hA05] === 8'h78, "write on the flag-clear clock is not lost");
		// ... and into another block on that clock: its own flag must be set.
		poke(1, 23'h000A05, 8'h79);
		while (dut.state != dut.S_FL_CLR) @(negedge clk);
		pack_wdata = 8'h7A; packA_addr = 23'h000405; packA_wr = 1;
		@(negedge clk); packA_wr = 0;
		settle_packs();
		check(f1[32'hA05] === 8'h79 && f1[32'h405] === 8'h7A, "write to another block on the flag-clear clock");

		// Changing pack during write-back: nothing reaches the new file.
		for (k = 0; k < 8; k++) poke(1, 23'(k * 512), 8'h99);
		while (dut.state != 5'd15) @(negedge clk);
		hps_on = 0;
		while (sd_wr == 0) @(negedge clk);
		for (k = 0; k < 1048576; k++) f1[k] = pat(k, 5);
		w = writes[1]; mount(1, 65536, 0); hps_on = 1; settle_packs();
		bad = 0; for (k = 0; k < 65536; k++) if (f1[k] !== pat(k, 5) || pa[k] !== pat(k, 5)) bad++;
		check(bad == 0 && writes[1] == w && packA_size == 65536, "old pack's blocks do not reach the new file");

		// Same for the battery RAM.
		mount(0, 524288, 0); idle(); while (!dut.ram_ready) @(negedge clk);
		@(negedge clk); save_trig = 1; @(negedge clk); save_trig = 0;
		while (sd_lba != 10) @(negedge clk);
		hps_on = 0; while (sd_wr == 0) @(negedge clk);
		for (k = 0; k < 524288; k++) f0[k] = pat(k, 6);
		w = writes[0]; mount(0, 524288, 0); hps_on = 1; idle();
		bad = 0; for (k = 0; k < 524288; k++) if (f0[k] !== pat(k, 6) || ram[k] !== pat(k, 6)) bad++;
		check(bad == 0 && writes[0] == w && !saving, "old machine's save does not reach the new file");

		// Eject, and sizes no pack can have.
		mount(1, 0, 0); idle(); check(packA_size == 0, "eject");
		mount(1, 100000, 0); idle(); check(packA_size == 0, "odd size refused");
		mount(1, 32768, 0); idle(); check(packA_size == 0, "32K refused");
		mount(1, 64'h1000000, 0); idle(); check(packA_size == 0, "16M refused");
		mount(1, 64'h100020000, 0); idle(); check(packA_size == 0, "4G+128K refused");

		// A ROM download owns the port: a clear must wait for it.
		host_busy = 1; mount(0, 0, 0); repeat (500) @(negedge clk);
		check(!mem_writing && loading, "clear waits for the download, machine held");
		host_busy = 0; idle(); check(ram[0] === 0 && !loading, "clear runs afterwards");

		// The memory is lost: every image has to be mounted again.
		mount(1, A128, 0); mount(0, 524288, 0); idle(); poke(1, 23'h000005, 8'h14);
		w = writes[1]; reset = 1; repeat (4) @(negedge clk); reset = 0;
		save_trig = 1; @(negedge clk); save_trig = 0; repeat (2 * QUIET) @(negedge clk);
		check(packA_size == 0 && loading && !busy && writes[1] == w, "reset forgets all images");

		end
		$display("block_dma %s: %0d checks, %0d failures", PACKS ? "packs" : "ram", checks, fails);
		if (fails != 0) $fatal(1, "block DMA failed");
		$finish;
	end
	initial begin #6000000000; $fatal(1, "timeout"); end
endmodule
