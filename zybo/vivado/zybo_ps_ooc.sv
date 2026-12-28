// Chỉ đo OOC. Cho AXI cùng FCLK0 với PS7 và chỉ dùng GP0 từng word.
// Chưa cấu hình chân board, DDR hay phần mềm khởi động PS.
module zybo_ps_ooc #(
    parameter integer P = 32,
    parameter integer DEPTH = 2304
) ();
    wire [3:0] fclk, reset_n;
    wire clk, irq;
    BUFG clock_buffer (.I(fclk[0]), .O(clk));
    (* ASYNC_REG="TRUE" *) reg [1:0] sync_reset = 2'b11;
    always @(posedge clk) sync_reset <= {sync_reset[0],~reset_n[0]};
    wire rst = sync_reset[1];

    wire [31:0] aw, ar, s_wdata, s_rdata;
    wire [5:0] s_awaddr = aw[5:0];
    wire [5:0] s_araddr = ar[5:0];
    wire [11:0] awid, arid;
    wire [3:0] s_wstrb;
    wire [1:0] s_bresp, s_rresp;
    wire s_awvalid, s_awready, s_arvalid, s_arready;
    wire s_wvalid, s_wready, s_rvalid, s_rready, s_bvalid, s_bready;
    reg [11:0] bid, rid;
    always @(posedge clk) begin
        if (s_awvalid && s_awready) bid <= awid;
        if (s_arvalid && s_arready) rid <= arid;
    end

    wire [31:0] m_araddr, m_awaddr;
    wire [3:0] m_arlen, m_awlen, m_arcache, m_awcache, m_arqos, m_awqos;
    wire [2:0] m_arsize, m_awsize, m_arprot, m_awprot;
    wire [1:0] m_arburst, m_awburst, m_arlock, m_awlock, m_rresp, m_bresp;
    wire [5:0] m_arid, m_awid, m_wid, m_rid, m_bid;
    wire [7:0] m_wstrb;
    wire [63:0] m_rdata, m_wdata;
    wire m_arvalid, m_arready, m_awvalid, m_awready;
    wire m_rvalid, m_rready, m_rlast, m_wvalid, m_wready, m_wlast, m_bvalid, m_bready;
    (* keep_hierarchy="yes" *) zybo_core #(.P(P),.DEPTH(DEPTH)) core (.*);

    (* dont_touch="yes" *) PS7 ps (
        .FCLKCLK(fclk), .FCLKCLKTRIGN(4'hf), .FCLKRESETN(reset_n),
        .IRQF2P({19'd0,irq}), .MAXIGP0ACLK(clk), .SAXIHP0ACLK(clk),
        .MAXIGP0ARID(arid), .MAXIGP0ARADDR(ar), .MAXIGP0ARVALID(s_arvalid),
        .MAXIGP0ARREADY(s_arready), .MAXIGP0RID(rid), .MAXIGP0RDATA(s_rdata),
        .MAXIGP0RLAST(1'b1), .MAXIGP0RRESP(s_rresp), .MAXIGP0RVALID(s_rvalid),
        .MAXIGP0RREADY(s_rready), .MAXIGP0AWID(awid), .MAXIGP0AWADDR(aw),
        .MAXIGP0AWVALID(s_awvalid), .MAXIGP0AWREADY(s_awready), .MAXIGP0WDATA(s_wdata),
        .MAXIGP0WSTRB(s_wstrb), .MAXIGP0WVALID(s_wvalid), .MAXIGP0WREADY(s_wready),
        .MAXIGP0BID(bid), .MAXIGP0BRESP(s_bresp), .MAXIGP0BVALID(s_bvalid),
        .MAXIGP0BREADY(s_bready),
        .SAXIHP0RDISSUECAP1EN(1'b0), .SAXIHP0WRISSUECAP1EN(1'b0),
        .SAXIHP0ARID(m_arid), .SAXIHP0ARADDR(m_araddr), .SAXIHP0ARLEN(m_arlen),
        .SAXIHP0ARSIZE(m_arsize[1:0]), .SAXIHP0ARBURST(m_arburst), .SAXIHP0ARLOCK(m_arlock),
        .SAXIHP0ARCACHE(m_arcache), .SAXIHP0ARPROT(m_arprot), .SAXIHP0ARQOS(m_arqos),
        .SAXIHP0ARVALID(m_arvalid), .SAXIHP0ARREADY(m_arready), .SAXIHP0RID(m_rid),
        .SAXIHP0RDATA(m_rdata), .SAXIHP0RLAST(m_rlast), .SAXIHP0RRESP(m_rresp),
        .SAXIHP0RVALID(m_rvalid), .SAXIHP0RREADY(m_rready),
        .SAXIHP0AWID(m_awid), .SAXIHP0AWADDR(m_awaddr), .SAXIHP0AWLEN(m_awlen),
        .SAXIHP0AWSIZE(m_awsize[1:0]), .SAXIHP0AWBURST(m_awburst), .SAXIHP0AWLOCK(m_awlock),
        .SAXIHP0AWCACHE(m_awcache), .SAXIHP0AWPROT(m_awprot), .SAXIHP0AWQOS(m_awqos),
        .SAXIHP0AWVALID(m_awvalid), .SAXIHP0AWREADY(m_awready), .SAXIHP0WID(m_wid),
        .SAXIHP0WDATA(m_wdata), .SAXIHP0WSTRB(m_wstrb), .SAXIHP0WLAST(m_wlast),
        .SAXIHP0WVALID(m_wvalid), .SAXIHP0WREADY(m_wready), .SAXIHP0BID(m_bid),
        .SAXIHP0BRESP(m_bresp), .SAXIHP0BVALID(m_bvalid), .SAXIHP0BREADY(m_bready)
    );
endmodule
