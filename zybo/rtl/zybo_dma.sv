// Một giao dịch đang chờ trên mỗi chiều. Không đi qua biên 4 KiB.
module zybo_dma (
    input wire clk, rst, init, abort_run,
    input wire [31:0] dst,
    input wire rd_go,
    input wire [31:0] rd_addr,
    input wire [15:0] rd_words,
    output wire rd_beat,
    output wire [63:0] rd_data,
    output reg rd_done,
    input wire wr_push, flush,
    input wire [63:0] wr_data,
    output wire room, drained, idle,
    output reg fault,

    output reg [31:0] m_araddr, m_awaddr,
    output wire [3:0] m_arlen, m_awlen,
    output reg m_arvalid, m_awvalid,
    input wire m_arready, m_awready,
    input wire [63:0] m_rdata,
    input wire [1:0] m_rresp, m_bresp,
    input wire [5:0] m_rid, m_bid,
    input wire m_rlast, m_rvalid, m_bvalid,
    output reg m_rready, m_bready,
    output wire [63:0] m_wdata,
    output reg m_wvalid,
    output wire m_wlast,
    input wire m_wready
);
    function automatic [4:0] burst(input [31:0] addr, input [15:0] words);
        reg [4:0] limit;
        begin
            limit = &addr[11:7] ? 5'd16 - {1'b0,addr[6:3]} : 5'd16;
            burst = words < {11'd0,limit} ? words[4:0] : limit;
        end
    endfunction

    reg [15:0] left;
    reg [4:0] rcount;
    reg rplan;
    wire bad_read = m_rresp != 0 || m_rid != 0 || m_rlast != (rcount == 1);
    wire bad_write = m_bresp != 0 || m_bid != 0;
    wire stop = fault || abort_run;
    wire reading = m_arvalid || m_rready || rplan;
    assign rd_beat = m_rready && m_rvalid;
    assign rd_data = m_rdata;
    assign m_arlen = rcount[3:0] - 1'b1;

    always @(posedge clk) begin
        rd_done <= 0;
        if (rst || init) begin
            m_arvalid <= 0;
            m_rready <= 0;
            rplan <= 0;
        end else begin
            if (rd_go && !stop) begin
                m_araddr <= rd_addr;
                left <= rd_words;
                rplan <= 1;
            end
            if (rplan) begin
                rplan <= 0;
                rcount <= burst(m_araddr,left);
                m_arvalid <= !stop;
            end
            if (m_arvalid && m_arready) begin
                m_arvalid <= 0;
                m_rready <= 1;
            end
            if (rd_beat) begin
                left <= left - 1'b1;
                m_araddr <= m_araddr + 8;
                rcount <= rcount - 1'b1;
                if (m_rlast) begin
                    m_rready <= 0;
                    if (!stop && !bad_read) begin
                        if (left == 1) rd_done <= 1;
                        else rplan <= 1;
                    end
                end
            end
        end
    end

    // Chừa 32 word cho các cặp đang qua đường ống.
    (* ram_style = "distributed" *) reg [63:0] fifo [0:63];
    reg [5:0] head, tail;
    reg [6:0] used;
    reg [4:0] wcount, length;
    wire pop = m_wvalid && m_wready;
    wire aw = m_awvalid && m_awready;
    wire writing = m_awvalid || m_wvalid || m_bready;
    wire launch = !writing && !stop && (used >= 16 || (flush && used != 0));
    wire [4:0] plan = burst(m_awaddr,{9'd0,used});
    assign m_awlen = length[3:0] - 1'b1;
    assign m_wlast = wcount == 1;
    assign m_wdata = fifo[head];
    assign room = used <= 32;
    assign idle = !reading && !writing;
    assign drained = idle && used == 0;

    always @(posedge clk) begin
        if (wr_push) fifo[tail] <= wr_data;
        if (rst || init) begin
            head <= 0;
            tail <= 0;
            used <= 0;
            m_awaddr <= dst;
            m_awvalid <= 0;
            m_wvalid <= 0;
            m_bready <= 0;
            fault <= 0;
        end else begin
            if (wr_push) tail <= tail + 1'b1;
            if (pop) head <= head + 1'b1;
            used <= used + 7'(wr_push) - 7'(pop);
            if (launch) begin
                length <= plan;
                wcount <= plan;
                m_awvalid <= 1;
                m_wvalid <= 1;
            end
            if (aw) m_awvalid <= 0;
            if (pop) begin
                wcount <= wcount - 1'b1;
                if (m_wlast) m_wvalid <= 0;
            end
            if ((m_wvalid || m_awvalid) && (!m_awvalid || aw) &&
                (!m_wvalid || (pop && m_wlast))) m_bready <= 1;
            if (m_bready && m_bvalid) begin
                m_bready <= 0;
                m_awaddr <= m_awaddr + {24'd0,length,3'd0};
            end
            if ((rd_beat && bad_read) || (m_bready && m_bvalid && bad_write))
                fault <= 1;
        end
    end
`ifdef VERILATOR
    always @(posedge clk) if (!rst && !init) begin
        assert (used <= 64 && !(wr_push && used == 64 && !pop));
        assert (!rd_go || (!reading && rd_words != 0));
    end
`endif
endmodule
