// Three signed 24-bit slots per UltraRAM row. Write only the selected slot.
// The partition uses address bits in place of a divide by three.
(* keep_hierarchy = "yes" *) module openeye_packed_accumulator_uram #(
  parameter integer WORDS = 200704,
  localparam integer ADDRESS_BITS = $clog2(WORDS),
  localparam integer FIRST_LANE_WORDS = 1 << (ADDRESS_BITS - 2),
  localparam integer ROWS = WORDS - 2 * FIRST_LANE_WORDS,
  localparam integer ROW_ADDRESS_BITS = $clog2(ROWS)
) (
  input wire clk_i, read_i, read2_i, write_i,
  input wire [ADDRESS_BITS-1:0] read_address_i, read2_address_i, write_address_i,
  input wire [23:0] data_i,
  output reg [23:0] data_o, data1_o
);
  (* ram_style = "ultra", cascade_height = 1 *) reg [71:0] memory [0:ROWS-1];
  reg [71:0] read_word_q, read2_word_q;
  reg [1:0] read_lane_q, read2_lane_q;

  wire [ADDRESS_BITS-2:0] read_row = read_address_i[ADDRESS_BITS-1] ?
      read_address_i[ADDRESS_BITS-2:0] : {1'b0, read_address_i[ADDRESS_BITS-3:0]};
  wire [ADDRESS_BITS-1:0] port_b_addr = write_i ? write_address_i : read2_address_i;
  wire [ADDRESS_BITS-2:0] port_b_row = port_b_addr[ADDRESS_BITS-1] ?
      port_b_addr[ADDRESS_BITS-2:0] : {1'b0, port_b_addr[ADDRESS_BITS-3:0]};
  wire [1:0] read_lane = read_address_i[ADDRESS_BITS-1] ? 2'd2 : {1'b0, read_address_i[ADDRESS_BITS-2]};
  wire [1:0] port_b_lane = port_b_addr[ADDRESS_BITS-1] ? 2'd2 : {1'b0, port_b_addr[ADDRESS_BITS-2]};
  wire [8:0] write_mask = write_i ? (port_b_lane == 2'd0 ? 9'b000_000_111 :
                                     port_b_lane == 2'd1 ? 9'b000_111_000 : 9'b111_000_000) : 9'b0;
  wire [71:0] data_b = {3{data_i}};

  always @(posedge clk_i) begin
    if (read_i) begin
      read_word_q <= memory[ROW_ADDRESS_BITS'(read_row)];
      read_lane_q <= read_lane;
    end
  end

  always @(posedge clk_i) begin
    if (read2_i || write_i) begin
      for (integer byte_lane = 0; byte_lane < 9; byte_lane = byte_lane + 1)
        if (write_mask[byte_lane])
          memory[ROW_ADDRESS_BITS'(port_b_row)][byte_lane*8+:8] <= data_b[byte_lane*8+:8];
      if (!(|write_mask))
        read2_word_q <= memory[ROW_ADDRESS_BITS'(port_b_row)];
    end
  end

  always @(posedge clk_i) begin
    if (read2_i && !write_i)
      read2_lane_q <= port_b_lane;
  end

  always @* begin
    case (read_lane_q)
      2'd0: data_o = read_word_q[23:0];
      2'd1: data_o = read_word_q[47:24];
      default: data_o = read_word_q[71:48];
    endcase
    case (read2_lane_q)
      2'd0: data1_o = read2_word_q[23:0];
      2'd1: data1_o = read2_word_q[47:24];
      default: data1_o = read2_word_q[71:48];
    endcase
  end
endmodule
