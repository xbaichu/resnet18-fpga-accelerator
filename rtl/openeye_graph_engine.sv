// Clocked microprogram controller for the full network.
// No host tensor arithmetic: DMA activation fields read live scratch memory;
// raw OpenEye outputs scatter/add into INT32 PSUM memory; affine, residual,
// GAP and logits execute actual RTL. Model/program ROM setup is external.
// Scratch memory has one synchronous read and one write port. Mapping ROMs
// contain addresses/validity only, never golden tensor values.
`timescale 1ns/1ps
module openeye_graph_engine #(
  parameter integer PARALLEL_RESIDUAL_READ=0,
  parameter integer FRAME_CAPACITY=65536,
  parameter integer FRAME_LANE_BITS=32,POSTOPS_RESOURCE=0, // RESOURCE_ENGINE
  parameter integer POSTOPS_PIPELINED=0,
  parameter integer POSTOPS_FIFO_DEPTH=8,
  parameter integer INDEX_COUNTERS=0,
  parameter integer FAST_SCATTER=0,
  parameter integer SCATTER_PIPELINED=0,
  parameter integer FRAME_REGISTERED_READ=0,
  parameter integer GAP_SERIAL_DIVIDE=0,
  parameter integer ACTIVATION_PIPELINED_READ=0,
  parameter integer DMA_ACK_REFILL=0,
  parameter integer ACTIVATION_CURSOR_ADDRESS=0,
  parameter integer ACTIVATION_NATIVE_ONLY=0,
  parameter integer ACTIVATION_BOUNDED_GEOMETRY=0
) (
  input wire [3365:0] rgb_request,
  output wire [3191:0] rgb_response,
  input wire stem_phase,
  input wire clk_i,rst_ni,start_i,
    output wire [11:0] fetch_address,
    output wire [12:0] scale_address,
    output wire want_weight,
  output wire [21:0] spatial_weight_address,
  input wire expanded_i, weight_valid_i,
  input wire [63:0] spatial_weight_data,
  input wire [23:0] adjacent_data,
  input wire rank_enable_i, rank3_enable_i, dense4_enable_i, cache_valid_i, cache_region_i,
  output wire cache_fill_o, cache_small_o, cache_tiny_o, cache_micro_o, cache_region_o, cache_read_o,
  output wire [15:0] cache_address_o,
  output wire adjacent_read,
  output wire [19:0] adjacent_base,
  output wire [11:0] adjacent_plane,
  output wire command_ready_o,
  output reg [31:0] instruction_address_o,
  input wire [1023:0] instruction_i,
  output wire [31:0] packet_address_o,
  input wire [63:0] packet_data_i,
  output wire [31:0] coefficient_address_o,
  input wire signed [63:0] coefficient_multiplier_i,coefficient_bias_i,
  output reg memory_read_o,memory_write_o,
  output reg [31:0] memory_address_o, memory_write_address_o,
  input wire post_write_ready_i,
  input wire signed [63:0] memory_data_i,
  output wire scratch_skip_read_o,
  output wire [31:0] scratch_skip_address_o,
  input wire signed [63:0] scratch_skip_data_i,
  output reg signed [63:0] memory_data_o,
  output wire memory_read_pair_o,
  output wire memory_write_pair_o,
  input wire [7:0] memory_data1_i,
  output wire [7:0] memory_data1_o,
  output wire enable_dma_o,
  output wire [63:0] data_dma_o,
  output wire [3:0] compact_template_o,
  input wire [13:0] compact_words_i,
  input wire [7:0] compact_block_i,
  input wire [5:0] compact_slot_i,
  input wire native_last_i,
  input wire ready_dma_i,core_valid_i,
  input wire [63:0] core_data_i,
  output wire core_ready_o,
  output reg done_o,invalid_o,
  output reg instruction_done_o,
  output reg [31:0] completed_instruction_o,
  output reg [31:0] accepted_words_o,raw_words_o,
  output reg [63:0] elapsed_cycles_o, output wire logit_phase_o
);
  // Word fields:0op,1.. operation arguments. DMA uses1packetbase,2words,
  // 3iactoffset,4iactwords,5rawmapbase,6rawwords,7accumulatorbase,8groupindex,
  // 9..20 activation encoder descriptor,21finalgroupcount.
  // AFFINE:1src,2dst,3count,4coeffbase,5pixels,6relu,7shift.
  // RESIDUAL:1src,2dst,3count,4coeffbase,5unused,6skipbase,7shift.
  // GAP:1src,2dst,3count,4pixels. LOGIT:1src,2dst,3count,4coeffbase.
  localparam integer IDLE=0,FETCH=1,DMA_START=2,DMA_FEED=3,DMA_WAIT=4,
    SCATTER=5,ACC_READ=6,ACC_WRITE=7,SCAN_READ=8,SCAN_WAIT=9,
    SKIP_READ=10,SKIP_WAIT=11,POST_SEND=12,POST_WAIT=13,STORE=14,
    GAP_SEND=15,GAP_WAIT=16,LOGIT_SEND=17,LOGIT_WAIT=18,NEXT=19,FUSED_COEFF=20;
  reg [4:0] state;
  reg post_response_valid, post_response_pair;
  // Five identity blocks read the shortcut from A. Three downsample
  // blocks stream the projection while reading the saved conv2 from B.
  // Preserve both rounding operations and overwrite A only on retirement.
  reg fusible;

  function automatic signed [26:0] encode_scale(input signed [63:0] v);
    encode_scale = {v[25] ^ (v[63:26] != {38{v[25]}}),v[25:0]};
  endfunction
  reg signed [26:0] fused_main_scale, fused_shortcut_scale;
`ifndef SYNTHESIS
  reg signed [63:0] reference_main, reference_shortcut;
  integer scale_checks=0;
  always @(posedge clk_i) if (rst_ni) begin
    if (state==FUSED_COEFF) begin
      reference_main <= projection_fused ? coefficient_bias_i : coefficient_multiplier_i;
      reference_shortcut <= projection_fused ? coefficient_multiplier_i : coefficient_bias_i;
    end
    if(fused_active && post_output_fire) begin
      if (reference_main !== $signed(fused_main_scale) ||
          reference_shortcut !== $signed(fused_shortcut_scale))
        $fatal(1,"Changed in-range fused operand");
      scale_checks = scale_checks + (post_out_pair ? 2 : 1);
    end
  end
  final $display("SCALE_CHECK count=%0d",scale_checks);
