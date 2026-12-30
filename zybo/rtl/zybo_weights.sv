// One group of P filters at a time. In dense rows the index equals the pass number.
module zybo_weights #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input  wire clk, rst,
    input  wire load, dense, push,
    input  wire [63:0] data, high_data,
    input  wire push_high,
    input  wire [11:0] split_row,
    input  wire [11:0] row,
    output reg [20*P-1:0] q
);
    wire [20*P-1:0] lower, upper;
    wire [11:0] low_row, high_row;
    wire low_valid, high_valid;
    zybo_weight_row #(.P(P)) low (
        .clk(clk), .rst(rst), .load(load), .dense(dense), .base(12'd0),
        .push(push), .data(data), .commit(low_valid), .commit_row(low_row), .stage(lower));
    zybo_weight_row #(.P(P)) high (
        .clk(clk), .rst(rst), .load(load), .dense(dense), .base(split_row),
        .push(push_high), .data(high_data), .commit(high_valid), .commit_row(high_row), .stage(upper));

    // Each port needs at least four beats to build a row. If both finish together,
    // one row is delayed by a cycle. Only its first word may already be replaced.
    reg pending, commit;
    reg [63:0] saved;
    reg [11:0] commit_row;
    reg [20*P-1:0] stage;
    always @(posedge clk) begin
        pending <= !rst && !load && low_valid && high_valid;
        saved <= upper[63:0];
        commit <= !rst && !load && (low_valid || high_valid || pending);
        commit_row <= low_valid ? low_row : high_row;
        stage <= low_valid ? lower : {upper[20*P-1:64],pending ? saved : upper[63:0]};
`ifdef VERILATOR
        if (!rst && !load && pending) assert (!low_valid && !high_valid);
`endif
    end

    // The main part uses an 18-bit port, 2,048 deep. The rest uses a wide port.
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

module zybo_weight_row #(parameter integer P=32) (
    input wire clk, rst, load, dense, push,
    input wire [63:0] data,
    input wire [11:0] base,
    output reg [20*P-1:0] stage,
    output reg [11:0] commit_row,
    output reg commit
);
    localparam integer SHORT = P/4;
    localparam integer LONG = 5*P/16;
    reg [3:0] word_no;
    reg [11:0] wr_row;

    always @(posedge clk) begin
        commit <= 0;
        if (rst || load) begin
            word_no <= 0;
            wr_row <= base;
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
endmodule
