# Anchor the OOC ports next to the matching HP0 and GP0 pins of PS7.
proc interface_tile {port} {
    set key [string toupper [string map [list {[} {} {]} {}] $port]]
    switch $key {
        RST {set key FCLKRESETN0}
        IRQ {set key IRQF2P0}
        default {set key [string map {M_ SAXIHP0 S_ MAXIGP0} $key]}
    }
    set pin [get_site_pins -quiet PS7_X0Y0/$key]
    if {[llength $pin] != 1} {error "Không thấy chân PS7 của $port ($key)"}
    set node [get_nodes -of_objects $pin]
    for {set i 0} {$i < 8} {incr i} {
        if {[regexp {^INT_(?:INTERFACE_PSS_)?([LR]_X[0-9]+Y[0-9]+)/} $node _ tile]} {
            return INT_$tile
        }
        if {[get_property DIRECTION $pin] eq "OUT"} {
            set node [get_nodes -downhill -of_objects $node]
        } else {
            set node [get_nodes -uphill -of_objects $node]
        }
        if {[llength $node] != 1} {break}
    }
    error "Không tìm được ô INT của $key"
}

proc pin_boundary {} {
    set log [open boundary.txt w]
    foreach port [get_ports -filter {NAME != clk}] {
        # Constant AXI fields have no path from a register.
        if {[regexp {^m_(ar|aw|w)(id|size|burst|prot|lock|cache|qos|strb)\[} $port]} {continue}
        set tile [interface_tile $port]
        puts $log "$port $tile"
        set_property HD.PARTPIN_LOCS $tile $port
    }
    close $log
}
