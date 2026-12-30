# Place again from the synthesis checkpoint with the same period and I/O delays.
if {[llength $argv] != 1} {error "Cần đường dẫn đến synth.dcp"}
set_param general.maxThreads 4
open_checkpoint [lindex $argv 0]
source [file join [file dirname [info script]] boundary.tcl]
pin_boundary
opt_design
place_design
route_design
report_route_status -file route.status.rpt
report_drc -file route.drc.rpt
report_utilization -file route.util.rpt
report_utilization -hierarchical -file route.hier.rpt
report_timing_summary -delay_type min_max -max_paths 8 -file route.time.rpt
check_timing -verbose -file route.check.rpt
write_checkpoint -force route.dcp
puts "ZYBO_COMPLETE [pwd] route"
