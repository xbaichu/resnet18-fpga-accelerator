# Ước tính công suất từ hoạt động thật của mạch khi chạy một ảnh.
# Chạy từ một thư mục trống:
#   vivado -mode batch -source <kho>/vivado/power.tcl -tclargs <route.dcp> <activity.saif>
# activity.saif do bản build có --saif ghi ra trong thư mục của ca chạy.
lassign $argv dcp saif
set here [file dirname [file normalize [info script]]]
open_checkpoint $dcp
foreach {file names} [list cells.txt [get_cells -hier -filter {IS_PRIMITIVE == 0}] nets.txt [get_nets -hier]] {
    set f [open $file w]
    puts $f [join $names \n]
    close $f
}
# Vivado đặt Python và thư viện của nó lên trước, nên gọi python3 của hệ thống
puts [exec env -i PATH=/usr/local/bin:/usr/bin:/bin python3 [file join $here .. tools saif.py] $saif cells.txt nets.txt mapped.saif]
read_saif -strip_path openeye_mac30_filter_parallel_network_tb/system_top mapped.saif
report_power -file power.rpt
