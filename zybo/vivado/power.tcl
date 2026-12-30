# Run each network separately so that activity assignments do not affect each other.
set_param general.maxThreads 4
set net [lindex $argv 0]
set base activity/$net
open_checkpoint build/hw/project/zybo.runs/impl_1/system_wrapper_routed.dcp
set core [get_cells system_i/cnn/inst/core]
if {[llength $core] != 1} {error "Thiếu lõi"}
set nodes [get_nets -hier -filter {NAME =~ system_i/cnn/inst/core/* && TYPE == SIGNAL}]
puts "CORE_NETS [llength $nodes]"
set fd [open $base.nets w]
foreach n $nodes {puts $fd $n}
close $fd
read_saif -strip_path tb -out_file $base.match.rpt $base.saif
report_power -verbose -file $base.power.rpt
report_switching_activity -file $base.activity.rpt $nodes
puts "POWER_OK $net"
