// Output one value per cycle. Holds only the pair that was just finished.
module zybo_stream #(
    parameter integer P = 32
) (
    input wire clk, rst, group_start, row_start,
    input wire [3:0] flags,
    input wire signed [25:0] a, b,
    input wire [7:0] width,
    input wire [10:0] remaining,
    input wire put_coeff, put_skip,
    input wire [63:0] data,
    input wire ready_pair, single_pixel, last_pair,
    input wire [24*P-1:0] sum_x, sum_y,
    output reg row_finished,
    output reg wr_push,
    output reg [63:0] wr_data,
    output wire acc_valid, pre_valid,
    output wire signed [23:0] acc,
    output wire signed [7:0] pre
);
    localparam integer L = $clog2(P);
    wire raw = flags[3];
    wire pool = flags[2];
    reg [48*P-1:0] values;
    reg active, one, end_row;
    reg [L:0] pos;
    wire final_value = &pos[L-1:0] && (one || pos[L]);
    assign acc = values[23:0];
    assign acc_valid = active;

    always @(posedge clk) begin
        if (ready_pair) begin
            values <= {sum_y,sum_x};
            pos <= 0;
            one <= single_pixel;
            end_row <= last_pair;
            active <= 1;
        end else if (active) begin
            values <= {24'd0,values[48*P-1:24]};
            pos <= pos + 1'b1;
            if (final_value) active <= 0;
        end
        if (rst) active <= 0;
    end

    (* ram_style = "distributed" *) reg [63:0] coeff [0:P-1];
    (* ram_style = "block" *) reg [63:0] skip [0:511];
    reg [L-1:0] coeff_wr;
    reg [8:0] skip_wr;
    reg [11:0] byte_no;
    reg [2:0] lane;
    reg [63:0] mb, skip_word;
    reg signed [23:0] value;
    reg valid;
    always @(posedge clk) begin
        if (put_coeff) coeff[coeff_wr] <= data;
        if (put_skip) skip[skip_wr] <= data;
        if (group_start) coeff_wr <= 0;
        else if (put_coeff) coeff_wr <= coeff_wr + 1'b1;
        if (row_start) begin
            skip_wr <= 0;
            byte_no <= 0;
        end else begin
            if (put_skip) skip_wr <= skip_wr + 1'b1;
            if (active) byte_no <= byte_no + 1'b1;
        end
        mb <= coeff[pos[L-1:0]];
        lane <= byte_no[2:0];
        skip_word <= skip[byte_no[11:3]];
        value <= acc;
        valid <= !rst && active && !raw;
    end
    wire [7:0] main, pooled;
    wire main_valid, pool_valid;
    zybo_post post (
        .clk(clk), .rst(rst), .valid(valid), .relu(flags[0]), .add_skip(flags[1]),
        .acc(value), .mb(mb), .residual(skip_word[8*lane+:8]), .a(a), .b(b),
        .pre_valid(pre_valid), .pre(pre), .valid_out(main_valid), .result(main)
    );
    zybo_pool #(.P(P)) maxpool (
        .clk(clk), .clear(rst || group_start), .valid(pool && main_valid),
        .width(width), .value(main), .valid_out(pool_valid), .result(pooled)
    );

    wire raw_valid = active && 11'(pos) < remaining;
    wire accept = raw ? raw_valid : (pool ? pool_valid : main_valid);
    wire [7:0] next_byte = pool ? pooled : main;
    reg [2:0] bytes_used;
    reg [10:0] drained;
    always @(posedge clk) begin
        drained <= rst ? 0 : {drained[9:0],active && final_value && end_row};
        row_finished <= !rst && drained[10];
        wr_push <= 0;
        if (rst) bytes_used <= 0;
        else if (accept) begin
            wr_data <= raw ? {32'(acc),wr_data[63:32]} : {next_byte,wr_data[63:8]};
            bytes_used <= bytes_used + (raw ? 3'd4 : 3'd1);
            wr_push <= raw ? bytes_used[2] : &bytes_used;
        end
    end
`ifdef VERILATOR
    always @(posedge clk) if (!rst) begin
        assert (!ready_pair || !active || final_value);
        if (row_finished) assert (bytes_used == 0);
    end
`endif
endmodule
