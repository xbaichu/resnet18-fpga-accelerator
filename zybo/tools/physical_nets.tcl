set_param general.maxThreads 4
lassign $argv dcp file
open_checkpoint $dcp
set f [open $file w]
puts $f net,node,tiles
set start [clock milliseconds]
set count 0
foreach n [get_nets -hierarchical -filter {ROUTE_STATUS == ROUTED}] {
    set nodes [get_nodes -quiet -of_objects $n]
    if {![llength $nodes]} continue
    # Hierarchical segments share routing resources. A node belongs to only one physical net.
    set key [lindex [lsort $nodes] 0]
    if {[info exists seen($key)]} continue
    set seen($key) 1
    puts $f "\"$n\",\"$key\",\"[join [get_tiles -quiet -of_objects $nodes] { }]\""
    incr count
    if {$count==200} {puts "PILOT $count [expr {[clock milliseconds]-$start}] ms"}
}
close $f
puts "TOTAL $count [expr {[clock milliseconds]-$start}] ms"
close_design
