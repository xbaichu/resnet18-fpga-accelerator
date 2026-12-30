# Cross-check on the checkpoint with the original constraints unchanged.
set_param general.maxThreads 4
open_checkpoint route.dcp
set regs [all_registers]
set inputs [get_ports -filter {DIRECTION == IN && NAME != clk}]
foreach delay {min max} {
    set paths [get_timing_paths -delay_type $delay -from $regs -to $regs -max_paths 1]
    set io [get_timing_paths -delay_type $delay -from $inputs -max_paths 1]
    set outs [get_timing_paths -delay_type $delay -to [all_outputs] -max_paths 1]
    set fails [get_timing_paths -delay_type $delay -slack_lesser_than 0 -max_paths 100000 -nworst 1 -quiet]
    set count 0
    foreach f $fails {
        set start [get_property STARTPOINT_PIN $f]
        if {[lsearch -exact $inputs $start] >= 0} {incr count}
    }
    puts "CHECK_PATHS $delay internal=[get_property SLACK $paths] in=[get_property SLACK $io] out=[get_property SLACK $outs] failures=[llength $fails] from_in=$count"
    report_timing -delay_type $delay -from $regs -to $regs -max_paths 5 -file internal.$delay.rpt
    report_timing -delay_type $delay -from $inputs -max_paths 5 -file inputs.$delay.rpt
}
puts "CLOCK_SOURCE [get_property HD.CLK_SRC [get_ports clk]]"
