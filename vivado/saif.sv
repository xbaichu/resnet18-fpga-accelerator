// Ghi số lần chuyển mạch của từng net trong lõi. Chỉ dùng khi build có --saif.
module saif_dump;
  initial begin
    $dumpfile("activity.saif");
    $dumpvars(0, openeye_mac30_filter_parallel_network_tb.system_top);
  end
endmodule
bind openeye_mac30_filter_parallel_network_tb saif_dump dump_i();
