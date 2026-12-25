// One synchronous read and one write per bank. No memory reset, so FPGA
// block RAM inference can preserve the original one-cycle read contract.
module openeye_scratch_bank #(
  parameter integer DATA_BITS = 8,
  parameter integer DEPTH = 200704,
  parameter integer ADDRESS_BITS = DEPTH > 1 ? $clog2(DEPTH) : 1
) (
  input wire clk_i,
  input wire read_i, write_i,
  input wire [ADDRESS_BITS-1:0] read_address_i, write_address_i,
  input wire [DATA_BITS-1:0] data_i,
  output reg [DATA_BITS-1:0] data_o
);
  (* ram_style = "block" *) reg [DATA_BITS-1:0] memory [0:DEPTH-1];
  always @(posedge clk_i) begin
    if (read_i) data_o <= memory[read_address_i];
    if (write_i) memory[write_address_i] <= data_i;
  end
endmodule
