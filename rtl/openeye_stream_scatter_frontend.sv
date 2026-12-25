`timescale 1ns/1ps
// Preserve continuous DMA ready for the complete admitted command. The
// address generator and raw data cross the same three register stages.
module openeye_stream_scatter_frontend (
    input wire clk_i, rst_ni, start_i,
    input wire [31:0] frame_words_i,
    input wire [3:0] template_i,
    input wire [17:0] filter_base_i,
    input wire [13:0] compact_words_i,
    input wire [7:0] compact_block_i,
    input wire [5:0] compact_slot_i,
    input wire native_last_i,
    input wire valid_i,
    input wire [63:0] data_i,
    input wire sink_ready_i,
    output wire command_ready_o, ready_o, word_valid_o,
    output wire [41:0] word_o,
    output wire [31:0] lane0_o, lane1_o,
    output reg done_o, invalid_o
);
    reg active, receiving;
    reg [13:0] words_left;
    reg [3:0] template_id;
    reg [17:0] filter_base;
    reg [7:0] block_index;
    reg [5:0] slot;
    reg [2:0] lasts;
    reg [41:0] data_pipe [3];
    wire compact = |compact_words_i;
    wire capture = valid_i && ready_o;
    wire capture_last = capture && words_left == 1;
    wire map_error;
    reg [13:0] expected_words;

    always @* begin
        case (template_i)
            0, 1, 2, 6: expected_words = 10752;
            3, 4, 5, 8: expected_words = 2688;
            7: expected_words = 3072;
            9: expected_words = 768;
            10: expected_words = 8;
            default: expected_words = 0;
        endcase
    end
    assign command_ready_o = !active && !invalid_o;
    assign ready_o = receiving;
    assign word_o = data_pipe[2];

    openeye_formula_scatter_map addresses (
        .clk_i(clk_i), .rst_ni(rst_ni), .request_i(capture),
        .template_i(template_id), .block_i(compact ? compact_block_i : block_index),
        .word_index_i(compact ? compact_slot_i : slot),
        .filter_base_i(filter_base), .valid_o(word_valid_o), .error_o(map_error),
        .lane0_o(lane0_o), .lane1_o(lane1_o)
    );
    always @(posedge clk_i) begin
        data_pipe[0] <= {data_i[52:32], data_i[20:0]};
        data_pipe[1] <= data_pipe[0];
        data_pipe[2] <= data_pipe[1];
    end
    always @(posedge clk_i) begin
        if (!rst_ni) begin
            active <= 0;
            receiving <= 0;
            words_left <= 0;
            template_id <= 0;
            filter_base <= 0;
            block_index <= 0;
            slot <= 0;
            lasts <= 0;
            done_o <= 0;
            invalid_o <= 0;
        end else begin
            lasts <= {lasts[1:0], capture_last};
            if (start_i) begin
                if (!command_ready_o || expected_words == 0 || frame_words_i != {18'b0, expected_words})
                    invalid_o <= 1;
                else begin
                    active <= 1;
                    receiving <= 1;
                    words_left <= compact ? compact_words_i : expected_words;
                    template_id <= template_i;
                    filter_base <= filter_base_i;
                    block_index <= 0;
                    slot <= 0;
                    done_o <= 0;
                end
            end
            if (capture) begin
                if (native_last_i != capture_last) invalid_o <= 1;
                words_left <= words_left - 1'b1;
                if (capture_last) receiving <= 0;
                if (slot == 47) begin
                    slot <= 0;
                    block_index <= block_index + 1'b1;
                end else slot <= slot + 1'b1;
                if (data_i[31:21] != {11{data_i[20]}} || data_i[63:53] != {11{data_i[52]}})
                    invalid_o <= 1;
            end
            if (word_valid_o) begin
                // A stalled scatter is a contract violation. Upstream ready
                // stays high so native DMA never observes mid-command throttling.
                if (!active || !sink_ready_i || map_error) invalid_o <= 1;
                if (lasts[2] && active && sink_ready_i && !map_error) begin
                    active <= 0;
                    done_o <= 1;
                end
            end
        end
    end
endmodule
