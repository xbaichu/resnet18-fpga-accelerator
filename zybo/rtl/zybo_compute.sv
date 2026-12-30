// Scan one output row. The two read ports serve two points of the same row.
module zybo_compute #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input wire clk, rst, group_start, start_row, room, stem_pair,
    input wire [7:0] width, out_width,
    input wire [6:0] c8,
    input wire [2:0] kernel, n,
    input wire [1:0] stride,
    input wire [11:0] rows,
    input wire [10:0] oldest, line_words, last_slot,
    input wire signed [9:0] first_y,
    input wire [63:0] data,
    input wire [63:0] high_data,
    input wire put_high, put_weight, put_line,
    input wire [10:0] write_pos,
    output wire lines_empty, accept_read,
    output wire ready_pair, single_pixel, last_pair, issued,
    output wire [24*P-1:0] sum_x, sum_y
);
    reg active;
    reg [7:0] col;
    reg [2:0] kx, ky, turn;
    reg [6:0] c;
    reg [11:0] row;
    reg [6:0] pause_count;
    reg [10:0] line, pixel, column;
    reg signed [9:0] iy, ix, x_start;
    // Only the stem counts two-point words horizontally. Vertically it still counts rows.
    wire [2:0] kx_last = stem_pair ? kernel >> 1 : kernel - 1'b1;
    wire signed [9:0] pad = stem_pair ? 10'sd2 : {8'd0,kernel[2:1]};
    wire signed [9:0] step = stem_pair ? 10'sd1 : {8'd0,stride};
    wire [10:0] jump = stride == 2 && !stem_pair ? {3'd0,c8,1'b0} : {4'd0,c8};
    wire [10:0] left = stem_pair ? 11'd2 : kernel == 7 ? {3'd0,c8,1'b0} + {4'd0,c8} :
                       kernel == 3 ? {4'd0,c8} : 11'd0;
    wire [10:0] x_addr = line + column + {4'd0,c};
    wire [10:0] y_addr = x_addr + jump;
    wire signed [9:0] limit = {2'd0,width};
    wire in_line = iy >= 0 && iy < limit;
    wire signed [9:0] x_limit = stem_pair ? {3'd0,width[7:1]} : limit;
    wire ok_x = in_line && ix >= 0 && ix < x_limit;
    wire ok_y = in_line && ix+step >= 0 && ix+step < x_limit;
    (* ram_style = "block" *) reg [63:0] buffer [0:2047];
    reg [63:0] x_read, y_read;
    // Read only in the first pass. Later passes reuse the latched RAM outputs.
    // The FIFO leaves room for the beat inside the register after the DMA.
    (* ram_style = "distributed" *) reg [74:0] fills [0:7];
    reg [2:0] head, tail;
    reg [3:0] used;
    assign lines_empty = used == 0;
    assign accept_read = used < 6;
    wire take = !lines_empty && (!active || turn != 0);
    wire [10:0] fill_pos = fills[head][74:64];
    always @(posedge clk) begin
        if (put_line) fills[tail] <= {write_pos,data};
        if (rst) begin
            head <= 0;
            tail <= 0;
            used <= 0;
        end else begin
            if (put_line) tail <= tail + 1'b1;
            if (take) head <= head + 1'b1;
            used <= used + 4'(put_line) - 4'(take);
        end
    end
    always @(posedge clk) begin
        if (take) buffer[fill_pos] <= fills[head][63:0];
        else if (turn == 0) x_read <= ok_x ? buffer[x_addr] : 64'd0;
    end
    always @(posedge clk) if (turn == 0) y_read <= ok_y ? buffer[y_addr] : 64'd0;

`ifdef VERILATOR
    always @(posedge clk) if (!rst) begin
        assert (used <= 7);
        if (start_row) assert (lines_empty);
        if (take && active) begin
            assert (turn != 0);
            assert (!(ok_x && fill_pos == x_addr));
            assert (!(ok_y && fill_pos == y_addr));
        end
    end
`endif
    wire final_row = row == rows-1'b1;
    wire final_pair = col + 8'd2 >= out_width;
    wire single_col = col == out_width-1'b1;
    reg [8:0] tag_last, tag_single;
    assign last_pair = tag_last[8];
    assign single_pixel = tag_single[8];
    assign issued = active && pause_count == 0 && room;

    always @(posedge clk) begin
        tag_last <= {tag_last[7:0],final_pair};
        tag_single <= {tag_single[7:0],single_col};
        if (pause_count != 0) pause_count <= pause_count - 1'b1;
        if (rst) begin
            active <= 0;
            pause_count <= 0;
        end else if (start_row) begin
            col <= 0;
            pixel <= -left;
            column <= -left;
            x_start <= -pad;
            ix <= -pad;
            iy <= first_y;
            line <= oldest;
            row <= 0;
            kx <= 0;
            ky <= 0;
            c <= 0;
            turn <= 0;
            active <= 1;
            pause_count <= 0;
        end else if (issued) begin
            row <= row + 1'b1;
            turn <= turn + 1'b1;
            if (turn == n-1'b1) begin
                turn <= 0;
                c <= c + 1'b1;
                if (c == c8-1'b1) begin
                    c <= 0;
                    column <= column + {4'd0,c8};
                    ix <= ix + 1'b1;
                    kx <= kx + 1'b1;
                    if (kx == kx_last) begin
                        kx <= 0;
                        column <= pixel;
                        ix <= x_start;
                        line <= line == last_slot ? 11'd0 : line + line_words;
                        iy <= iy + 1'b1;
                        ky <= ky + 1'b1;
                        if (ky == kernel-1'b1) begin
                            ky <= 0;
                            line <= oldest;
                            iy <= first_y;
                            row <= 0;
                            col <= col + 8'd2;
                            pixel <= pixel + (jump << 1);
                            column <= pixel + (jump << 1);
                            x_start <= x_start + (step <<< 1);
                            ix <= x_start + (step <<< 1);
                            if (final_pair) active <= 0;
                            if (rows < 12'(2*P)) pause_count <= 7'(2*P) - rows[6:0];
                        end
                    end
                end
            end
        end
    end

    zybo_tile #(.P(P), .DEPTH(DEPTH)) tile (
        .clk(clk), .rst(rst), .load(group_start), .dense(n == 4),
        .push(put_weight), .push_high(put_high), .high_data(high_data),
        .split_row((rows >> 1) + 12'(rows[0])), .data(data), .valid(issued), .first(row == 0), .last(final_row),
        .row(row), .x_read(x_read), .y_read(y_read), .ready_pair(ready_pair),
        .sum_x(sum_x), .sum_y(sum_y)
    );
`ifdef VERILATOR
    always @(posedge clk) if (!rst && issued) begin
        assert (row < 12'(DEPTH));
        assert (final_row == (turn == n-1 && c == c8-1 && kx == kx_last && ky == kernel-1));
    end
`endif
endmodule
