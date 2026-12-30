# Run on a PC in the directory that holds zybo/, vendor/ and build/.
set_param general.maxThreads 4
set here [file dirname [file normalize [info script]]]
set out [file normalize build/hw]
file mkdir $out
set_param board.repoPaths [list [file normalize vendor/boards]]
set mhz 125
if {$argc} {set mhz [lindex $argv 0]}
set part xc7z010clg400-1
create_project -force zybo $out/project -part $part
set_property board_part digilentinc.com:zybo:part0:2.0 [current_project]
if {[get_property PART [current_project]] ne $part} {error "Sai chip"}
add_files -norecurse [lsort [glob $here/../rtl/*.sv]]
add_files -norecurse $here/zybo_board_core.v
update_compile_order -fileset sources_1
create_bd_design system
proc ip {name vlnv {props {}}} {
    set cell [create_bd_cell -type ip -vlnv xilinx.com:ip:$vlnv $name]
    if {[llength $props]} {set_property -dict $props $cell}
    return $cell
}
proc net {args} {
    set pins {}
    foreach name $args {lappend pins [get_bd_pins $name]}
    connect_bd_net {*}$pins
}

# Digilent vivado-boards, zybo/B.4, ps7_preset of the original board.
set ps [ip ps processing_system7:5.5]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 -config \
    {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
# microSD has no WP. Turn off the unused EMIO of USB and TTC.
set_property -dict [list CONFIG.PCW_SD0_GRP_WP_ENABLE 0 \
    CONFIG.PCW_USB0_PERIPHERAL_ENABLE 0 CONFIG.PCW_TTC0_PERIPHERAL_ENABLE 0 \
    CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_USE_S_AXI_HP0 1 CONFIG.PCW_USE_S_AXI_HP1 1 CONFIG.PCW_S_AXI_HP1_DATA_WIDTH 64 \
    CONFIG.PCW_S_AXI_HP0_DATA_WIDTH 64 CONFIG.PCW_USE_FABRIC_INTERRUPT 1 \
    CONFIG.PCW_IRQ_F2P_INTR 1 CONFIG.PCW_IRQ_F2P_MODE DIRECT \
    CONFIG.PCW_EN_CLK0_PORT 1 CONFIG.PCW_EN_RST0_PORT 1 \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ $mhz] $ps

create_bd_cell -type module -reference zybo_board_core cnn
ip gp axi_protocol_converter:2.1 [list CONFIG.SI_PROTOCOL AXI3 CONFIG.MI_PROTOCOL AXI4LITE]
ip reset proc_sys_reset:5.0
ip one xlconstant:1.1 [list CONFIG.CONST_VAL 1 CONFIG.CONST_WIDTH 1]
net ps/FCLK_CLK0 ps/M_AXI_GP0_ACLK ps/S_AXI_HP0_ACLK ps/S_AXI_HP1_ACLK gp/aclk cnn/clk reset/slowest_sync_clk
net ps/FCLK_RESET0_N reset/ext_reset_in
net one/dout reset/dcm_locked
net reset/peripheral_reset cnn/rst
net reset/peripheral_aresetn gp/aresetn
net cnn/irq ps/IRQ_F2P
foreach {a b} {ps/M_AXI_GP0 gp/S_AXI gp/M_AXI cnn/S_AXI cnn/M_AXI ps/S_AXI_HP0 cnn/H_AXI ps/S_AXI_HP1} {
    connect_bd_intf_net [get_bd_intf_pins $a] [get_bd_intf_pins $b]
}
puts "Địa chỉ [get_bd_addr_spaces] [get_bd_addr_segs -hier]"
assign_bd_address -offset 0x43C00000 -range 4K -target_address_space [get_bd_addr_spaces ps/Data] \
    [get_bd_addr_segs -of_objects [get_bd_intf_pins cnn/S_AXI]]
assign_bd_address -offset 0x00000000 -range 512M -target_address_space [get_bd_addr_spaces cnn/M_AXI] \
    [get_bd_addr_segs ps/S_AXI_HP0/HP0_DDR_LOWOCM]
assign_bd_address -offset 0x00000000 -range 512M -target_address_space [get_bd_addr_spaces cnn/H_AXI] \
    [get_bd_addr_segs ps/S_AXI_HP1/HP1_DDR_LOWOCM]
validate_bd_design
if {[get_property CONFIG.C_EXT_RESET_HIGH [get_bd_cells reset]] != 0} {error "Sai cực tính reset"}
save_bd_design
report_property -all -file $out/ps.rpt $ps
set params [open $out/ps.tsv w]
foreach key [lsort [list_property $ps]] {
    if {[string match CONFIG.PCW_* $key]} {puts $params "$key\t[get_property $key $ps]"}
}
close $params
foreach {key expected} {
    CRYSTAL_PERIPHERAL_FREQMHZ 50 ACT_APU_PERIPHERAL_FREQMHZ 650
    UIPARAM_ACT_DDR_FREQ_MHZ 525
    UIPARAM_DDR_BUS_WIDTH {32 Bit} UIPARAM_DDR_PARTNO {MT41K128M16 JT-125}
    DDR_RAM_HIGHADDR 0x1FFFFFFF UART1_PERIPHERAL_ENABLE 1 UART1_BAUD_RATE 115200
    UART1_UART1_IO {MIO 48 .. 49} SD0_PERIPHERAL_ENABLE 1 SD0_SD0_IO {MIO 40 .. 45}
    SD0_GRP_CD_IO {MIO 47} SD0_GRP_WP_ENABLE 0 ACT_UART_PERIPHERAL_FREQMHZ 100
    ACT_SDIO_PERIPHERAL_FREQMHZ 50 S_AXI_HP0_DATA_WIDTH 64 S_AXI_HP1_DATA_WIDTH 64
} {
    set actual [get_property CONFIG.PCW_$key $ps]
    if {$actual != $expected} {error "PS7 $key = $actual, cần $expected"}
}

set actual [get_property CONFIG.PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ $ps]
puts "ZYBO_FCLK $actual MHz"
if {abs($actual - $mhz) > 0.001} {error "Sai xung FCLK"}
set bd [get_files system.bd]
set_property synth_checkpoint_mode None $bd
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1
# Use the project run so that the XSA holds exactly the checked bitstream.
add_files -fileset utils_1 -norecurse $here/threads.tcl
foreach {run step} {synth_1 SYNTH_DESIGN impl_1 OPT_DESIGN impl_1 WRITE_BITSTREAM} {
    set_property STEPS.$step.TCL.PRE $here/threads.tcl [get_runs $run]
}
proc run_to {run step} {
    launch_runs $run -to_step $step -jobs 1
    wait_on_run $run
    check_run $run $step
}
source $here/export.tcl
run_to synth_1 synth_design
run_to impl_1 route_design
open_run impl_1
source $here/check.tcl
close_design
run_to impl_1 write_bitstream
export_board $out