`endif
  function automatic [12:0] decode_fused_coeff(input [11:0] ip_in);
      case (ip_in)
          12'd25: decode_fused_coeff = 13'd128;
          12'd52: decode_fused_coeff = 13'd257;
          12'd120: decode_fused_coeff = 13'd642;
          12'd155: decode_fused_coeff = 13'd899;
          12'd287: decode_fused_coeff = 13'd1668;
          12'd934: decode_fused_coeff = 13'd3718;
          12'd418: decode_fused_coeff = 13'd2181;
          12'd1449: decode_fused_coeff = 13'd4743;
          default: decode_fused_coeff = 13'd0;
      endcase
  endfunction
  reg [12:0] fused_coeff_index;
  wire fused_active = fusible && op==2;
  reg [1023:0] instruction;
  localparam [1023:0] ADMITTED_INSTRUCTION_BITS = 1024'h00000000000000000000000000000000000000000000000000003fff0003fff80000000f000000030000000c00000000000000000000003f0000001f000000360000003f0000003f000001c0000003c00000003f0000003f000620000000000700031018000c6f89001ffff500003fff0003fffa000f7fff003fffff00000007;
  wire [1023:0] admitted_instruction = instruction_i & ADMITTED_INSTRUCTION_BITS;
`ifndef SYNTHESIS
  always @(posedge clk_i)
    if (rst_ni && state == FETCH && (instruction_i & ~(ADMITTED_INSTRUCTION_BITS | (instruction_i[1023] ? (1024'h873fffff << 992) : 1024'b0))) !== 1024'b0)
      $fatal(1,"Instruction uses bits outside the admitted MAC20 microprogram");
`endif
  assign compact_template_o = instruction[736+:4];
  wire [31:0] op=instruction[0+:32];
  assign logit_phase_o = op == 5;
  wire [31:0] a1=instruction[32+:32],a2=instruction[64+:32],a3=instruction[96+:32];
  wire [31:0] a4=instruction[128+:32],a5=instruction[160+:32],a6=instruction[192+:32],a7=instruction[224+:32],a8=instruction[256+:32];
  reg [31:0] sent,index,output_index;
  reg [31:0] pixel_index,channel_index;
  reg signed [63:0] value,skip_value,store_value;
  reg [31:0] destination;
  reg frame_start,encoder_start;
  wire frame_ready,frame_valid,frame_done,frame_invalid;
  wire [41:0] frame_data;
  wire [31:0] map_data_i, map_data1_i;
  wire dual_ready,dual_error;
  wire [1:0] dual_active={map_data1_i!=32'hffffffff, map_data_i!=32'hffffffff};
  wire dual_word=frame_valid;
  wire dual_scan=(op==2 || op==5) && a1==200704;
  wire signed [23:0] dual_value, dual_value1;
  wire [1:0] scatter_bank_bit;
  // H4: Pre-decode static layer geometry from fetch_address one cycle early and register it,
  // severing the 18-LUT-level combinational fanout from instruction_address_o into spatial/pair[*].
  reg [11:0] dec_stop_ip;
  reg [21:0] dec_rom_base;
  reg [19:0] dec_source_base;
  reg [9:0] dec_filters;
  reg [5:0] dec_ih, dec_oh;
  reg [3:0] dec_groups;
  reg dec_kernel3, dec_stride2;
  reg [2:0] dec_retained;
  reg [11:0] stop_ip;
  reg [21:0] rom_base_r;
  reg [19:0] source_base;
  reg [9:0] filters;
  reg [5:0] ih, oh;
  reg [3:0] groups;
  reg kernel3, stride2, spatial_site, pair_projection_r, pair_readback_r;
  reg [2:0] retained_r;
  wire [11:0] predecode_ip = (state==IDLE) ? 12'd0 :
                             (spatial_site ? stop_ip : instruction_address_o[11:0] + (fused_active ? 12'd2 : 12'd1));
  always @* begin
    dec_retained=3'd4; dec_stop_ip=12'd0; dec_rom_base=22'd0; dec_source_base=20'd0;
    dec_filters=10'd0; dec_ih=6'd0; dec_oh=6'd0; dec_groups=4'd0; dec_kernel3=1'b0; dec_stride2=1'b0;
    case(predecode_ip)
      12'd0: begin dec_stop_ip=12; dec_rom_base=expanded_i ? 0 : 0; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=56; dec_oh=56; dec_filters=64; dec_groups=1; dec_kernel3=1; dec_stride2=0; end
      12'd13: begin dec_stop_ip=25; dec_rom_base=expanded_i ? 4608 : 3168; dec_retained=expanded_i ? 4 : 2; dec_source_base=401408; dec_ih=56; dec_oh=56; dec_filters=64; dec_groups=1; dec_kernel3=1; dec_stride2=0; end
      12'd27: begin dec_stop_ip=39; dec_rom_base=expanded_i ? 9216 : 5886; dec_retained=expanded_i ? 4 : 2; dec_source_base=0; dec_ih=56; dec_oh=56; dec_filters=64; dec_groups=1; dec_kernel3=1; dec_stride2=0; end
      12'd40: begin dec_stop_ip=52; dec_rom_base=expanded_i ? 13824 : 8501; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=56; dec_oh=56; dec_filters=64; dec_groups=1; dec_kernel3=1; dec_stride2=0; end
      12'd54: begin dec_stop_ip=78; dec_rom_base=expanded_i ? 18432 : 12238; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=56; dec_oh=28; dec_filters=128; dec_groups=1; dec_kernel3=1; dec_stride2=1; end
      12'd79: begin dec_stop_ip=95; dec_rom_base=expanded_i ? 27648 : 19852; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=28; dec_oh=28; dec_filters=128; dec_groups=2; dec_kernel3=1; dec_stride2=0; end
      12'd96: begin dec_stop_ip=120; dec_rom_base=expanded_i ? 46080 : 32898; dec_retained=expanded_i ? 4 : 4; dec_source_base=0; dec_ih=56; dec_oh=28; dec_filters=128; dec_groups=1; dec_kernel3=0; dec_stride2=1; end
      12'd122: begin dec_stop_ip=138; dec_rom_base=expanded_i ? 47104 : 33922; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=28; dec_oh=28; dec_filters=128; dec_groups=2; dec_kernel3=1; dec_stride2=0; end
      12'd139: begin dec_stop_ip=155; dec_rom_base=expanded_i ? 65536 : 47116; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=28; dec_oh=28; dec_filters=128; dec_groups=2; dec_kernel3=1; dec_stride2=0; end
      12'd157: begin dec_stop_ip=189; dec_rom_base=expanded_i ? 83968 : 60406; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=28; dec_oh=14; dec_filters=256; dec_groups=2; dec_kernel3=1; dec_stride2=1; end
      12'd190: begin dec_stop_ip=254; dec_rom_base=expanded_i ? 120832 : 86159; dec_retained=expanded_i ? 4 : 2; dec_source_base=401408; dec_ih=14; dec_oh=14; dec_filters=256; dec_groups=4; dec_kernel3=1; dec_stride2=0; end
      12'd255: begin dec_stop_ip=287; dec_rom_base=expanded_i ? 194560 : 126458; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=28; dec_oh=14; dec_filters=256; dec_groups=2; dec_kernel3=0; dec_stride2=1; end
      12'd289: begin dec_stop_ip=353; dec_rom_base=expanded_i ? 198656 : 130042; dec_retained=expanded_i ? 4 : 2; dec_source_base=0; dec_ih=14; dec_oh=14; dec_filters=256; dec_groups=4; dec_kernel3=1; dec_stride2=0; end
      12'd354: begin dec_stop_ip=418; dec_rom_base=expanded_i ? 272384 : 170076; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=14; dec_oh=14; dec_filters=256; dec_groups=4; dec_kernel3=1; dec_stride2=0; end
      12'd420: begin dec_stop_ip=548; dec_rom_base=expanded_i ? 346112 : 218857; dec_retained=expanded_i ? 4 : 4; dec_source_base=0; dec_ih=14; dec_oh=7; dec_filters=512; dec_groups=4; dec_kernel3=1; dec_stride2=1; end
      12'd549: begin dec_stop_ip=805; dec_rom_base=expanded_i ? 493568 : 366313; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=7; dec_oh=7; dec_filters=512; dec_groups=8; dec_kernel3=1; dec_stride2=0; end
      12'd806: begin dec_stop_ip=934; dec_rom_base=expanded_i ? 788480 : 553340; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=14; dec_oh=7; dec_filters=512; dec_groups=4; dec_kernel3=0; dec_stride2=1; end
      12'd936: begin dec_stop_ip=1192; dec_rom_base=expanded_i ? 804864 : 567676; dec_retained=expanded_i ? 4 : 3; dec_source_base=0; dec_ih=7; dec_oh=7; dec_filters=512; dec_groups=8; dec_kernel3=1; dec_stride2=0; end
      12'd1193: begin dec_stop_ip=1449; dec_rom_base=expanded_i ? 1099776 : 760796; dec_retained=expanded_i ? 4 : 3; dec_source_base=401408; dec_ih=7; dec_oh=7; dec_filters=512; dec_groups=8; dec_kernel3=1; dec_stride2=0; end
      12'd1452: begin dec_stop_ip=2452; dec_rom_base=expanded_i ? 1394688 : 948457; dec_retained=expanded_i ? 4 : 4; dec_source_base=401408; dec_ih=1; dec_oh=1; dec_filters=1000; dec_groups=8; dec_kernel3=0; dec_stride2=0; end
      default: begin end
    endcase
  end
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      stop_ip<=12'd0; rom_base_r<=22'd0; source_base<=20'd0; filters<=10'd0;
      ih<=6'd0; oh<=6'd0; groups<=4'd0; kernel3<=1'b0; stride2<=1'b0;
      spatial_site<=1'b0; retained_r<=3'd4; fused_coeff_index<=13'd0;
      pair_projection_r<=1'b0; pair_readback_r<=1'b0;
    end else if ((state==IDLE && start_i) || state==NEXT) begin
      stop_ip<=dec_stop_ip; rom_base_r<=dec_rom_base; source_base<=dec_source_base;
      filters<=dec_filters; ih<=dec_ih; oh<=dec_oh; groups<=dec_groups;
      kernel3<=dec_kernel3; stride2<=dec_stride2; spatial_site<=|dec_stop_ip;
      retained_r<=dec_retained; fused_coeff_index<=decode_fused_coeff(predecode_ip);
      pair_projection_r<=(predecode_ip==12'd96); pair_readback_r<=(predecode_ip==12'd120);
    end
  end
  wire [2:0] retained = (!expanded_i && instruction_i[1023]) ? instruction_i[1016+:3] : retained_r;
  wire [21:0] rom_base = (!expanded_i && instruction_i[1023]) ? instruction_i[992+:22] : rom_base_r;
`ifndef SYNTHESIS
  always @(posedge clk_i) if (rst_ni && state==FETCH && instruction_i[1023]) begin
    if (expanded_i || !spatial_site || instruction_i[31:0]!=1 || rom_base>=1458688 ||
        retained<2 || retained>4 || (retained!=4 && (!kernel3 || stride2)) ||
        (retained==2 && !(oh==56 || oh==14)))
      $fatal(1,"Invalid per-layer N or weight offset");
  end
`endif
  wire base_request;
  wire spatial_work=state==DMA_WAIT;
  wire spatial_start=state==FETCH && spatial_site;
  reg [2:0] run_retained;
  always @(posedge clk_i) begin
    if (!rst_ni || state==NEXT) run_retained <= 3'd4;
    else if (state==FETCH) run_retained <= retained;
  end
`ifndef SYNTHESIS
  integer rank_checks=0;
  always @(posedge clk_i) if (rst_ni && spatial_work && spatial_site) begin
    if (run_retained !== retained) $fatal(1,"Rank changed after FETCH");
    rank_checks++;
  end
  final $display("RANK_CHECK count=%0d",rank_checks);
`endif
  wire spatial_done,spatial_valid,spatial_read,spatial_acc;
  wire [19:0] spatial_source_address;
  wire [17:0] spatial_addr0, spatial_addr1;
  wire spatial_second;
  wire signed [20:0] spatial_partial1;
  wire signed [20:0] spatial_partial;
  wire stage1_read;
  wire [11:0] stage1_pixel;
  wire [8:0] stage1_channel;
  wire [15:0] group_rows=16'd49*stage1_channel[8:2];
  wire [15:0] stage1_group_base=ih==56 ? group_rows<<6 : ih==28 ? group_rows<<4 : ih==14 ? group_rows<<2 : group_rows;
  wire [15:0] stage1_cache_address=stage1_group_base+{4'd0,stage1_pixel};
  wire [19:0] stage1_address=source_base+{2'd0,stage1_group_base,2'd0}+{8'd0,stage1_pixel};
  wire [15:0] base_cache_address;
  assign adjacent_read=spatial_read || stage1_read;
  // Load the spare channel pair during the producer's existing output stream.
  // Save conv2 until the projection consumes it. Only the final sum fills A.
  assign cache_small_o = a3==100352;
  assign cache_tiny_o = a3==50176;
  assign cache_micro_o = a3==25088;
  assign cache_fill_o = (op==2 || op==3) && (a3==200704 || cache_small_o || cache_tiny_o || cache_micro_o) &&
                        (a2==0 || a2==401408 || fused_active);
  assign cache_region_o = a2==401408 && !fused_active;
  wire quartet_requested = (rank_enable_i && retained==2) || (rank3_enable_i && retained==3) ||
                          (dense4_enable_i && retained==4);
  wire rank2 = quartet_requested && cache_valid_i && cache_region_i==(source_base!=0) &&
               filters==64 && ih==56 && oh==56 && groups==1 && kernel3;
  assign cache_read_o = stage1_read;
  assign cache_address_o = stage1_cache_address;
  assign adjacent_plane=ih*ih;
  assign adjacent_base=stage1_read ? stage1_address : spatial_source_address;
  `include "openeye_pixel_graph_dispatch.svh"
  openeye_filter_parallel #(.LANES(256),.INPUT_LANES(2),.OVERLAP_OUTPUT(1),.SHARE_STRIP(1)) spatial(
    .weight_request_o(base_request),
    .rgb_request,.rgb_response,.stem_phase,
    .clk(clk_i),.reset(!rst_ni),.start(spatial_start && !pixel_site),.done(base_done),
    .strip_active_i(strip_site),.strip_operands_i(strip_operands),.strip_choices_i(strip_choices),
    .strip_control_i(strip_control),
    .strip_emit_index_i(strip_emit_index),.strip_selected_o(strip_selected),
    .strip_weight_wr_address,.strip_weight_rd_address,.strip_weight_wr_valid,
    .strip_payload,.strip_tail,.strip_tail_lane,.strip_tail_addr,.strip_tail_bank,.strip_tail_data,.strip_tail_rank2,.strip_tail_stage1,
    .strip_weight_tags,.strip_weight_record,.strip_issue,.strip_odd_write,.two_quartets,
    .retained_i(run_retained),.rank2_i(1'b0),.compact_address(base_cache_address),.weight_valid_i(weight_valid_i),.weight_base(rom_base),.weight_address(base_weight_address),.weight_word(spatial_weight_data),
    .source_base(source_base),.source_address(spatial_source_address),.source_read(spatial_read),.activation(memory_data_i[7:0]),.adjacent_activation(adjacent_data),
    .input_side(ih),.output_side(oh),.filters(filters),.groups(groups),.kernel3(kernel3),.stride2(stride2),
    .valid(base_valid),.ready(dual_ready),.accumulate(base_acc),.second_valid(base_second),.second_destination(base_addr1),.second_partial(base_partial1),.destination(base_addr0),.partial(base_partial));
  // IP 96 emits two consecutive filters. IP 120 scans those same PSUMs.
  function automatic [17:0] projection_location(input [17:0] a, input exchange);
    projection_location = exchange ? {a[17:5],a[0],a[3:1],a[4]} : a;
  endfunction
  wire pair_projection = pair_projection_r;
  openeye_dual_lane_scatter #(.PIPELINE(1),.SHARED_TAIL(1)) scatter_pair (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(spatial_work ? spatial_valid : dual_word),.accumulate_i(spatial_work ? spatial_acc : a8!=0),
    .bank_bit_i(spatial_work ? (!strip_site && oh==14 ? 2'd2 : 2'd0) : instruction[704+:2]),.active_i(spatial_work ? {spatial_second,1'b1} : dual_active),
    .address0_i(spatial_work ? projection_location(spatial_addr0,pair_projection) : map_data_i[17:0]),.address1_i(spatial_work ? projection_location(spatial_addr1,pair_projection) : map_data1_i[17:0]),
    .partial0_i(spatial_work ? spatial_partial : frame_data[20:0]),.partial1_i(spatial_work ? spatial_partial1 : frame_data[41:21]),
    .readback_i(scan_read_fire && dual_scan),.readback_pair_i(scan_pair_ok),
    .readback_address_i(projection_location(index[17:0],pair_readback_r)),
    .readback_address1_i(projection_location(index[17:0] + 18'd1,pair_readback_r)),
    .readback_data_o(dual_value),.readback_data1_o(dual_value1),.bank_bit_o(scatter_bank_bit),
    .ready_o(dual_ready),.error_o(dual_error),
    .write_o(),.write_address0_o(),.write_address1_o(),.write_data0_o(),.write_data1_o());
  wire source_ready,sender_pending,sender_accepted;
  wire encoder_ready,encoder_valid,encoder_done,encoder_invalid,encoder_read;
  wire [63:0] encoder_data;
  wire [31:0] encoder_address;
  wire [31:0] weight_first=a3+a4;
  wire [31:0] weight_end=instruction[800+:32];
  wire in_activation=sent>=a3 && sent<weight_first;
  wire burst_next=sent>weight_first && sent<weight_end;
  wire linear_padding=instruction[320+:32]==1 && instruction[352+:32]==1 &&
      instruction[448+:32]==1 && instruction[480+:32]==1 && sent>=a3+8;
  wire feeding=state==DMA_FEED && sent<a2;
  wire source_valid=feeding && (!in_activation || linear_padding || encoder_valid);
  wire post_ready,post_valid,post_invalid,post1_ready,post1_valid,post1_invalid;
  wire streaming_post=POSTOPS_PIPELINED!=0 && (op==2 || op==3);
  // The split scratch ports can commit a write while the next read is issued.
  wire fused_ready, fused_valid, fused_invalid, fused1_ready, fused1_valid, fused1_invalid;
  wire signed [63:0] fused_data, fused_data1;
  wire post_sink_ready=streaming_post ? (fused_active ? fused_ready : post_write_ready_i) &&
      (state==SCAN_READ || state==SCAN_WAIT || state==SKIP_WAIT ||
       state==POST_SEND || state==POST_WAIT) : state==POST_WAIT;
  wire post_output_fire=post_valid && post_sink_ready;
  wire final_post_fire=fused_active ? fused_valid && post_write_ready_i : post_output_fire;
  wire signed [63:0] post_data, post_data1;
  reg [11:0] scan_pixel;
  reg [1:0] scan_ch_low, scan_grp;
  wire scratch_pair_ok = (index < 32'd163840) ||
                         (index >= 32'd184320);
  wire micro_cache_cross = a5[0] && ((scan_grp + scan_pixel[1:0]) == 2'b11);
  wire scan_pair_ok = stream_scan && dual_scan && !micro_cache_cross &&
                      !index[0] && (index + 32'd1 < a3) && (scan_pixel + 12'd1 < a5[11:0]) &&
                      scratch_pair_ok;
  assign memory_read_pair_o = scan_read_fire && fused_active && scan_pair_ok;
  wire logit_ready,logit_valid,logit_invalid;

  wire signed [63:0] logit_data;
  wire projection_fused=fused_active && a2==802816;
  wire parallel_residual=1'b0;
  wire stream_scan=streaming_post && (op==2 || parallel_residual);
  // The SRAM output register is the one-entry response buffer. Never
  // replace its contents while the post-op FIFO has no input credit.
  wire scan_read_fire=state==SCAN_READ && (!stream_scan || !post_response_valid || post_ready);
  wire post_input_fire=(state==POST_SEND || post_response_valid) && post_ready;
  assign scratch_skip_read_o=parallel_residual && scan_read_fire;
  assign scratch_skip_address_o=a6+index;
  assign command_ready_o=state==IDLE;
  assign packet_address_o=a1+sent;

  wire [11:0] next_ip = spatial_site ? stop_ip :
                        instruction_address_o[11:0] + (fused_active ? 12'd2 : 12'd1);
  assign fetch_address = state==IDLE ? 12'd0 :
                         state==NEXT ? next_ip : instruction_address_o[11:0];
  wire next_channel = post_input_fire && (pixel_index + (post_response_pair ? 32'd1 : 32'd0) == a5 - 32'd1);
  wire [12:0] scale_index = op==2 ? channel_index[12:0]+next_channel :
                            op==5 ? index[12:0] : 13'd0;
  assign scale_address = (state==FETCH && fused_coeff_index!=0) ?
                          fused_coeff_index : a4[12:0]+scale_index;
  assign want_weight = state==DMA_WAIT && (strip_site ? strip_load : base_request);
  assign coefficient_address_o=state==FUSED_COEFF ? {19'b0,fused_coeff_index} : a4+(op==2 ? (INDEX_COUNTERS!=0 ? channel_index : index/a5) : op==5 ? index : 0);
  openeye_registered_dma_weight_sender sender (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(source_valid),.burst_next_i(burst_next),.ready_o(source_ready),
    .data_i(in_activation ? (linear_padding ? 64'd0 : encoder_data) : packet_data_i),.enable_dma_o(enable_dma_o),.data_dma_o(data_dma_o),
    .ready_dma_i(ready_dma_i),.accepted_o(sender_accepted),.pending_o(sender_pending));
  openeye_stream_scatter_frontend stream (
    .clk_i(clk_i),.rst_ni(rst_ni),.start_i(frame_start),.command_ready_o(frame_ready),
    .frame_words_i(a6),.template_i(instruction[736+:4]),.filter_base_i(instruction[768+:18]),
    .compact_words_i(compact_words_i),.compact_block_i(compact_block_i),
    .compact_slot_i(compact_slot_i),.native_last_i(native_last_i),
    .valid_i(core_valid_i),.ready_o(core_ready_o),.data_i(core_data_i),
    .sink_ready_i(dual_ready),.word_valid_o(frame_valid),.word_o(frame_data),
    .lane0_o(map_data_i),.lane1_o(map_data1_i),.done_o(frame_done),.invalid_o(frame_invalid));
  openeye_activation_dma_stream #(.READ_LATENCY(1),.PIPELINED_READ(ACTIVATION_PIPELINED_READ),
    .CURSOR_ADDRESS(ACTIVATION_CURSOR_ADDRESS),.NATIVE_ONLY(ACTIVATION_NATIVE_ONLY),.BOUNDED_GEOMETRY(ACTIVATION_BOUNDED_GEOMETRY)) encoder (
    .clk_i(clk_i),.rst_ni(rst_ni),.start_i(encoder_start),.command_ready_o(encoder_ready),
    .base_address_i(instruction[288+:32]),.source_width_i(instruction[320+:16]),.source_height_i(instruction[352+:16]),
    .source_channels_i(instruction[384+:16]),.channel_start_i(instruction[416+:16]),
    .target_width_i(instruction[448+:16]),.target_height_i(instruction[480+:16]),
    .source_x_start_i(instruction[512+:16]),.copy_width_i(instruction[544+:16]),.copy_height_i(instruction[576+:16]),
    .raster_i(instruction[608]),.predecimate_i(instruction[640]),.used_channels_i(instruction[672+:4]),
    .read_enable_o(encoder_read),.read_address_o(encoder_address),.read_data_i(memory_data_i[7:0]),
    .valid_o(encoder_valid),.ready_i(feeding && in_activation && !linear_padding && source_ready),.data_o(encoder_data),
    .done_o(encoder_done),.invalid_o(encoder_invalid));
  openeye_postops_elastic #(.FIFO_DEPTH(POSTOPS_FIFO_DEPTH),
    .VALUE_BITS(POSTOPS_RESOURCE!=0 ? 32 : 64),.SKIP_BITS(POSTOPS_RESOURCE!=0 ? 8 : 64),
    .PACK_OUTPUT(POSTOPS_RESOURCE),.FIXED_SHIFT(POSTOPS_RESOURCE!=0 ? 24 : -1),
    .COEFFICIENT_BITS(POSTOPS_RESOURCE>=2 ? 26 : 64)) post /* RESOURCE_COEFFICIENTS */ (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(state==POST_SEND || post_response_valid),.ready_o(post_ready),
    .residual_i(1'b0),.relu_i(a6!=0),
    .value_i(post_response_valid ? (dual_scan ? {{40{dual_value[23]}},dual_value} : memory_data_i) : value),
    .skip_i(64'd0),
    .multiplier_i(coefficient_multiplier_i),.bias_i(coefficient_bias_i),
    .skip_multiplier_i(64'd0),.shift_i(a7[5:0]),
    .valid_o(post_valid),.ready_i(post_sink_ready),.data_o(post_data),.invalid_o(post_invalid));
  openeye_postops_elastic #(.FIFO_DEPTH(POSTOPS_FIFO_DEPTH),
    .VALUE_BITS(POSTOPS_RESOURCE!=0 ? 32 : 64),.SKIP_BITS(POSTOPS_RESOURCE!=0 ? 8 : 64),
    .PACK_OUTPUT(POSTOPS_RESOURCE),.FIXED_SHIFT(POSTOPS_RESOURCE!=0 ? 24 : -1),
    .COEFFICIENT_BITS(POSTOPS_RESOURCE>=2 ? 26 : 64)) post1 (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(state==POST_SEND || post_response_valid),.ready_o(post1_ready),
    .residual_i(1'b0),.relu_i(a6!=0),
    .value_i((post_response_valid && post_response_pair) ? {{40{dual_value1[23]}},dual_value1} : 64'sd0),
    .skip_i(64'd0),
    .multiplier_i((post_response_valid && post_response_pair) ? coefficient_multiplier_i : 64'sd0),
    .bias_i((post_response_valid && post_response_pair) ? coefficient_bias_i : 64'sd0),
    .skip_multiplier_i(64'd0),.shift_i(a7[5:0]),
    .valid_o(post1_valid),.ready_i(post_sink_ready),.data_o(post_data1),.invalid_o(post1_invalid));
  reg [7:0] fused_shortcuts[0:POSTOPS_FIFO_DEPTH-1];
  reg [7:0] fused_shortcuts1[0:POSTOPS_FIFO_DEPTH-1];
  reg post_pair_fifo[0:POSTOPS_FIFO_DEPTH-1];
  reg fused_pair_fifo[0:POSTOPS_FIFO_DEPTH-1];
  localparam integer SHORTCUT_PTR_WIDTH = $clog2(POSTOPS_FIFO_DEPTH);
  reg [SHORTCUT_PTR_WIDTH-1:0] shortcut_read_ptr, shortcut_write_ptr;
  reg [SHORTCUT_PTR_WIDTH-1:0] fp_read_ptr, fp_write_ptr;
  always @(posedge clk_i) begin
      if (!rst_ni || state == FETCH || state == FUSED_COEFF) begin
          scan_pixel <= 12'd0;
          scan_ch_low <= 2'd0;
          scan_grp <= 2'd0;
          shortcut_read_ptr <= 0;
          shortcut_write_ptr <= 0;
          fp_read_ptr <= 0;
          fp_write_ptr <= 0;
      end else begin
          if (stream_scan && scan_read_fire) begin
              if (scan_pixel + (scan_pair_ok ? 12'd2 : 12'd1) >= a5[11:0]) begin
                  scan_pixel <= 12'd0;
                  if (scan_ch_low == 2'd3) begin
                      scan_ch_low <= 2'd0;
                      scan_grp <= scan_grp + 2'd1;
                  end else scan_ch_low <= scan_ch_low + 2'd1;
              end else scan_pixel <= scan_pixel + (scan_pair_ok ? 12'd2 : 12'd1);
          end
          if (post_input_fire) begin
              post_pair_fifo[shortcut_write_ptr] <= post_response_valid && post_response_pair;
              if (fused_active) begin
                  fused_shortcuts[shortcut_write_ptr] <= memory_data_i[7:0];
                  fused_shortcuts1[shortcut_write_ptr] <= memory_data1_i;
              end
              shortcut_write_ptr <= shortcut_write_ptr == POSTOPS_FIFO_DEPTH-1 ? 0 : shortcut_write_ptr+1'b1;
          end
          if (post_output_fire) begin
              shortcut_read_ptr <= shortcut_read_ptr == POSTOPS_FIFO_DEPTH-1 ? 0 : shortcut_read_ptr+1'b1;
              if (fused_active) begin
                  fused_pair_fifo[fp_write_ptr] <= post_pair_fifo[shortcut_read_ptr];
                  fp_write_ptr <= fp_write_ptr == POSTOPS_FIFO_DEPTH-1 ? 0 : fp_write_ptr+1'b1;
              end
          end
          if (fused_active && fused_valid && post_write_ready_i)
              fp_read_ptr <= fp_read_ptr == POSTOPS_FIFO_DEPTH-1 ? 0 : fp_read_ptr+1'b1;
      end
  end
  wire signed [7:0] shortcut = fused_shortcuts[shortcut_read_ptr];
  wire signed [7:0] shortcut1 = fused_shortcuts1[shortcut_read_ptr];
  wire post_out_pair = post_pair_fifo[shortcut_read_ptr];
  wire out_pair = fused_active ? fused_pair_fifo[fp_read_ptr] : post_out_pair;
  assign memory_write_pair_o = streaming_post && final_post_fire && out_pair;
  assign memory_data1_o = fused_active ? fused_data1[7:0] : post_data1[7:0];
  openeye_postops_elastic #(.FIFO_DEPTH(POSTOPS_FIFO_DEPTH),.VALUE_BITS(8),
    .SKIP_BITS(8),.PACK_OUTPUT(1),.FIXED_SHIFT(24),.COEFFICIENT_BITS(26)) fused_residual (
    .clk_i,.rst_ni,.valid_i(fused_active && post_output_fire),.ready_o(fused_ready),
    .residual_i(1'b1),.relu_i(1'b1),.value_i(post_data),.skip_i({{56{shortcut[7]}},shortcut}),
    .multiplier_i(64'($signed(fused_main_scale))),.bias_i(64'sd0),.skip_multiplier_i(64'($signed(fused_shortcut_scale))),
    .shift_i(6'd24),.valid_o(fused_valid),.ready_i(post_write_ready_i && fused_active),
    .data_o(fused_data),.invalid_o(fused_invalid));
  openeye_postops_elastic #(.FIFO_DEPTH(POSTOPS_FIFO_DEPTH),.VALUE_BITS(8),
    .SKIP_BITS(8),.PACK_OUTPUT(1),.FIXED_SHIFT(24),.COEFFICIENT_BITS(26)) fused_residual1 (
    .clk_i,.rst_ni,.valid_i(fused_active && post_output_fire),.ready_o(fused1_ready),
    .residual_i(1'b1),.relu_i(1'b1),
    .value_i(post_out_pair ? post_data1 : 64'sd0),
    .skip_i(post_out_pair ? {{56{shortcut1[7]}},shortcut1} : 64'sd0),
    .multiplier_i(64'($signed(fused_main_scale))),.bias_i(64'sd0),.skip_multiplier_i(64'($signed(fused_shortcut_scale))),
    .shift_i(6'd24),.valid_o(fused1_valid),.ready_i(post_write_ready_i && fused_active),
    .data_o(fused_data1),.invalid_o(fused1_invalid));

  // ReLU outputs are nonnegative. 49 unsigned bytes fit 14 bits.
  // Rounding ties cannot arise for odd divisor 49.
  wire pool_sample = final_post_fire && fused_active && instruction_address_o==32'd1449;
  reg [5:0] pool_pixel;
  reg [9:0] pool_count;
  reg [13:0] pool_sum, pool_rem;
  reg [12:0] pool_divisor;
  reg [7:0] pool_quot;
  reg pool_dividing;
  reg [2:0] pool_bit;
  reg [7:0] pool_buffer[0:511];
  wire [6:0] pool_step={1'b0,pool_pixel}+(out_pair ? 7'd2 : 7'd1);
  wire [13:0] pool_total=pool_sum+{6'd0,fused_data[7:0]}+(out_pair ? {6'd0,fused_data1[7:0]} : 14'd0);
  wire pool_take=pool_rem>={1'b0,pool_divisor};
  wire [13:0] pool_next=pool_take ? pool_rem-{1'b0,pool_divisor} : pool_rem;
  wire [7:0] pool_average={pool_quot[6:0],pool_take}+(pool_next>=14'd25 ? 8'd1 : 8'd0);
  wire pool_write=pool_dividing && pool_bit==0;
  always @(posedge clk_i) if (pool_write)
    pool_buffer[pool_count[8:0]]<=pool_average;
  always @(posedge clk_i) begin
    if (!rst_ni || (state==IDLE && start_i)) begin
      pool_sum<=0; pool_pixel<=0; pool_count<=0; pool_dividing<=0;
    end else begin
      if (pool_sample) begin
        if (pool_step==49) begin
          pool_sum<=0; pool_pixel<=0;
          pool_rem<=pool_total;
          pool_divisor<=13'd6272; // 49 << 7
          pool_dividing<=1; pool_bit<=7; pool_quot<=0;
        end else begin
          pool_sum<=pool_total; pool_pixel<=pool_step[5:0];
        end
      end
      if (pool_dividing) begin
        pool_rem<=pool_next;
        pool_quot<={pool_quot[6:0],pool_take};
        pool_divisor<=pool_divisor>>1;
        pool_bit<=pool_bit-1'b1;
        if (pool_write) begin
          pool_dividing<=0; pool_count<=pool_count+1'b1;
        end
      end
    end
  end
  wire pool_error = (pool_sample && (pool_step>49 || (pool_step==49 && pool_dividing))) ||
                    (pool_write && pool_count>=512) ||
                    (state==GAP_SEND && (output_index>=pool_count || instruction_address_o!=1451 ||
                     a1!=0 || a2!=401408 || a3!=25088 || a4!=49 || pool_pixel!=0));
`ifndef SYNTHESIS
  integer pool_samples=0, pool_check_total=0;
  always @(posedge clk_i) if (rst_ni) begin
    if (pool_sample) pool_samples += (out_pair ? 2 : 1);
    if (pool_write && pool_average !== (pool_check_total+24)/49) $fatal(1,"Bad mean at %d",pool_count);
    if (pool_sample && pool_step==49) pool_check_total <= pool_total;
    if (state==GAP_SEND && output_index==511) begin
      if (pool_count!=512 || pool_samples!=25088 || pool_dividing || pool_error)
        $fatal(1,"Incomplete GAP reduction");
      $display("POOL_REDUCE_PASS elements=%0d means=%0d",pool_samples,pool_count);
    end
  end
`endif
  openeye_logit_affine_stream #(.BOUNDED_MAC30(1)) logit (
    .clk_i(clk_i),.rst_ni(rst_ni),.valid_i(state==LOGIT_SEND),.ready_o(logit_ready),.data_i(value[31:0]),
    .multiplier_i(coefficient_multiplier_i),.bias_i(coefficient_bias_i),
    .valid_o(logit_valid),.ready_i(state==LOGIT_WAIT),.data_o(logit_data),.invalid_o(logit_invalid));
  always @*begin
    memory_read_o=0;memory_write_o=0;memory_address_o=0;
    memory_write_address_o=(fused_active ? 0 : a2)+output_index;memory_data_o=store_value;
    if(state==DMA_FEED && encoder_read)begin memory_read_o=1;memory_address_o=encoder_address;end
    if(spatial_work && (spatial_read || stage1_read))begin
      memory_read_o=1;memory_address_o=stage1_read ? stage1_address : spatial_source_address;
    end
    if(scan_read_fire && (!dual_scan || fused_active))begin
      memory_read_o=1;memory_address_o=(fused_active ? (projection_fused ? 602112 : 0) : a1)+index;
    end
    if(state==SKIP_READ)begin memory_read_o=1;memory_address_o=a6+index;end
    if(state==STORE)memory_write_o=1;
    if(state==GAP_SEND)begin
      memory_write_o=1;
      memory_data_o={56'd0,pool_buffer[output_index[8:0]]};
    end
    if(streaming_post && final_post_fire)begin
      memory_write_o=1;memory_data_o=fused_active ? fused_data : post_data;
    end
  end
  always @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      fusible<=0;fused_main_scale<=0;fused_shortcut_scale<=0;
      state<=IDLE;instruction_address_o<=0;instruction<=0;done_o<=0;invalid_o<=0;instruction_done_o<=0;
      completed_instruction_o<=0;sent<=0;index<=0;output_index<=0;
      pixel_index<=0;channel_index<=0;post_response_valid<=0;post_response_pair<=0;
      value<=0;skip_value<=0;store_value<=0;destination<=0;frame_start<=0;encoder_start<=0;
      accepted_words_o<=0;raw_words_o<=0;elapsed_cycles_o<=0;
    end else begin
      frame_start<=0;encoder_start<=0;done_o<=0;instruction_done_o<=0;
      if(state!=IDLE)elapsed_cycles_o<=elapsed_cycles_o+1'b1;
      if(pool_error || frame_invalid || encoder_invalid || logit_invalid || post_invalid || post1_invalid || fused_invalid || fused1_invalid || dual_error ||
         (dual_word && (a7!=200704 || instruction[735:706]!=0 ||
          (dual_active[0] && map_data_i>=200704) || (dual_active[1] && map_data1_i>=200704))))invalid_o<=1;
      if(start_i && state!=IDLE)invalid_o<=1;
      if(sender_accepted)accepted_words_o<=accepted_words_o+1'b1;
      if(core_valid_i && core_ready_o)raw_words_o<=raw_words_o+1'b1;
      if(stream_scan && (scan_read_fire || post_input_fire)) begin
        post_response_valid<=scan_read_fire;
        post_response_pair<=scan_read_fire && scan_pair_ok;
      end
      case(state)
        IDLE:if(start_i)begin instruction_address_o<=0;elapsed_cycles_o<=0;state<=FETCH;end
        FETCH:begin
          fusible<=fused_coeff_index!=0;
          instruction<=admitted_instruction;index<=0;output_index<=0;skip_value<=0;
          pixel_index<=0;channel_index<=0;
          if(admitted_instruction[0+:32]==0)begin state<=IDLE;done_o<=1;end
          else if(admitted_instruction[0+:32]==1)begin state<=DMA_WAIT;if(!spatial_site)invalid_o<=1;end
          // All eight residual opcodes must be consumed by the preceding
          // affine in this fixed program. Reject an unpaired residual.
          else if(admitted_instruction[0+:32]==3)begin invalid_o<=1;state<=IDLE;end
          else if(admitted_instruction[0+:32]<=5 && admitted_instruction[96+:32]!=0)begin
            state<=admitted_instruction[0+:32]==4 ? GAP_SEND : fused_coeff_index!=0 ? FUSED_COEFF : SCAN_READ;
            // Exact in-place and disjoint ranges are safe. Reject shifted
            // overlapping destinations before reading or writing any value.
            if(POSTOPS_PIPELINED!=0 && (admitted_instruction[0+:32]==2 || admitted_instruction[0+:32]==3))begin
              if(admitted_instruction[64+:32]!=admitted_instruction[32+:32] &&
                 {1'b0,admitted_instruction[64+:32]} < {1'b0,admitted_instruction[32+:32]}+{1'b0,admitted_instruction[96+:32]} &&
                 {1'b0,admitted_instruction[32+:32]} < {1'b0,admitted_instruction[64+:32]}+{1'b0,admitted_instruction[96+:32]})begin invalid_o<=1;state<=IDLE;end
              if(admitted_instruction[0+:32]==3 && admitted_instruction[64+:32]!=admitted_instruction[192+:32] &&
                 {1'b0,admitted_instruction[64+:32]} < {1'b0,admitted_instruction[192+:32]}+{1'b0,admitted_instruction[96+:32]} &&
                 {1'b0,admitted_instruction[192+:32]} < {1'b0,admitted_instruction[64+:32]}+{1'b0,admitted_instruction[96+:32]})begin invalid_o<=1;state<=IDLE;end
            end
          end
          else begin invalid_o<=1;state<=IDLE;end
        end
        FUSED_COEFF:begin
          // The affine being emitted is the shortcut in a downsample block.
          // Swap the scales along with the operands, before the multiply.
          fused_main_scale<=encode_scale(projection_fused ? coefficient_bias_i : coefficient_multiplier_i);
          fused_shortcut_scale<=encode_scale(projection_fused ? coefficient_multiplier_i : coefficient_bias_i);
          state<=SCAN_READ;
        end
        DMA_START:if(frame_ready && encoder_ready && !sender_pending)begin
          sent<=0;frame_start<=1;
          if(a4!=0)encoder_start<=1;
          state<=DMA_FEED;
        end
        DMA_FEED:begin
          if(source_valid && source_ready)sent<=sent+1'b1;
          if(sent==a2 && !sender_pending)state<=DMA_WAIT;
        end
        // The last add, if any, commits on the edge observing frame_done.
        DMA_WAIT:if(spatial_site ? spatial_done : frame_done)state<=NEXT;
        SCAN_READ:if(scan_read_fire)begin
          if(!stream_scan || index + (scan_pair_ok ? 32'd2 : 32'd1) >= a3)state<=SCAN_WAIT;
          else index<=index + (scan_pair_ok ? 32'd2 : 32'd1);
        end
        SCAN_WAIT:begin
          if(stream_scan)begin
            if(post_input_fire)state<=POST_WAIT;
          end else begin
            value<=dual_scan ? {{40{dual_value[23]}},dual_value} : memory_data_i;
            if(parallel_residual)skip_value<=scratch_skip_data_i;
            state<=parallel_residual ? POST_SEND :
                   op==3 ? SKIP_READ : op==5 ? LOGIT_SEND : POST_SEND;
          end
        end
        SKIP_READ:state<=SKIP_WAIT;
        SKIP_WAIT:begin skip_value<=memory_data_i;state<=POST_SEND;end
        POST_SEND:if(post_ready)begin
          if(streaming_post && index!=a3-1)begin index<=index+1'b1;state<=SCAN_READ;end
          else state<=POST_WAIT;
        end
        POST_WAIT:if(!streaming_post && post_valid)begin store_value<=post_data;state<=STORE;end
        GAP_SEND:begin
          if(output_index==511) state<=NEXT;
          else output_index<=output_index+1'b1;
        end
        LOGIT_SEND:if(logit_ready)state<=LOGIT_WAIT;
        LOGIT_WAIT:if(logit_valid)begin store_value<=logit_data;state<=STORE;end
        STORE:begin
          output_index<=output_index+1'b1;
          if(index==a3-1)state<=NEXT;
          else begin index<=index+1'b1;state<=SCAN_READ;end
        end
        NEXT:begin completed_instruction_o<=instruction_address_o;instruction_done_o<=1;
          instruction_address_o<=spatial_site ? {20'b0,stop_ip} : instruction_address_o+(fused_active ? 2 : 1);state<=FETCH;end
        default:begin invalid_o<=1;state<=IDLE;end
      endcase
      if(streaming_post && final_post_fire)begin
        output_index<=output_index + (out_pair ? 32'd2 : 32'd1);
        if(output_index + (out_pair ? 32'd2 : 32'd1) == a3)state<=NEXT;
        if(output_index>=a3 || output_index>index)invalid_o<=1;
      end
      // Track the same quotient/remainder as the accepted input index.
      // These fields are invariant while backpressure holds an input.
      if(INDEX_COUNTERS!=0 && op==2 && post_input_fire)begin
        if(pixel_index + ((op==2 && post_response_pair) ? 32'd1 : 32'd0) == (op==2 ? a5 : a4)-1)begin
          pixel_index<=0;channel_index<=channel_index+1'b1;
        end else pixel_index<=pixel_index + ((op==2 && post_response_pair) ? 32'd2 : 32'd1);
      end
    end
  end
endmodule
