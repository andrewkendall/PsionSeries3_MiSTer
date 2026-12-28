// Lint-only stand-ins for the vendor PLLs and the build date.
`define BUILD_DATE "000000"
module pll(input refclk, input rst, output outclk_0, output outclk_1, output locked);
	assign outclk_0 = refclk; assign outclk_1 = refclk; assign locked = ~rst;
endmodule
module pll_mx(input refclk, input rst, output outclk_0, output outclk_1, output outclk_2, output locked);
	assign outclk_0 = refclk; assign outclk_1 = refclk; assign locked = ~rst;
endmodule
