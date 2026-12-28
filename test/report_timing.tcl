# quartus_sta -t test/report_timing.tcl <project>
# Prints the worst setup and hold paths in every corner, and the SDRAM pins.
set project [lindex $quartus(args) 0]
project_open $project -revision $project
create_timing_netlist
read_sdc
update_timing_netlist

# Psion.sdc finds the capture registers by name: make sure it found the right ones.
if {$project eq "PsionMX"} { set want {0 16 9.042} } else { set want {16 16 13.563} }
set fall_regs [get_registers -nowarn {*|sdram:sdram|*dq_cap[*]}]
set rise_regs [get_registers -nowarn {*|sdram:sdram|dq_in[*]}]
set fall [get_collection_size $fall_regs]
set rise [get_collection_size $rise_regs]
report_clocks -stdout
set period 0
set clocks 0
foreach_in_collection c [get_clocks SDRAM_CLK] { set period [get_clock_info -period $c]; incr clocks }
set first [expr {$fall ? $fall_regs : $rise_regs}]
# Every pin must reach a register of its own, in setup and in hold analysis.
set paths 16
foreach check {-setup -hold} {
    array unset pins; array unset regs
    foreach_in_collection p [get_timing_paths $check -npaths 200 -from [get_ports {SDRAM_DQ[*]}] -to $first] {
        set pins([get_node_info -name [get_path_info -from $p]]) 1
        set regs([get_node_info -name [get_path_info -to $p]]) 1
    }
    set paths [expr {min($paths, [array size pins], [array size regs])}]
}
puts "SDRAM capture: falling $fall, rising $rise, clock $period ns, $paths of 16 pins covered"
if {$fall != [lindex $want 0] || $rise != [lindex $want 1] || abs($period - [lindex $want 2]) > 0.01 || $paths != 16 || $clocks != 1} {
    puts "ERROR: SDRAM capture does not match Psion.sdc (expected $want)"
    exit 2
}
foreach_in_collection corner [get_available_operating_conditions] {
    set_operating_conditions $corner
    update_timing_netlist
    puts "=== [get_operating_conditions_info $corner -display_name]"
    report_timing -setup -npaths 5 -detail summary -stdout
    report_timing -hold  -npaths 3 -detail summary -stdout
    report_timing -setup -npaths 2 -from [get_ports SDRAM_DQ*] -detail summary -stdout
    report_timing -hold  -npaths 2 -from [get_ports SDRAM_DQ*] -detail summary -stdout
    report_timing -setup -npaths 2 -to [get_ports SDRAM_*] -detail summary -stdout
    report_timing -hold  -npaths 2 -to [get_ports SDRAM_*] -detail summary -stdout
}
report_ucp -summary -stdout
delete_timing_netlist
project_close
