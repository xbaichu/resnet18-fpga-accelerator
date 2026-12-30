foreach name {sum_enable_reg sum_first_reg} {
    set copies [get_cells -hier -filter "NAME =~ */*$name* && REF_NAME =~ FD*"]
    puts "ZYBO_REG $name [llength $copies]"
    if {[llength $copies] < 32} {error "Thiếu bản sao $name"}
}
# Write the bitstream only if every check after routing passes.
report_utilization -file $out/route.util.rpt
report_utilization -hierarchical -file $out/route.hier.rpt
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 8 -file $out/route.time.rpt
report_clocks -file $out/route.clocks.rpt
check_timing -verbose -file $out/route.check.rpt
report_route_status -file $out/route.status.rpt
report_drc -file $out/route.drc.rpt
set bad [get_drc_violations -quiet -filter {SEVERITY == "Critical Warning" || SEVERITY == "Error"}]
if {[llength $bad]} {error "DRC $bad"}
set wns [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set whs [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
puts "ZYBO_TIMING wns=$wns whs=$whs"
if {$wns < 0 || $whs < 0} {error "Không đạt timing"}
proc contents {path} {
    set f [open $path]
    set data [read $f]
    close $f
    return $data
}
set route [contents $out/route.status.rpt]
if {![regexp -nocase {nets with routing errors[^\n0-9]*0[ :\n]} $route]} {error "Kiểm tra route.status.rpt"}
set timing [contents $out/route.check.rpt]
foreach key {no_clock unconstrained_internal_endpoints} {
    if {![regexp "$key +\\(0\\)" $timing]} {error "Kiểm tra $key trong route.check.rpt"}
}
