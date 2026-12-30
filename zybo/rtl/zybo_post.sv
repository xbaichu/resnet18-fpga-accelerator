// Two separate roundings, ties go to even.
module zybo_post (
    input  wire clk, rst, valid, relu, add_skip,
    input  wire signed [23:0] acc,
    input  wire [63:0] mb,
    input  wire signed [7:0] residual,
    input  wire signed [25:0] a, b,
    output wire pre_valid,
    output reg signed [7:0] pre,
    output wire valid_out,
    output reg signed [7:0] result
);
    function automatic signed [7:0] round8(input signed [47:0] v, input positive);
        reg signed [23:0] q;
        reg up;
        begin
            up = v[23] && (v[24] || |v[22:0]);
            q = v[47:24];
            if (positive && q < 0) round8 = 0;
            else if (q >= 127) round8 = 127;
            else if (q < -127) round8 = -127;
            else round8 = q[7:0] + {7'd0, up};
        end
    endfunction

    reg [6:0] v;
    reg signed [47:0] prod, product, affine;
    reg signed [39:0] bias0, bias1;
    reg signed [7:0] s0, s1, s2, s3, main4, main5;
    reg signed [33:0] ma, sb;
    reg signed [34:0] aligned;
    wire signed [23:0] m = mb[23:0];
    always @(posedge clk) begin
        v <= rst ? 0 : {v[5:0],valid};
        prod <= acc * m;
        bias0 <= mb[63:24];
        s0 <= residual;
        product <= prod;
        bias1 <= bias0;
        s1 <= s0;
        affine <= product + 48'(bias1);
        s2 <= s1;
        pre <= round8(affine,relu);
        s3 <= s2;
        ma <= pre * a;
        sb <= s3 * b;
        main4 <= pre;
        aligned <= ma + sb;
        main5 <= main4;
        result <= add_skip ? round8(48'(aligned),1'b1) : main5;
    end
    assign pre_valid = v[3];
    assign valid_out = v[6];
endmodule

// Pooling after ReLU. The input side is even, windows are centered on even rows and columns.
module zybo_pool #(
    parameter integer P = 32
) (
    input wire clk, clear, valid,
    input wire [7:0] width, value,
    output reg valid_out,
    output reg [7:0] result
);
    localparam integer L = $clog2(P);
    function automatic [7:0] max3(input [7:0] a, b, c);
        reg [7:0] t;
        begin
            t = a > b ? a : b;
            max3 = t > c ? t : c;
        end
    endfunction

    reg [L-1:0] f;
    reg [7:0] x, y;
    (* ram_style = "distributed" *) reg [15:0] prev [0:P-1];
    (* ram_style = "block" *) reg [15:0] rows [0:64*P-1];
    wire [L+5:0] index = {x[6:1], f};
    reg [L+5:0] index_d;
    reg [15:0] above;
    reg [7:0] across;
    reg odd, take, first;
    always @(posedge clk) begin
        if (valid) prev[f] <= {prev[f][7:0],value};
        across <= max3(value,prev[f][7:0],x == 1 ? 8'd0 : prev[f][15:8]);
        above <= rows[index];
        index_d <= index;
        if (take) rows[index_d] <= {above[7:0],across};
        result <= max3(across,above[7:0],first ? 8'd0 : above[15:8]);
        take <= !clear && valid && x[0];
        odd <= y[0];
        first <= y == 1;
        valid_out <= !clear && take && odd;
        if (clear) begin
            f <= 0;
            x <= 0;
            y <= 0;
        end else if (valid) begin
            f <= f + 1'b1;
            if (&f) begin
                if (x == width-1'b1) begin
                    x <= 0;
                    y <= y + 1'b1;
                end else x <= x + 1'b1;
            end
        end
    end
endmodule
