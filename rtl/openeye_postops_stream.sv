// Fixed-point adapter after a complete, channel-accumulated OpenEye PSUM.
// Matches Domino runtime arithmetic: int64 affine/alignment, ties-to-even,
// signed [-127,127] saturation and optional signed ReLU. Four pipeline edges:
// affine/alignment -> round -> pinned af_cluster -> saturation. No backpressure
// in this bridge: caller must provide an always-ready sink. All coefficients
// are supplied per value; range/overflow is checked before ingress by the host.
`timescale 1ns/1ps
// RESOURCE_POSTOPS_GUARDED: specialize a verified domain, never clamp ingress.
module openeye_postops_stream #(
  parameter integer VALUE_BITS=64,SKIP_BITS=64,PACK_OUTPUT=0,FIXED_SHIFT=-1,COEFFICIENT_BITS=64 // RESOURCE_COEFFICIENTS
) (
  input wire clk_i, rst_ni, valid_i,
  input wire residual_i, relu_i,
  input wire signed [63:0] value_i, skip_i, multiplier_i, bias_i, skip_multiplier_i,
  input wire [5:0] shift_i,
  output reg valid_o,
  output wire signed [63:0] data_o,
  output reg invalid_o
);
  initial if(VALUE_BITS<2 || VALUE_BITS>64 || SKIP_BITS<2 || SKIP_BITS>64 || FIXED_SHIFT>63 || FIXED_SHIFT< -1)
    $fatal(1,"Unsupported post-op specialization");
  initial if(COEFFICIENT_BITS<2 || COEFFICIENT_BITS>64)$fatal(1,"Unsupported coefficient width");
  wire signed [COEFFICIENT_BITS-1:0] narrow_multiplier=multiplier_i[0+:COEFFICIENT_BITS];
  wire signed [COEFFICIENT_BITS-1:0] narrow_skip_multiplier=skip_multiplier_i[0+:COEFFICIENT_BITS];
  wire signed [VALUE_BITS-1:0] narrow_value=value_i[0+:VALUE_BITS];
  wire signed [SKIP_BITS-1:0] narrow_skip=skip_i[0+:SKIP_BITS];
  reg signed [63:0] output_full;
  reg signed [7:0] output_packed;
  assign data_o=PACK_OUTPUT!=0 ? {{56{output_packed[7]}},output_packed} : output_full;
  reg signed [VALUE_BITS-1:0] narrow_value_s0;
  reg signed [SKIP_BITS-1:0] narrow_skip_s0;
  reg signed [COEFFICIENT_BITS-1:0] narrow_multiplier_s0, narrow_skip_multiplier_s0;
  reg signed [63:0] bias_s0;
  reg [5:0] shift_s0;
  reg residual_s0, relu_s0, valid_s0;
  reg signed [63:0] wide_s1, round_s2;
  reg [5:0] shift_s1;
  wire [5:0] used_shift=FIXED_SHIFT>=0 ? 6'(FIXED_SHIFT) : shift_s1;
  reg relu_s1, relu_s2;
  reg valid_s1, valid_s2, valid_s3;
  wire [63:0] activation;
  reg signed [63:0] quotient;
  reg [63:0] mask, remainder, half;
  always @* begin
    quotient=wide_s1 >>> used_shift;
    mask=(64'd1 << used_shift)-1;
    remainder=$unsigned(wide_s1)&mask;
    half=64'd1 << (used_shift-1);
    if (used_shift!=0 && (remainder>half || (remainder==half && quotient[0])))
      quotient=quotient+1;
  end
  af_cluster #(.WIDTH(64),.DEPTH(1),.VECTOR_SIZE(1)) activation_stage (
    .clk_i(clk_i),.rst_ni(rst_ni),.relu_en_i(relu_s2),.data_i(round_s2),.data_o(activation));
  always @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      narrow_value_s0<=0;narrow_skip_s0<=0;narrow_multiplier_s0<=0;narrow_skip_multiplier_s0<=0;
      bias_s0<=0;shift_s0<=0;residual_s0<=0;relu_s0<=0;valid_s0<=0;
      wide_s1<=0;round_s2<=0;shift_s1<=0;relu_s1<=0;relu_s2<=0;
      valid_s1<=0;valid_s2<=0;valid_s3<=0;valid_o<=0;output_full<=0;output_packed<=0;invalid_o<=0;
    end else begin
      if(valid_i && (multiplier_i!={{(64-COEFFICIENT_BITS){narrow_multiplier[COEFFICIENT_BITS-1]}},narrow_multiplier} ||
         (residual_i && skip_multiplier_i!={{(64-COEFFICIENT_BITS){narrow_skip_multiplier[COEFFICIENT_BITS-1]}},narrow_skip_multiplier}) || value_i!={{(64-VALUE_BITS){narrow_value[VALUE_BITS-1]}},narrow_value} ||
         (residual_i && skip_i!={{(64-SKIP_BITS){narrow_skip[SKIP_BITS-1]}},narrow_skip}) ||
         (FIXED_SHIFT>=0 && shift_i!=6'(FIXED_SHIFT))))invalid_o<=1;
      valid_s0<=valid_i;residual_s0<=residual_i;relu_s0<=relu_i;shift_s0<=shift_i;
      narrow_value_s0<=narrow_value;narrow_skip_s0<=narrow_skip;
      narrow_multiplier_s0<=narrow_multiplier;narrow_skip_multiplier_s0<=narrow_skip_multiplier;
      bias_s0<=bias_i;
      valid_s1<=valid_s0;valid_s2<=valid_s1;valid_s3<=valid_s2;valid_o<=valid_s3;
      shift_s1<=shift_s0;relu_s1<=relu_s0;relu_s2<=relu_s1;
      if(residual_s0) wide_s1<=narrow_value_s0*narrow_multiplier_s0+narrow_skip_s0*narrow_skip_multiplier_s0;
      else wide_s1<=narrow_value_s0*narrow_multiplier_s0+bias_s0;
      round_s2<=quotient;
      if(PACK_OUTPUT!=0)begin
        if($signed(activation)>64'sd127) output_packed<=127;
        else if($signed(activation)<-64'sd127) output_packed<=-127;
        else output_packed<=activation[7:0];
      end else begin
        if($signed(activation)>64'sd127) output_full<=127;
        else if($signed(activation)<-64'sd127) output_full<=-127;
        else output_full<=activation;
      end
    end
  end
endmodule
