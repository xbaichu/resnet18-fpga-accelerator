// INT32 FC PSUM -> signed INT64 Q40 logit. No INT8 clamp or ReLU at logits.
// Coefficients are frozen model setup; m=round(scale*2^40), b=round(bias*2^40).
`timescale 1ns/1ps
module openeye_logit_affine_stream #(
  parameter bit BOUNDED_MAC30 = 0
) (
  input wire clk_i,rst_ni,valid_i,
  output wire ready_o,
  input wire signed [31:0] data_i,
  input wire signed [63:0] multiplier_i,bias_i,
  output reg valid_o,
  input wire ready_i,
  output reg signed [63:0] data_o,
  output reg invalid_o
);
  wire signed [63:0] result;
  wire overflow;
  if (BOUNDED_MAC30) begin : bounded
    // A 512-term signed INT8 dot product fits signed 25 bits. A checked
    // MAC30 program supplies the 30-bit multiplier and 37-bit bias.
    wire signed [24:0] data = data_i[24:0];
    wire signed [17:0] multiplier_low = {1'b0, multiplier_i[16:0]};
    wire signed [12:0] multiplier_high = multiplier_i[29:17];
    wire signed [36:0] bias = bias_i[36:0];
    wire signed [43:0] low_and_bias = data * multiplier_low + $signed({{7{bias[36]}}, bias});
    wire signed [37:0] high_product = data * multiplier_high;
    wire signed [55:0] sum = {{12{low_and_bias[43]}}, low_and_bias} +
                            {high_product[37], high_product, 17'b0};
    assign result = {{8{sum[55]}}, sum};
    assign overflow = data_i[31:25] != {7{data[24]}} ||
                      multiplier_i[63:30] != {34{multiplier_high[12]}} ||
                      bias_i[63:37] != {27{bias[36]}};
  end else begin : general
    wire signed [95:0] product = data_i * multiplier_i;
    wire signed [95:0] sum = product + {{32{bias_i[63]}}, bias_i};
    assign result = sum[63:0];
    assign overflow = sum[95:63] != {33{sum[63]}};
  end
  assign ready_o=!valid_o || ready_i;
  always @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin valid_o<=0;data_o<=0;invalid_o<=0;end
    else begin
      if(valid_o && ready_i)valid_o<=0;
      if(valid_i && ready_o)begin
        if(overflow)invalid_o<=1;
        valid_o<=1;data_o<=result;
      end
    end
  end
endmodule
