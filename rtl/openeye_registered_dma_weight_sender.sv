`timescale 1ns/1ps
// The source authorizes bypass only between two consecutive words in the
// native GET_WGHT region. The OpenEye ingress itself is unchanged.
module openeye_registered_dma_weight_sender (
    input wire clk_i, rst_ni,
    input wire valid_i, burst_next_i,
    output wire ready_o,
    input wire [63:0] data_i,
    output wire enable_dma_o,
    output wire [63:0] data_dma_o,
    input wire ready_dma_i,
    output wire accepted_o, pending_o
);
    localparam [1:0] EMPTY = 0, PULSE = 1, ACK = 2;
    reg [1:0] state;
    reg [63:0] payload;
    wire bypass = accepted_o && valid_i && burst_next_i;

    assign accepted_o = state == ACK && ready_dma_i;
    assign ready_o = state == EMPTY || accepted_o;
    assign pending_o = state != EMPTY;
    assign enable_dma_o = state == PULSE || bypass;
    assign data_dma_o = bypass ? data_i : payload;

    always @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            state <= EMPTY;
            payload <= 0;
        end else begin
            case (state)
                EMPTY: if (valid_i) begin
                    payload <= data_i;
                    state <= PULSE;
                end
                PULSE: state <= ACK;
                ACK: if (!ready_dma_i) state <= PULSE;
                     else if (valid_i) begin
                         payload <= data_i;
                         state <= bypass ? ACK : PULSE;
                     end else state <= EMPTY;
                default: state <= EMPTY;
            endcase
        end
    end
endmodule
