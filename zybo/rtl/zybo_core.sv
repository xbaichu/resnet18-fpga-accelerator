// One layer per START write. Byte addresses, little-endian, 64-bit HP.
module zybo_core #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728,
    parameter integer RDEPTH = 4
) (
    input wire clk, rst,
    output wire irq,
    input wire [5:0] s_awaddr, s_araddr,
    input wire s_awvalid, s_wvalid, s_bready, s_arvalid, s_rready,
    input wire [31:0] s_wdata,
    input wire [3:0] s_wstrb,
    output wire s_awready, s_wready, s_arready,
    output wire [1:0] s_bresp, s_rresp,
    output wire s_bvalid, s_rvalid,
    output wire [31:0] s_rdata,

    output wire [31:0] m_araddr, m_awaddr,
    output wire [3:0] m_arlen, m_awlen,
    output wire [2:0] m_arsize, m_awsize, m_arprot, m_awprot,
    output wire [1:0] m_arburst, m_awburst, m_arlock, m_awlock,
    output wire [3:0] m_arcache, m_awcache, m_arqos, m_awqos,
    output wire [5:0] m_arid, m_awid, m_wid,
    output wire [7:0] m_wstrb,
    output wire m_arvalid, m_awvalid,
    input wire m_arready, m_awready,
    input wire [63:0] m_rdata,
    input wire [1:0] m_rresp, m_bresp,
    input wire [5:0] m_rid, m_bid,
    input wire m_rlast, m_rvalid, m_bvalid,
    output wire m_rready, m_bready,
    output wire [63:0] m_wdata,
    output wire m_wvalid, m_wlast,
    input wire m_wready,
    output wire [31:0] h_araddr, h_awaddr,
    output wire [3:0] h_arlen, h_awlen,
    output wire [2:0] h_arsize, h_awsize, h_arprot, h_awprot,
    output wire [1:0] h_arburst, h_awburst, h_arlock, h_awlock,
    output wire [3:0] h_arcache, h_awcache, h_arqos, h_awqos,
    output wire [5:0] h_arid, h_awid, h_wid,
    output wire [7:0] h_wstrb,
    output wire h_arvalid, h_awvalid,
    input wire h_arready, h_awready,
    input wire [63:0] h_rdata,
    input wire [1:0] h_rresp, h_bresp,
    input wire [5:0] h_rid, h_bid,
    input wire h_rlast, h_rvalid, h_bvalid,
    output wire h_rready, h_bready,
    output wire [63:0] h_wdata,
    output wire h_wvalid, h_wlast,
    input wire h_wready
`ifdef VERILATOR
    ,output wire sim_mac, sim_weight, sim_high, sim_wait_read, sim_wait_write, sim_busy,
    output wire sim_acc_valid, sim_pre_valid, sim_line, sim_coeff, sim_skip,
    output wire [23:0] sim_acc,
    output wire [7:0] sim_pre
`endif
);
    assign m_arsize = 3;
    assign m_awsize = 3;
    assign m_arburst = 1;
    assign m_awburst = 1;
    assign m_arprot = 0;
    assign m_awprot = 0;
    assign m_arlock = 0;
    assign m_awlock = 0;
    assign m_arcache = 0;
    assign m_awcache = 0;
    assign m_arqos = 0;
    assign m_awqos = 0;
    assign m_arid = 0;
    assign m_awid = 0;
    assign m_wid = 0;
    assign m_wstrb = 8'hff;

    assign h_arsize = 3;
    assign h_awsize = 3;
    assign h_arburst = 1;
    assign h_awburst = 1;
    assign h_arprot = 0;
    assign h_awprot = 0;
    assign h_arlock = 0;
    assign h_awlock = 0;
    assign h_arcache = 0;
    assign h_awcache = 0;
    assign h_arqos = 0;
    assign h_awqos = 0;
    assign h_arid = 0;
    assign h_awid = 0;
    assign h_wid = 0;
    assign h_wstrb = 8'hff;

    wire [31:0] src, weights, coeff, skip, dst, rd_addr;
    wire [9:0] channels;
    wire [10:0] filters, write_pos, oldest, line_words, last_slot, remaining;
    wire [7:0] width, out_width;
    wire [6:0] c8;
    wire [2:0] kernel, n;
    wire [1:0] stride;
    wire [3:0] flags;
    wire signed [25:0] a, b;
    wire signed [9:0] first_y;
    wire [11:0] rows;
    wire [15:0] rd_words;
    wire [63:0] dma_data, wr_data;
    reg [63:0] rd_data;
    reg rd_beat;
    wire [24*P-1:0] sum_x, sum_y;
    wire stem_pair, start, busy, invalid, finish, failed, abort_run;
    wire rd_go, dma_beat, rd_done, wr_push, flush, room, idle, fault, drained;
    wire group_start, row_start, start_row, row_finished, put_weight, put_coeff, put_line, put_skip;
    wire ready_pair, single_pixel, last_pair, issued, acc_valid, pre_valid;
    wire signed [23:0] acc;
    wire signed [7:0] pre;
    wire clear = rst || start || abort_run;

    zybo_regs #(.P(P), .DEPTH(DEPTH)) regs (.*);
    wire lines_empty, accept_read, raw_ready;
    assign m_rready = raw_ready && accept_read;
    wire hp_go, hp_done, hp_beat, hp_idle, hp_fault, low_idle, low_fault;
    wire [15:0] hp_words;
    wire [31:0] hp_addr;
    wire [63:0] hp_data;
    wire unused_room, unused_drained;
    reg put_high;
    reg [63:0] high_data;
    assign idle = low_idle && hp_idle;
    assign fault = low_fault || hp_fault;
    zybo_dma #(.RDEPTH(RDEPTH)) dma (
        .m_rready(raw_ready), .m_rvalid(m_rvalid && accept_read),
        .init(start), .rd_data(dma_data), .rd_beat(dma_beat),
        .fault(low_fault), .idle(low_idle), .abort_run(abort_run || hp_fault), .*);
    // HP1 only reads the second half of the weight rows of the current group.
    zybo_dma #(.RDEPTH(RDEPTH)) high (
        .clk(clk), .rst(rst), .init(start), .abort_run(abort_run || low_fault),
        .rd_go(hp_go), .rd_words(hp_words), .rd_addr(hp_addr),
        .rd_data(hp_data), .rd_beat(hp_beat), .rd_done(hp_done),
        .fault(hp_fault), .idle(hp_idle), .room(unused_room), .drained(unused_drained),
        .wr_push(1'b0), .wr_data(64'd0), .flush(1'b0), .dst(32'd0),
        .m_araddr(h_araddr), .m_awaddr(h_awaddr), .m_arlen(h_arlen),
        .m_awlen(h_awlen), .m_arvalid(h_arvalid), .m_awvalid(h_awvalid),
        .m_arready(h_arready), .m_awready(h_awready), .m_rdata(h_rdata),
        .m_rresp(h_rresp), .m_bresp(h_bresp), .m_rid(h_rid),
        .m_bid(h_bid), .m_rlast(h_rlast), .m_rvalid(h_rvalid),
        .m_bvalid(h_bvalid), .m_rready(h_rready), .m_bready(h_bready),
        .m_wdata(h_wdata), .m_wvalid(h_wvalid), .m_wlast(h_wlast),
        .m_wready(h_wready)
    );
    // The last beat arrives together with rd_done, which is registered in the DMA.
    always @(posedge clk) begin
        rd_beat <= !clear && dma_beat;
        rd_data <= dma_data;
        put_high <= !clear && hp_beat;
        high_data <= hp_data;
    end
    zybo_control #(.P(P), .DEPTH(DEPTH)) control (.*);
    zybo_compute #(.P(P), .DEPTH(DEPTH)) compute (.rst(clear), .data(rd_data), .*);
    zybo_stream #(.P(P)) stream (.rst(clear), .data(rd_data), .width(out_width), .*);

`ifdef VERILATOR
    assign sim_mac = issued;
    assign sim_weight = put_weight;
    assign sim_high = put_high;
    assign sim_busy = busy;
    assign sim_wait_read = (h_arvalid && !h_arready) || (h_rready && !h_rvalid) ||
                           (m_arvalid && !m_arready) || (m_rready && !m_rvalid);
    assign sim_wait_write = (!room || (flush && !drained)) &&
        ((m_awvalid && !m_awready) || (m_wvalid && !m_wready) || (m_bready && !m_bvalid));
    assign sim_acc_valid = acc_valid;
    assign sim_acc = acc;
    assign sim_pre_valid = pre_valid;
    assign sim_pre = pre;
    assign sim_line = put_line;
    assign sim_coeff = put_coeff;
    assign sim_skip = put_skip;
`endif
endmodule
