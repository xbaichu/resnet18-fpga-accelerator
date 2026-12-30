// Một lớp mỗi lần ghi START. Địa chỉ byte, little-endian, HP 64 bit.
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
    input wire m_wready
`ifdef VERILATOR
    ,output wire sim_mac, sim_weight, sim_wait_read, sim_wait_write, sim_busy,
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
    wire [63:0] rd_data, wr_data;
    wire [24*P-1:0] sum_x, sum_y;
    wire stem_pair, start, busy, invalid, finish, failed, abort_run;
    wire rd_go, rd_beat, rd_done, wr_push, flush, room, idle, fault, drained;
    wire group_start, row_start, start_row, row_finished, put_weight, put_coeff, put_line, put_skip;
    wire ready_pair, single_pixel, last_pair, issued, acc_valid, pre_valid;
    wire signed [23:0] acc;
    wire signed [7:0] pre;
    wire clear = rst || start || abort_run;

    zybo_regs #(.P(P), .DEPTH(DEPTH)) regs (.*);
    zybo_dma #(.RDEPTH(RDEPTH)) dma (.init(start), .*);
    zybo_control #(.P(P), .DEPTH(DEPTH)) control (.*);
    zybo_compute #(.P(P), .DEPTH(DEPTH)) compute (.rst(clear), .data(rd_data), .*);
    zybo_stream #(.P(P)) stream (.rst(clear), .data(rd_data), .width(out_width), .*);

`ifdef VERILATOR
    assign sim_mac = issued;
    assign sim_weight = put_weight;
    assign sim_busy = busy;
    assign sim_wait_read = (m_arvalid && !m_arready) || (m_rready && !m_rvalid);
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
