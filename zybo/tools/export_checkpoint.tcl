set_param general.maxThreads 4
lassign $argv dcp out
file mkdir $out
open_checkpoint $dcp
proc row {f args} {
    puts $f "\"[join $args {","}]\""
}
set f [open $out/tiles.csv w]
puts $f tile,x,y
foreach t [get_tiles] {
    row $f $t [get_property GRID_POINT_X $t] [get_property GRID_POINT_Y $t]
}
close $f
set f [open $out/sites.csv w]
puts $f site,type,rpm_x,rpm_y,tile
foreach s [get_sites] {
    row $f $s [get_property SITE_TYPE $s] [get_property RPM_X $s] [get_property RPM_Y $s] [get_tiles -of_objects $s]
}
close $f
set f [open $out/cells.csv w]
puts $f name,ref,loc,bel
foreach c [get_cells -hier -filter {IS_PRIMITIVE && LOC != ""}] {
    row $f $c [get_property REF_NAME $c] [get_property LOC $c] [get_property BEL $c]
}
close $f
set p [get_timing_paths -delay_type max -max_paths 1]
report_property $p
set f [open $out/path.csv w]
puts $f slack,pin,cell,net
set g [open $out/wires.csv w]
puts $g net,pip,tile,src,dst
foreach pin [get_pins -of_objects $p] {
    set n [get_nets -quiet -of_objects $pin]
    row $f [get_property SLACK $p] $pin [get_cells -of_objects $pin] $n
    if {$n eq "" || [get_property DIRECTION $pin] ne "OUT"} continue
    foreach pip [get_pips -quiet -of_objects $n] {
        row $g $n $pip [get_tiles -of_objects $pip] [get_nodes -uphill -of_objects $pip] [get_nodes -downhill -of_objects $pip]
    }
}
close $g
close $f
set f [open $out/nets.csv w]
puts $f net,status,tiles
set start [clock milliseconds]
set count 0
foreach n [get_nets -hierarchical -filter {ROUTE_STATUS == ROUTED}] {
    set nodes [get_nodes -quiet -of_objects $n]
    if {![llength $nodes]} continue
    row $f $n [get_property ROUTE_STATUS $n] [join [get_tiles -quiet -of_objects $nodes] { }]
    incr count
    if {$count==200} {puts "PILOT $count [expr {[clock milliseconds]-$start}] ms"}
}
puts "TOTAL $count [expr {[clock milliseconds]-$start}] ms"
close $f
close_design
