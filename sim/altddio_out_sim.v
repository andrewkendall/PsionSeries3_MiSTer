// Simulation stub for the Altera ALTDDIO_OUT megafunction (only what
// rtl/sdram.sv uses: free-running DDR output forwarding a clock copy).
// datain_h is emitted after the rising edge, datain_l after the falling edge -
// with h=0 / l=1 the output is the inverted clock, as on hardware.
module altddio_out
#(
	parameter extend_oe_disable       = "OFF",
	parameter intended_device_family  = "Cyclone V",
	parameter invert_output           = "OFF",
	parameter lpm_hint                = "UNUSED",
	parameter lpm_type                = "altddio_out",
	parameter oe_reg                  = "UNREGISTERED",
	parameter power_up_high           = "OFF",
	parameter width                   = 1
)
(
	input  [width-1:0] datain_h,
	input  [width-1:0] datain_l,
	input              outclock,
	input              aclr,
	input              aset,
	input              oe,
	input              outclocken,
	input              sclr,
	input              sset,
	output reg [width-1:0] dataout
);

always @(posedge outclock) if (outclocken) dataout <= datain_h;
always @(negedge outclock) if (outclocken) dataout <= datain_l;

endmodule
