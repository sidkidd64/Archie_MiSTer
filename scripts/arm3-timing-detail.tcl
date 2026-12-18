# Quartus 17.0.2 TimeQuest post-fit diagnostics. Run from the project root.
# This script only observes the existing timing constraints and fitted netlist;
# it does not add exceptions, alter clocks, or change the compiled bitstream.
load_package sta
project_open -revision Archie_ARM3 Archie_ARM3
create_timing_netlist -model slow
read_sdc
update_timing_netlist
file mkdir output_files
report_clocks -file output_files/arm3-clocks.rpt
report_clock_transfers -setup -file output_files/arm3-clock-transfers.rpt
report_timing -setup -npaths 40 -nworst 1 -detail path_only \
    -file output_files/arm3-worst-setup.rpt
# TimeQuest's top-level summary is not enough to distinguish a slow CPU/CAM
# path from a memory clock crossing. Report both endpoint domains separately.
# Use the same PLL-clock selectors already used by the project's SDC.
set sys_clock [get_clocks {*|pll|pll_inst|altera_pll_i|*[1].*|divclk}]
set mem_clock [get_clocks {*|pll|pll_inst|altera_pll_i|*[0].*|divclk}]
if {[get_collection_size $sys_clock] > 0} {
    report_timing -setup -to_clock $sys_clock -npaths 40 -nworst 1 -detail path_only \
        -file output_files/arm3-clk_sys-setup.rpt
} else {
    puts "WARNING: System PLL clock not found; inspect arm3-clocks.rpt."
}
if {[get_collection_size $mem_clock] > 0} {
    report_timing -setup -to_clock $mem_clock -npaths 40 -nworst 1 -detail path_only \
        -file output_files/arm3-clk_mem-setup.rpt
} else {
    puts "WARNING: SDRAM PLL clock not found; inspect arm3-clocks.rpt."
}
# Separate intra-domain paths from related-clock transfers. Once the ready
# crossing is isolated these reports identify the next genuine bottleneck.
if {[get_collection_size $sys_clock] > 0 && [get_collection_size $mem_clock] > 0} {
    foreach {from_name from_clk to_name to_clk} [list \
        sys $sys_clock sys $sys_clock mem $mem_clock mem $mem_clock \
        sys $sys_clock mem $mem_clock mem $mem_clock sys $sys_clock] {
        report_timing -setup -from_clock $from_clk -to_clock $to_clk \
            -npaths 15 -nworst 1 -detail path_only \
            -file output_files/arm3-${from_name}-to-${to_name}-setup.rpt
    }
}
report_timing -hold -npaths 20 -nworst 1 -detail path_only \
    -file output_files/arm3-worst-hold.rpt
delete_timing_netlist
project_close
