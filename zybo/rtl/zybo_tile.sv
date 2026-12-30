// Two pixels are multiplied by one weight. The activation range is [-127,127].
module zybo_product (
    input  wire clk,
    input  wire [31:0] xs, ys,
    input  wire [1:0] index,
    input  wire signed [7:0] weight,
    output reg signed [15:0] ax, ay
);
    reg signed [7:0] x, y, w0, w1;
    reg signed [24:0] pair_xy;
    (* use_dsp = "yes" *) reg signed [32:0] mul;
    reg signed [32:0] product;
    always @(posedge clk) begin
        x <= xs[8*index+:8];
        y <= ys[8*index+:8];
        w0 <= weight;
        // Subtract 1 from the high part when x is negative.
        pair_xy <= {y - {7'd0,x[7]}, {9{x[7]}}, x};
        w1 <= w0;
        mul <= pair_xy * w1;
        product <= mul;
        ax <= product[15:0];
        ay <= product[32:17] + {15'd0, product[16]};
    end
endmodule

module zybo_tile #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input  wire clk, rst,
    input  wire load, dense, push,
    input  wire [63:0] data, high_data,
    input  wire push_high,
    input  wire [11:0] split_row,
    input  wire valid, first, last,
    input  wire [11:0] row,
    // The two line buffer read ports return data after one clock edge.
    input  wire [63:0] x_read, y_read,
    output reg ready_pair,
    output wire [24*P-1:0] sum_x, sum_y
);
    wire [20*P-1:0] w;
    zybo_weights #(.P(P), .DEPTH(DEPTH)) weights (.*,.q(w));

    reg [7:0] en, end_pair;
    reg [6:0] start_pair;
    reg [63:0] x, y;
    always @(posedge clk) begin
        x <= x_read;
        y <= y_read;
        en <= rst ? 0 : {en[6:0],valid};
        start_pair <= {start_pair[5:0],first};
        end_pair <= {end_pair[6:0],last};
        ready_pair <= !rst && en[7] && end_pair[7];
    end
    for (genvar f = 0; f < P; f = f+1) begin : filter
        // Each pair of sums uses its own copy of stage 7, with no added latency.
        (* dont_touch = "yes" *) reg sum_enable, sum_first;
        always @(posedge clk) begin
            sum_enable <= !rst && en[6];
            sum_first <= start_pair[6];
        end
        wire signed [15:0] ax [0:1], ay [0:1];
        for (genvar g = 0; g < 2; g = g+1) begin : quartet
            localparam integer I = 2*f+g;
            zybo_product dsp (
                .clk(clk), .xs(x[32*g+:32]), .ys(y[32*g+:32]),
                .index(w[16*P+2*I+:2]), .weight(w[8*I+:8]),
                .ax(ax[g]), .ay(ay[g])
            );
        end
        (* use_dsp = "no" *) reg signed [16:0] dx, dy;
        (* use_dsp = "no" *) reg signed [23:0] sx, sy;
        always @(posedge clk) begin
            dx <= ax[0] + ax[1];
            dy <= ay[0] + ay[1];
            if (sum_enable) begin
                sx <= (sum_first ? 24'sd0 : sx) + 24'(dx);
                sy <= (sum_first ? 24'sd0 : sy) + 24'(dy);
            end
        end
        assign sum_x[24*f+:24] = sx;
        assign sum_y[24*f+:24] = sy;
    end
endmodule
