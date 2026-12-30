// Nạp lần lượt trọng số, hệ số, các hàng mới và nhánh tắt.
module zybo_control #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input wire clk, rst, start, invalid, fault, idle, drained,
    input wire [31:0] src, weights, coeff, skip,
    input wire [9:0] channels,
    input wire [10:0] filters,
    input wire [7:0] width,
    input wire [2:0] kernel, n,
    input wire [1:0] stride,
    input wire [3:0] flags,
    input wire rd_beat, rd_done, row_finished,
    output wire stem_pair, finish, failed, flush, abort_run,
    output wire group_start, row_start, start_row,
    output wire put_weight, put_coeff, put_line, put_skip,
    output reg rd_go,
    output reg [31:0] rd_addr,
    output reg [15:0] rd_words,
    output reg [10:0] write_pos, remaining, oldest,
    output reg signed [9:0] first_y,
    output reg [6:0] c8,
    output reg [7:0] out_width,
    output wire [11:0] rows,
    output wire [10:0] line_words, last_slot
);
    localparam integer L = $clog2(P);
    localparam integer B = P/8;
    typedef enum logic [4:0] {
        OFF, SHAPE, SIZES, LIMITS, CHECK, GROUP, WEIGHT, COEFF, NEW_ROW,
        FILL, SEGMENT, LINE, ADVANCE, RESIDUAL, SKIP, RUN, COMPUTE, NEXT,
        FLUSH, ABORT, ERROR, DONE
    } state_t;
    state_t state;
    reg [13:0] line_size;
    reg [16:0] ring;
    reg [8:0] turns;
    reg [5:0] taps;
    reg [14:0] count;
    reg [15:0] weight_words;
    reg [15:0] plane;
    reg [31:0] weight_addr, coeff_addr, skip_addr, line_addr, segment_addr;
    reg [7:0] y;
    reg signed [9:0] load_y;
    reg [2:0] needed;
    reg [6:0] first_channel;
    reg [L-4:0] beat;
    wire skip_one = kernel == 1 && stride == 2;
    assign stem_pair = channels == 3 && kernel == 7 && width == 224 && stride == 2 && n == 3;
    wire [6:0] pairs = width[7:1];
    wire signed [9:0] pad = {8'd0,kernel[2:1]};
    wire [31:0] row_bytes = stem_pair ? (32'(pairs) << 3) : (32'(width) << L);
    wire [31:0] plane_bytes = 32'(plane) << L;
    wire [31:0] skip_bytes = 32'(out_width) << L;
    wire real_row = load_y >= 0 && load_y < $signed({2'd0,width});
    wire more_segments = first_channel + 7'(B) < c8;
    assign rows = count[11:0];
    assign line_words = line_size[10:0];
    assign last_slot = ring[10:0] - line_words;

    assign group_start = state == GROUP;
    assign row_start = state == NEW_ROW;
    assign start_row = state == RUN;
    assign put_weight = state == WEIGHT && rd_beat;
    assign put_coeff = state == COEFF && rd_beat;
    assign put_line = state == LINE && rd_beat &&
                      (stem_pair || first_channel + 7'(beat) < c8);
    assign put_skip = state == SKIP && rd_beat;
    assign abort_run = state == ABORT || state == ERROR;
    assign finish = state == DONE || state == ERROR;
    assign failed = state == ERROR;
    assign flush = state == FLUSH;

    always @(posedge clk) begin
        rd_go <= 0;
        if (rst) state <= OFF;
        else if (fault && state != OFF && state != ABORT && state != ERROR && !start)
            state <= ABORT;
        else case (state)
            OFF: if (start) state <= SHAPE;
            SHAPE: begin
                c8 <= 7'(({1'b0,channels} + 11'd7) >> 3);
                out_width <= stride == 2 ? (width >> 1) + {7'd0,width[0]} : width;
                taps <= stem_pair ? 6'd28 : kernel == 7 ? 6'd49 : kernel == 3 ? 6'd9 : 6'd1;
                plane <= width * width;
                remaining <= filters;
                weight_addr <= weights;
                coeff_addr <= coeff;
                skip_addr <= skip;
                state <= SIZES;
            end
            SIZES: begin
                line_size <= stem_pair ? 14'(pairs) : width * c8;
                turns <= c8 * n;
                state <= LIMITS;
            end
            LIMITS: begin
                ring <= line_size * kernel;
                count <= turns * taps;
                state <= CHECK;
            end
            CHECK: begin
                weight_words <= n == 4 ? 16'(count) * 16'(P/4) : 16'(count) * 16'(5*P/16);
                if (invalid || ring > 2048 || count > 15'(DEPTH) ||
                    (flags[1] && skip_bytes > 4096) ||
                    (flags[2] && (out_width[0] || out_width > 128))) state <= ABORT;
                else state <= GROUP;
            end
            GROUP: begin
                y <= 0;
                oldest <= 0;
                needed <= kernel;
                first_y <= -pad;
                load_y <= -pad;
                line_addr <= src;
                rd_addr <= weight_addr;
                rd_words <= weight_words;
                rd_go <= 1;
                weight_addr <= weight_addr + {13'd0,weight_words,3'd0};
                state <= WEIGHT;
            end
            WEIGHT: if (rd_done) begin
                if (flags[3]) state <= NEW_ROW;
                else begin
                    rd_go <= 1;
                    rd_addr <= coeff_addr;
                    rd_words <= 16'(P);
                    coeff_addr <= coeff_addr + 32'(8*P);
                    state <= COEFF;
                end
            end
            COEFF: if (rd_done) state <= NEW_ROW;
            NEW_ROW: state <= FILL;
            FILL: begin
                first_channel <= 0;
                segment_addr <= line_addr;
                if (needed == 0) state <= RESIDUAL;
                else if (real_row) state <= SEGMENT;
                else state <= ADVANCE;
            end
            SEGMENT: begin
                rd_go <= 1;
                rd_addr <= segment_addr;
                rd_words <= stem_pair ? 16'(pairs) : 16'(width) << (L-3);
                write_pos <= oldest + 11'(first_channel);
                beat <= 0;
                state <= LINE;
            end
            LINE: begin
                if (rd_beat) begin
                    beat <= beat + 1'b1;
                    if (stem_pair) write_pos <= write_pos + 1'b1;
                    else if (&beat) write_pos <= write_pos + 11'(c8) - 11'(B-1);
                    else write_pos <= write_pos + 1'b1;
                end
                if (rd_done) begin
                    if (more_segments) begin
                        first_channel <= first_channel + 7'(B);
                        segment_addr <= segment_addr + plane_bytes;
                        state <= SEGMENT;
                    end else state <= ADVANCE;
                end
            end
            ADVANCE: begin
                if (real_row) line_addr <= line_addr + (skip_one ? row_bytes << 1 : row_bytes);
                load_y <= load_y + (skip_one ? 10'sd2 : 10'sd1);
                oldest <= oldest == last_slot ? 11'd0 : oldest + line_words;
                needed <= needed - 1'b1;
                state <= FILL;
            end
            RESIDUAL: begin
                if (flags[1]) begin
                    rd_go <= 1;
                    rd_addr <= skip_addr;
                    rd_words <= 16'(out_width) << (L-3);
                    skip_addr <= skip_addr + skip_bytes;
                    state <= SKIP;
                end else state <= RUN;
            end
            SKIP: if (rd_done) state <= RUN;
            RUN: state <= COMPUTE;
            COMPUTE: if (row_finished) state <= NEXT;
            NEXT: begin
                if (y == out_width-1'b1) begin
                    if (remaining <= 11'(P)) state <= FLUSH;
                    else begin
                        remaining <= remaining - 11'(P);
                        state <= GROUP;
                    end
                end else begin
                    y <= y + 1'b1;
                    first_y <= first_y + $signed({8'd0,stride});
                    needed <= skip_one ? 3'd1 : {1'b0,stride};
                    state <= NEW_ROW;
                end
            end
            FLUSH: if (drained) state <= DONE;
            ABORT: if (idle && !rd_go) state <= ERROR;
            ERROR, DONE: state <= OFF;
            default: state <= ABORT;
        endcase
    end
endmodule
