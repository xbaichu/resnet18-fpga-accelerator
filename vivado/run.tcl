# Chạy từ một thư mục trống: vivado -mode batch -source <kho>/vivado/run.tcl
# Tổng hợp và đi dây lõi tách rời (out-of-context), chưa có chân chip hay bo mạch.
set_param general.maxThreads 6
if {[version -short] ne "2025.2"} {error "Cần Vivado 2025.2"}
set here [file dirname [file normalize [info script]]]
set rtl [file join [file dirname $here] rtl]
set include [file join $rtl include]
set defs {NO_TRACE MAC30_MIXED_NETWORK MAC30_RANK2_REUSE MAC30_STAGE1_QUARTET}
set_property include_dirs [list $include] [current_fileset]
set_property verilog_define $defs [current_fileset]
read_verilog -sv [lsort [glob [file join $rtl *.v] [file join $rtl *.sv]]]
read_xdc [file join $here clock.xdc]
synth_design -flatten_hierarchy none -resource_sharing off -no_lc -mode out_of_context -top r18_dense_top -part xczu7ev-ffvc1156-2-e -include_dirs [list $include] -verilog_define $defs
if {[llength [get_cells -quiet -hier -filter {IS_BLACKBOX == 1}]]} {error "Thiếu module"}
if {[llength [get_clocks -quiet accelerator_clk]]!=1} {error "Thiếu clock"}
report_utilization -file synth_util.rpt
report_timing_summary -file synth_timing.rpt
write_checkpoint synth.dcp
opt_design
place_design -directive AltSpreadLogic_high
phys_opt_design -directive AggressiveExplore
write_checkpoint placed.dcp
route_design -directive NoTimingRelaxation
phys_opt_design -directive AggressiveExplore
report_utilization -file route_util.rpt
report_utilization -hierarchical -file route_hier.rpt
report_timing_summary -report_unconstrained -file route_timing.rpt
report_route_status -file route_status.rpt
report_drc -file route_drc.rpt
report_methodology -file route_methodology.rpt
set_switching_activity -default_toggle_rate 12.5 -default_static_probability 0.5
report_power -file route_power.rpt
write_checkpoint route.dcp
