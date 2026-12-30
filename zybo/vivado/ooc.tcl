# Use a separate result directory for each run.
if {[llength $argv] != 7} {
    error "ooc.tcl top part P depth period_ns synth|route out"
}
lassign $argv top part p depth period mode out
file mkdir $out
set_param general.maxThreads 4
if {$mode ni {synth route}} {error "Chọn synth hoặc route"}
if {$p ni {16 32} || $depth ni {1728 2304}} {error "Sai cấu hình"}
puts "ZYBO version=[version -short] top=$top part=$part p=$p depth=$depth period=$period"
set xdc [open $out/clock.xdc w]
if {$top eq "zybo_ps_ooc"} {
    read_verilog -sv [file join [file dirname [info script]] zybo_ps_ooc.sv]
    puts $xdc [format {create_clock -period %s -name core_clk [get_pins {ps/FCLKCLK[0]}]} $period]
} else {
    puts $xdc [format {create_clock -period %s -name core_clk [get_ports clk]} $period]
    if {$top ne "zybo_tile"} {
        puts $xdc {set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports clk]}
    }
    puts $xdc {set_input_delay 1.0 -clock core_clk [get_ports -filter {DIRECTION == IN && NAME != clk}]}
    puts $xdc {set_output_delay 1.0 -clock core_clk [all_outputs]}
}
close $xdc
set rtl [file normalize [file join [file dirname [info script]] .. rtl]]
read_verilog -sv [lsort [glob $rtl/*.sv]]
read_xdc $out/clock.xdc
synth_design -top $top -part $part -mode out_of_context -generic P=$p -generic DEPTH=$depth
proc reports {out stage} {
    report_utilization -file $out/$stage.util.rpt
    report_utilization -hierarchical -file $out/$stage.hier.rpt
    report_timing_summary -delay_type min_max -max_paths 8 -file $out/$stage.time.rpt
    check_timing -verbose -file $out/$stage.check.rpt
    if {[llength [get_cells -quiet ps]]} {
        foreach delay {max min} {
            report_timing -delay_type $delay -from [get_cells ps] -max_paths 5 -file $out/$stage.from_ps.$delay.rpt
            report_timing -delay_type $delay -to [get_cells ps] -max_paths 5 -file $out/$stage.to_ps.$delay.rpt
        }
    }
    write_checkpoint -force $out/$stage.dcp
    set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
    set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
    puts "ZYBO_TIMING stage=$stage wns=$setup whs=$hold"
}
reports $out synth
if {$mode eq "route"} {
    opt_design
    place_design
    route_design
    report_route_status -file $out/route.status.rpt
    report_drc -file $out/route.drc.rpt
    reports $out route
}
puts "ZYBO_COMPLETE $out $mode"
