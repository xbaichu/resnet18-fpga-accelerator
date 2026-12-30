# Không nhận run cũ hoặc chỉ xong một phần.
proc check_run {name step} {
    set run [get_runs $name]
    set status [get_property STATUS $run]
    set progress [get_property PROGRESS $run]
    set stale [get_property NEEDS_REFRESH $run]
    set dir [get_property DIRECTORY $run]
    set marker [expr {$step eq "synth_design" ? "vivado" : $step}]
    puts "RUN $name $step status=$status progress=$progress stale=$stale"
    # Khi đi dây xong nhưng trượt định thời, vẫn lấy báo cáo trước khi chặn bitstream.
    set routed [expr {$step eq "route_design" && $status eq "route_design Complete, Failed Timing!"}]
    if {(!$routed && $status ne "$step Complete!") || $progress ne "100%" || $stale ||
        ![file exists $dir/.$marker.end.rst] || [file exists $dir/.$marker.error.rst]} {
        error "$name không xong bước $step ($status)"
    }
}
proc export_board {out} {
    check_run synth_1 synth_design
    check_run impl_1 write_bitstream
    open_run impl_1
    set bit [get_property DIRECTORY [get_runs impl_1]]/system_wrapper.bit
    if {[file size $bit] == 0} {error "Bitstream rỗng"}
    file copy -force $bit $out/zybo.bit
    write_hw_platform -fixed -include_bit -force -file $out/zybo.xsa
    puts "ZYBO_BOARD_OK"
}
