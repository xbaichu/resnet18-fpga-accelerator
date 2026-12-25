// Connected signed-INT8 Conv7x7 -> fixed BN/requant/ReLU -> maxpool3 frontend.
// Geometry is parameterized for focused verification; production geometry is
// C3x224x224 -> F64x56x56.
`timescale 1ns/1ps
module openeye_stem_frontend #(
  parameter integer WIDTH=224,HEIGHT=224,CHANNELS=3,FILTERS=64,KERNEL=7,STRIDE=2,
  parameter integer SHIFT=24,
  parameter integer CHANNEL_LANES=1,
  parameter integer REGISTERED_OPERANDS=0,
  localparam integer CONV_WIDTH=(WIDTH+STRIDE-1)/STRIDE,
  localparam integer CONV_HEIGHT=(HEIGHT+STRIDE-1)/STRIDE
) (
    output wire [3365:0] rgb_request,
    input wire [3191:0] rgb_response,
    output wire [1:0] shared_pair_image_read,
    output wire [23:0] shared_pair_image_address,
    input wire [335:0] shared_pair_image_data,
    output wire [1:0] shared_image_read,
    output wire [41:0] shared_image_write,
    output wire [23:0] shared_image_address,
    output wire shared_weight_read,
    output wire [20:0] shared_weight_write,
    output wire [8:0] shared_weight_address,
    output wire [55:0] shared_stem_data,
    input wire [335:0] shared_image_data,
    input wire [167:0] shared_weight_data,
  input wire clk_i,rst_ni,
  input wire image_write_i,weight_write_i,
  input wire [31:0] write_address_i,
  input wire [55:0] write_data_i,
  input wire coefficient_write_i,
  input wire [31:0] coefficient_address_i,
  input wire signed [63:0] multiplier_i,bias_i,
  input wire start_i,
  output wire command_ready_o,
  output wire valid_o,
  input wire ready_i,
  output wire [7:0] data_o, data1_o,
  output wire done_o,invalid_o
);
  // The MAC30 stem uses signed 17-bit multipliers and 30-bit biases.
  localparam integer STEM_MULT_BITS = 17, STEM_BIAS_BITS = 30;
  reg signed [STEM_MULT_BITS-1:0] multipliers[0:FILTERS-1];
  reg signed [STEM_BIAS_BITS-1:0] biases[0:FILTERS-1];
  wire coefficient_fits = multiplier_i[63:STEM_MULT_BITS] ==
                          {(64-STEM_MULT_BITS){multiplier_i[STEM_MULT_BITS-1]}} &&
                          bias_i[63:STEM_BIAS_BITS] ==
                          {(64-STEM_BIAS_BITS){bias_i[STEM_BIAS_BITS-1]}};
`ifndef SYNTHESIS
  initial if (CHANNELS*KERNEL*KERNEL > 255) $fatal(1, "MAC30 stem PSUM exceeds signed 23 bits");
