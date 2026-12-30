// Wrap the core to connect HP0 directly and count busy cycles.
module zybo_board_core (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 CLK CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME CLK, ASSOCIATED_BUSIF S_AXI:M_AXI:H_AXI, ASSOCIATED_RESET rst" *)
    input wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 RST RST" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME RST, POLARITY ACTIVE_HIGH" *)
    input wire rst,
    (* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 IRQ INTERRUPT" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME IRQ, SENSITIVITY LEVEL_HIGH" *)
    output wire irq,
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME S_AXI, PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 12, HAS_BURST 0, HAS_LOCK 0, HAS_CACHE 0, HAS_PROT 0, HAS_QOS 0, HAS_REGION 0" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *)
    input wire [11:0] s_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
    input wire [11:0] s_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
    input wire s_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
    input wire s_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
    input wire s_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
    input wire s_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input wire s_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
    input wire [31:0] s_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
    input wire [3:0] s_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
    output wire s_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
    output wire s_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
    output wire s_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
    output wire [1:0] s_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output wire [1:0] s_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output wire s_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output wire s_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
    output wire [31:0] s_rdata,
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME M_AXI, PROTOCOL AXI3, ID_WIDTH 6, DATA_WIDTH 64, ADDR_WIDTH 32, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 4, NUM_WRITE_OUTSTANDING 1" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARADDR" *)
    output wire [31:0] m_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWADDR" *)
    output wire [31:0] m_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARLEN" *)
    output wire [3:0] m_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWLEN" *)
    output wire [3:0] m_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARSIZE" *)
    output wire [2:0] m_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWSIZE" *)
    output wire [2:0] m_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARPROT" *)
    output wire [2:0] m_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWPROT" *)
    output wire [2:0] m_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARBURST" *)
    output wire [1:0] m_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWBURST" *)
    output wire [1:0] m_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARLOCK" *)
    output wire [1:0] m_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWLOCK" *)
    output wire [1:0] m_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARCACHE" *)
    output wire [3:0] m_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWCACHE" *)
    output wire [3:0] m_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARQOS" *)
    output wire [3:0] m_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWQOS" *)
    output wire [3:0] m_awqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARID" *)
    output wire [5:0] m_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWID" *)
    output wire [5:0] m_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WID" *)
    output wire [5:0] m_wid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WSTRB" *)
    output wire [7:0] m_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARVALID" *)
    output wire m_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWVALID" *)
    output wire m_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARREADY" *)
    input wire m_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWREADY" *)
    input wire m_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RDATA" *)
    input wire [63:0] m_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RRESP" *)
    input wire [1:0] m_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BRESP" *)
    input wire [1:0] m_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RID" *)
    input wire [5:0] m_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BID" *)
    input wire [5:0] m_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RLAST" *)
    input wire m_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RVALID" *)
    input wire m_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BVALID" *)
    input wire m_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RREADY" *)
    output wire m_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BREADY" *)
    output wire m_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WDATA" *)
    output wire [63:0] m_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WVALID" *)
    output wire m_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WLAST" *)
    output wire m_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WREADY" *)
    input wire m_wready,
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME H_AXI, PROTOCOL AXI3, ID_WIDTH 6, DATA_WIDTH 64, ADDR_WIDTH 32, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 4, NUM_WRITE_OUTSTANDING 4" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARADDR" *)
    output wire [31:0] h_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWADDR" *)
    output wire [31:0] h_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARLEN" *)
    output wire [3:0] h_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWLEN" *)
    output wire [3:0] h_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARSIZE" *)
    output wire [2:0] h_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWSIZE" *)
    output wire [2:0] h_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARPROT" *)
    output wire [2:0] h_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWPROT" *)
    output wire [2:0] h_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARBURST" *)
    output wire [1:0] h_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWBURST" *)
    output wire [1:0] h_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARLOCK" *)
    output wire [1:0] h_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWLOCK" *)
    output wire [1:0] h_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARCACHE" *)
    output wire [3:0] h_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWCACHE" *)
    output wire [3:0] h_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARQOS" *)
    output wire [3:0] h_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWQOS" *)
    output wire [3:0] h_awqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARID" *)
    output wire [5:0] h_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWID" *)
    output wire [5:0] h_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WID" *)
    output wire [5:0] h_wid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WSTRB" *)
    output wire [7:0] h_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARVALID" *)
    output wire h_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWVALID" *)
    output wire h_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI ARREADY" *)
    input wire h_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI AWREADY" *)
    input wire h_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RDATA" *)
    input wire [63:0] h_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RRESP" *)
    input wire [1:0] h_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI BRESP" *)
    input wire [1:0] h_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RID" *)
    input wire [5:0] h_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI BID" *)
    input wire [5:0] h_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RLAST" *)
    input wire h_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RVALID" *)
    input wire h_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI BVALID" *)
    input wire h_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI RREADY" *)
    output wire h_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI BREADY" *)
    output wire h_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WDATA" *)
    output wire [63:0] h_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WVALID" *)
    output wire h_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WLAST" *)
    output wire h_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 H_AXI WREADY" *)
    input wire h_wready
