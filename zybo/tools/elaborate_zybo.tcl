set_param general.maxThreads 4
lassign $argv rtl top
create_project -in_memory -part xc7z010clg400-1
read_verilog -sv [glob $rtl/*.sv]
set args {}
if {$top eq "zybo_core"} {set args {-generic P=32 -generic DEPTH=2304}}
synth_design -rtl -top $top {*}$args
set f [open $top.csv w]
puts $f cell,ref,pin,dir,net
foreach c [get_cells] {
    set ref [get_property REF_NAME $c]
    foreach p [get_pins -quiet -of_objects $c] {
        puts $f "\"$c\",\"$ref\",\"[get_property REF_PIN_NAME $p]\",[get_property DIRECTION $p],\"[get_nets -quiet -of_objects $p]\""
    }
}
foreach p [get_ports] {
    puts $f "TOP,$top,\"$p\",[get_property DIRECTION $p],\"[get_nets -quiet -of_objects $p]\""
}
close $f