`endif
  reg configuration_invalid;
  wire conv_command_ready,pool_command_ready,conv_valid,conv_ready;
  wire conv_done,conv_invalid,pool_invalid;
  wire signed [31:0] conv_data, conv_data1;
  wire [31:0] conv_filter,conv_x,conv_y;
  wire post_valid,post_ready,post_invalid;
  wire signed [63:0] post_data;
  assign command_ready_o=conv_command_ready && pool_command_ready;
  wire start_fire=start_i && command_ready_o;
  wire post_valid1,post_ready1,conv_ready1,post_invalid1,pool_invalid1;
  wire pool_command_ready1, valid1, done1;
  wire signed [63:0] post_data1;
  wire mismatch = (conv_ready!=conv_ready1) || (valid_o!=valid1) || (done_o!=done1);
  assign invalid_o=configuration_invalid || conv_invalid || pool_invalid || post_invalid ||
                   post_invalid1 || pool_invalid1 || mismatch;
  always @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni)configuration_invalid<=0;
    else begin
      if(start_i && !command_ready_o)configuration_invalid<=1;
      if(coefficient_write_i)begin
        if(!command_ready_o || coefficient_address_i>=FILTERS || !coefficient_fits)configuration_invalid<=1;
      end
    end
  end
  // Coefficient RAM contents persist across reset.
  always @(posedge clk_i) begin
    if(rst_ni && coefficient_write_i && command_ready_o && coefficient_address_i<FILTERS && coefficient_fits)begin
      multipliers[coefficient_address_i]<=multiplier_i[STEM_MULT_BITS-1:0];
      biases[coefficient_address_i]<=bias_i[STEM_BIAS_BITS-1:0];
    end
  end
  generate if(REGISTERED_OPERANDS!=0)begin:bram_parallel
  openeye_stem_conv_bram #(.WIDTH(WIDTH),.HEIGHT(HEIGHT),.CHANNELS(CHANNELS),
    .FILTERS(FILTERS),.KERNEL(KERNEL),.STRIDE(STRIDE),.CHANNEL_LANES(CHANNEL_LANES)) conv (
    .rgb_request,.rgb_response,
    .shared_pair_image_read(shared_pair_image_read),
    .shared_pair_image_address(shared_pair_image_address),
    .shared_pair_image_data(shared_pair_image_data),
    .shared_image_read(shared_image_read),
    .shared_image_write(shared_image_write),
    .shared_image_address(shared_image_address),
    .shared_weight_read(shared_weight_read),
    .shared_weight_write(shared_weight_write),
    .shared_weight_address(shared_weight_address),
    .shared_stem_data(shared_stem_data),
    .shared_image_data(shared_image_data),
    .shared_weight_data(shared_weight_data),
    .clk_i(clk_i),.rst_ni(rst_ni),.image_write_i(image_write_i),.weight_write_i(weight_write_i),
    .write_address_i(write_address_i),.write_data_i(write_data_i),.start_i(start_fire),
    .command_ready_o(conv_command_ready),.valid_o(conv_valid),.ready_i(conv_ready),.data_o(conv_data),.data1_o(conv_data1),
    .filter_o(conv_filter),.x_o(conv_x),.y_o(conv_y),.done_o(conv_done),.invalid_o(conv_invalid));
  end endgenerate
  openeye_postops_elastic #(.VALUE_BITS(23),.COEFFICIENT_BITS(STEM_MULT_BITS),
    .FIXED_SHIFT(SHIFT),.PACK_OUTPUT(1)) post (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(conv_valid),.ready_o(conv_ready),
    .residual_i(1'b0),.relu_i(1'b1),.value_i({{32{conv_data[31]}},conv_data}),
    .skip_i(64'sd0),.multiplier_i(64'(multipliers[conv_filter])),
    .bias_i(64'(biases[conv_filter])),
    .skip_multiplier_i(64'sd0),.shift_i(6'(SHIFT)),
    .valid_o(post_valid),.ready_i(post_ready),.data_o(post_data),.invalid_o(post_invalid));
  // The stream is FXY; one line spans Y, hence width=CONV_HEIGHT.
  openeye_maxpool3_stream #(.LINE_CAPACITY(CONV_HEIGHT+2)) pool (
    .clk_i(clk_i),.rst_ni(rst_ni),.start_i(start_fire),.command_ready_o(pool_command_ready),
    .width_i(16'(CONV_HEIGHT)),.height_i(16'(CONV_WIDTH)),.channels_i(16'(FILTERS/2)),
    .valid_i(post_valid),.ready_o(post_ready),.data_i(post_data[7:0]),
    .valid_o(valid_o),.ready_i(ready_i),.data_o(data_o),.done_o(done_o),.invalid_o(pool_invalid));
  openeye_postops_elastic #(.VALUE_BITS(23),.COEFFICIENT_BITS(STEM_MULT_BITS),
    .FIXED_SHIFT(SHIFT),.PACK_OUTPUT(1)) post_odd (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(conv_valid),.ready_o(conv_ready1),
    .residual_i(1'b0),.relu_i(1'b1),.value_i({{32{conv_data1[31]}},conv_data1}),
    .skip_i(64'sd0),.multiplier_i(64'(multipliers[conv_filter[5:0]+6'd1])),
    .bias_i(64'(biases[conv_filter[5:0]+6'd1])),
    .skip_multiplier_i(64'sd0),.shift_i(6'(SHIFT)),
    .valid_o(post_valid1),.ready_i(post_ready1),.data_o(post_data1),.invalid_o(post_invalid1));
  // The stream is FXY; one line spans Y, hence width=CONV_HEIGHT.
  openeye_maxpool3_stream #(.LINE_CAPACITY(CONV_HEIGHT+2)) pool_odd (
    .clk_i(clk_i),.rst_ni(rst_ni),.start_i(start_fire),.command_ready_o(pool_command_ready1),
    .width_i(16'(CONV_HEIGHT)),.height_i(16'(CONV_WIDTH)),.channels_i(16'(FILTERS/2)),
    .valid_i(post_valid1),.ready_o(post_ready1),.data_i(post_data1[7:0]),
    .valid_o(valid1),.ready_i(ready_i),.data_o(data1_o),.done_o(done1),.invalid_o(pool_invalid1));
endmodule
