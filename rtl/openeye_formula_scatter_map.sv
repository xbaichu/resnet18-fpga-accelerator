// The MAC20 6,144-row schedule uses eleven enumerated output geometries.
// For convolution, each valid position is base + ((filter * H + x) * H + y).
module openeye_formula_scatter_map (
    input wire clk_i,
    input wire rst_ni,
    input wire request_i,
    input wire [3:0] template_i,
    input wire [7:0] block_i,
    input wire [5:0] word_index_i,
    input wire [17:0] filter_base_i,
    output reg valid_o,
    output reg error_o,
    output reg [31:0] lane0_o,
    output reg [31:0] lane1_o
);
    localparam [31:0] UNMAPPED = 32'hffffffff;
    reg [1:0] height_shift;
    reg wide, outside, empty_block;
    reg [4:0] width;
    reg [1:0] trim;
    reg [5:0] x_start, y;
    reg [3:0] first_filter;

    always @* begin
        height_shift = 0;
        wide = 0;
        outside = 0;
        empty_block = 0;
        width = 0;
        trim = 0;
        x_start = 0;
        y = 0;
        first_filter = 0;
        case (template_i)
            0, 1, 2: begin
                height_shift = 3;
                wide = 1;
                outside = block_i >= 224;
                width = template_i == 2 ? 16 : 20;
                trim = template_i == 0 ? 0 : 2;
                x_start = template_i == 0 ? 0 : template_i == 1 ? 20 : 40;
                y = block_i[7:2];
                first_filter = {block_i[1:0], 2'b0};
            end
            3, 4, 5: begin
                height_shift = 2;
                outside = block_i >= 56;
                width = template_i == 5 ? 8 : 10;
                trim = template_i == 3 ? 0 : 1;
                x_start = template_i == 3 ? 0 : template_i == 4 ? 10 : 20;
                y = block_i[6:1];
                first_filter = {block_i[0], 3'b0};
            end
            6: begin
                height_shift = 2;
                wide = 1;
                outside = block_i >= 224;
                width = block_i[2] ? 4 : 24;
                x_start = block_i[2] ? 24 : 0;
                y = {1'b0, block_i[7:3]};
                first_filter = {block_i[1:0], 2'b0};
            end
            7, 8: begin
                height_shift = 1;
                wide = 1;
                outside = block_i >= (template_i == 7 ? 64 : 56);
                empty_block = block_i >= 56;
                width = 14;
                y = block_i[7:2];
                first_filter = {block_i[1:0], 2'b0};
            end
            9: begin
                outside = block_i >= 16;
                empty_block = block_i >= 14;
                width = 7;
                y = block_i[6:1];
                first_filter = {block_i[0], 3'b0};
            end
            10: outside = block_i != 0;
            default: outside = 1;
        endcase
    end

    // Each filter occupies 12 or 24 consecutive lanes in a block.
    wire [5:0] short_word = wide ? {1'b0, word_index_i[5:1]} : word_index_i;
    reg [2:0] filter_index;
    reg [5:0] short_start;
    always @* begin
        if      (short_word >= 42) begin filter_index = 7; short_start = 42; end
        else if (short_word >= 36) begin filter_index = 6; short_start = 36; end
        else if (short_word >= 30) begin filter_index = 5; short_start = 30; end
        else if (short_word >= 24) begin filter_index = 4; short_start = 24; end
        else if (short_word >= 18) begin filter_index = 3; short_start = 18; end
        else if (short_word >= 12) begin filter_index = 2; short_start = 12; end
        else if (short_word >= 6)  begin filter_index = 1; short_start = 6; end
        else                       begin filter_index = 0; short_start = 0; end
    end

    wire [5:0] filter_start_word = wide ? {short_start[4:0], 1'b0} : short_start;
    wire [5:0] within_filter = word_index_i - filter_start_word;
    wire [4:0] rank0 = {within_filter[3:0], 1'b0};
    wire [4:0] rank1 = {within_filter[3:0], 1'b1};
    wire [4:0] stop = width + {3'b0, trim};
    wire [3:0] filter = first_filter + {1'b0, filter_index};
    wire [9:0] filter_times_7 = {3'b0, filter, 3'b0} - {6'b0, filter};
    wire [9:0] x = {4'b0, x_start} + {5'b0, rank0} - {8'b0, trim};
    wire [9:0] flattened_x = (filter_times_7 << height_shift) + x;
    wire linear = template_i == 10;

    reg [9:0] flat_s1;
    reg [1:0] shift_s1;
    reg [5:0] row_s1;
    reg [17:0] base_s1, base_s2;
    reg [2:0] logit_s1;
    reg [15:0] local_s2;
    reg [5:0] height_s2;
    reg valid_s1, valid_s2, error_s1, error_s2, linear_s1;
    reg [1:0] active_s1, active_s2;
    wire [15:0] flat_times_7 = {3'b0, flat_s1, 3'b0} - {6'b0, flat_s1};
    wire [18:0] absolute0 = {1'b0, base_s2} + {3'b0, local_s2};
    wire [18:0] absolute1 = absolute0 + {13'b0, height_s2};
    wire bad_address = (active_s2[0] && absolute0 >= 19'd200704)
                     || (active_s2[1] && absolute1 >= 19'd200704);

    always @(posedge clk_i) begin
        if (!rst_ni) begin
            valid_s1 <= 0;
            valid_s2 <= 0;
            valid_o <= 0;
            error_o <= 0;
            lane0_o <= UNMAPPED;
            lane1_o <= UNMAPPED;
        end else begin
            valid_s1 <= request_i;
            error_s1 <= outside || word_index_i >= 48;
            active_s1[0] <= linear ? word_index_i < 8 :
                !empty_block && rank0 >= {3'b0, trim} && rank0 < stop;
            active_s1[1] <= !linear && !empty_block && rank1 >= {3'b0, trim} && rank1 < stop;
            flat_s1 <= flattened_x;
            shift_s1 <= height_shift;
            row_s1 <= y;
            base_s1 <= filter_base_i;
            linear_s1 <= linear;
            logit_s1 <= {word_index_i[0], word_index_i[2:1]};

            valid_s2 <= valid_s1;
            error_s2 <= error_s1;
            active_s2 <= active_s1;
            base_s2 <= base_s1;
            local_s2 <= linear_s1 ? {13'b0, logit_s1} :
                        (flat_times_7 << shift_s1) + {10'b0, row_s1};
            height_s2 <= 6'd7 << shift_s1;

            valid_o <= valid_s2;
            error_o <= valid_s2 && (error_s2 || bad_address);
            lane0_o <= valid_s2 && !error_s2 && !bad_address && active_s2[0]
                       ? {13'b0, absolute0} : UNMAPPED;
            lane1_o <= valid_s2 && !error_s2 && !bad_address && active_s2[1]
                       ? {13'b0, absolute1} : UNMAPPED;
        end
    end
endmodule
