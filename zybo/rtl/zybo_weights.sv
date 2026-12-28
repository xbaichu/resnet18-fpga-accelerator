// Từng nhóm P filter. Hàng dày có sẵn chỉ số bằng số lượt.
module zybo_weights #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input  wire clk, rst,
    input  wire load, dense, push,
    input  wire [63:0] data,
    input  wire [11:0] row,
    output reg [20*P-1:0] q
);
    localparam integer SHORT = P/4;
    localparam integer LONG = 5*P/16;
    reg [3:0] word_no;
    reg [11:0] wr_row, commit_row;
    reg [20*P-1:0] stage;
    reg commit;

    always @(posedge clk) begin
        commit <= 0;
        if (rst || load) begin
            word_no <= 0;
            wr_row <= 0;
        end else if (push) begin
            for (integer i = 0; i < LONG; i = i + 1)
                if (word_no == 4'(i)) stage[64*i+:64] <= data;
            if (word_no == (dense ? 4'(SHORT-1) : 4'(LONG-1))) begin
                if (dense) stage[16*P+:4*P] <= {2*P{wr_row[1:0]}};
                commit_row <= wr_row;
                commit <= 1;
                word_no <= 0;
                wr_row <= wr_row + 1'b1;
            end else word_no <= word_no + 1'b1;
        end
    end

    // Phần chính dùng cổng 18 bit, sâu 2.048. Phần dư dùng cổng rộng.
    (* ram_style = "block" *) reg [20*P-1:0] mem [0:2047];
    reg [20*P-1:0] lo;
    always @(posedge clk) begin
        if (commit && !commit_row[11]) mem[commit_row[10:0]] <= stage;
        lo <= mem[row[10:0]];
    end
    generate
        if (DEPTH > 2048) begin : extra
            (* ram_style = "block" *) reg [20*P-1:0] tail [0:255];
            reg [20*P-1:0] hi;
            reg sel;
            always @(posedge clk) begin
                if (commit && commit_row[11]) tail[commit_row[7:0]] <= stage;
                hi <= tail[row[7:0]];
                sel <= row[11];
                q <= sel ? hi : lo;
            end
        end else begin : normal
            always @(posedge clk) q <= lo;
        end
    endgenerate
endmodule