`ifdef VERILATOR
    ,output wire sim_busy
`endif
);
    wire [31:0] core_data;
    // A wrong address returns SLVERR through a read-only register or an empty address.
    wire [5:0] wr_addr = |s_awaddr[11:6] ? 6'h3c : s_awaddr[5:0];
    wire is_cycles = s_araddr == 12'h040;
    wire [5:0] rd_addr = is_cycles ? 6'h00 : |s_araddr[11:6] ? 6'h04 : s_araddr[5:0];
    reg addr_zero, data_start, prev_b, counting, select_cycles;
    reg [31:0] cycles, snapshot;
    assign s_rdata = select_cycles ? snapshot : core_data;

    // The first BVALID after START falls on the first busy cycle.
    always @(posedge clk) begin
        if (rst) begin
            addr_zero <= 0;
            data_start <= 0;
            prev_b <= 0;
            counting <= 0;
            cycles <= 0;
            select_cycles <= 0;
            snapshot <= 0;
        end else begin
            if (s_awvalid && s_awready) addr_zero <= s_awaddr == 0;
            if (s_wvalid && s_wready) data_start <= s_wstrb[0] && s_wdata[0];
            prev_b <= s_bvalid;
            if (s_bvalid && !prev_b && s_bresp == 0 && addr_zero && data_start) begin
                counting <= 1;
                cycles <= 1;
            end else if (irq) counting <= 0;
            else if (counting) cycles <= cycles + 1;
            if (s_arvalid && s_arready) begin
                select_cycles <= is_cycles;
                snapshot <= cycles;
            end
        end
    end

    zybo_core #(.P(32), .DEPTH(2304)) core (
        .clk(clk), .rst(rst), .irq(irq),
        .s_awaddr(wr_addr), .s_araddr(rd_addr), .s_awvalid(s_awvalid),
        .s_wvalid(s_wvalid), .s_bready(s_bready), .s_arvalid(s_arvalid),
        .s_rready(s_rready), .s_wdata(s_wdata), .s_wstrb(s_wstrb),
        .s_awready(s_awready), .s_wready(s_wready), .s_arready(s_arready),
        .s_bresp(s_bresp), .s_rresp(s_rresp), .s_bvalid(s_bvalid),
        .s_rvalid(s_rvalid), .s_rdata(core_data), .m_araddr(m_araddr),
        .m_awaddr(m_awaddr), .m_arlen(m_arlen), .m_awlen(m_awlen),
        .m_arsize(m_arsize), .m_awsize(m_awsize), .m_arprot(m_arprot),
        .m_awprot(m_awprot), .m_arburst(m_arburst), .m_awburst(m_awburst),
        .m_arlock(m_arlock), .m_awlock(m_awlock), .m_arcache(m_arcache),
        .m_awcache(m_awcache), .m_arqos(m_arqos), .m_awqos(m_awqos),
        .m_arid(m_arid), .m_awid(m_awid), .m_wid(m_wid),
        .m_wstrb(m_wstrb), .m_arvalid(m_arvalid), .m_awvalid(m_awvalid),
        .m_arready(m_arready), .m_awready(m_awready), .m_rdata(m_rdata),
        .m_rresp(m_rresp), .m_bresp(m_bresp), .m_rid(m_rid),
        .m_bid(m_bid), .m_rlast(m_rlast), .m_rvalid(m_rvalid),
        .m_bvalid(m_bvalid), .m_rready(m_rready), .m_bready(m_bready),
        .m_wdata(m_wdata), .m_wvalid(m_wvalid), .m_wlast(m_wlast),
        .m_wready(m_wready),
        .h_araddr(h_araddr), .h_awaddr(h_awaddr), .h_arlen(h_arlen),
        .h_awlen(h_awlen), .h_arsize(h_arsize), .h_awsize(h_awsize),
        .h_arprot(h_arprot), .h_awprot(h_awprot), .h_arburst(h_arburst),
        .h_awburst(h_awburst), .h_arlock(h_arlock), .h_awlock(h_awlock),
        .h_arcache(h_arcache), .h_awcache(h_awcache), .h_arqos(h_arqos),
        .h_awqos(h_awqos), .h_arid(h_arid), .h_awid(h_awid),
        .h_wid(h_wid), .h_wstrb(h_wstrb), .h_arvalid(h_arvalid),
        .h_awvalid(h_awvalid), .h_arready(h_arready), .h_awready(h_awready),
        .h_rdata(h_rdata), .h_rresp(h_rresp), .h_bresp(h_bresp),
        .h_rid(h_rid), .h_bid(h_bid), .h_rlast(h_rlast),
        .h_rvalid(h_rvalid), .h_bvalid(h_bvalid), .h_rready(h_rready),
        .h_bready(h_bready), .h_wdata(h_wdata), .h_wvalid(h_wvalid),
        .h_wlast(h_wlast), .h_wready(h_wready)
`ifdef VERILATOR
        ,.sim_busy(sim_busy), .sim_mac(), .sim_weight(), .sim_high(), .sim_wait_read(),
        .sim_wait_write(), .sim_acc_valid(), .sim_pre_valid(), .sim_line(),
        .sim_coeff(), .sim_skip(), .sim_acc(), .sim_pre()
`endif
    );
endmodule
