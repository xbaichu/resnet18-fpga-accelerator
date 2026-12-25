// Whole MAC20 accelerator for out-of-context resource measurement.
// This boundary takes the same synchronous memory data as the replay harness.
// The external program/packet/coefficient store and board I/O sit beyond it.
module openeye_mac20_resource_top (
    output wire [11:0] fetch_address,
    output wire [12:0] scale_address,
    output wire want_weight,
    input wire clk_i, rst_ni,
    input wire image_write_i, stem_weight_write_i, stem_coefficient_write_i,
    input wire [31:0] setup_address_i,
    input wire [55:0] setup_data_i,
    input wire signed [63:0] stem_multiplier_i, stem_bias_i,
    input wire stem_start_i, graph_start_i,
    output wire stem_ready_o, stem_done_o, graph_ready_o, graph_done_o, error_o,
    output wire [31:0] instruction_address_o, packet_address_o, coefficient_address_o,
    input wire [1023:0] instruction_i,
    input wire rank_enable_i, rank3_enable_i, dense4_enable_i, expanded_i, weight_valid_i,
    input wire [63:0] packet_data_i, spatial_weight_data_i,
    output wire [21:0] spatial_weight_address_o,
    input wire signed [63:0] coefficient_multiplier_i, coefficient_bias_i,
    output wire logit_valid_o,
    output wire [9:0] logit_index_o,
    output wire signed [63:0] logit_o,
    input wire logit_read_i,
    input wire [9:0] logit_read_index_i,
    output wire logit_read_ready_o,
    output wire signed [63:0] stored_logit_o,
    output wire [31:0] accepted_words_o, raw_words_o,
    output wire [63:0] elapsed_cycles_o
);
    wire stem_valid, stem_error, graph_error, scratch_error;
    wire [7:0] stem_data0, stem_data1;
    wire pair_valid;
    // Pooling emits the 2 channels every other cycle, at most.
    // Serialize them at offsets p and p+3136, then advance p once.
    reg stem_second;
    reg [7:0] delayed_stem;
    reg [17:0] stem_even_addr;
    wire [17:0] stem_outputs = stem_even_addr + (stem_second ? 18'd3136 : 18'd0);
    wire [7:0] stem_data = stem_second ? delayed_stem : stem_data0;
    assign stem_valid = pair_valid || stem_second;
    wire scratch_read, scratch_write, scratch_skip_read;
    wire [31:0] scratch_address, scratch_read_address, scratch_skip_address;
    wire signed [63:0] scratch_write_data, scratch_read_data, scratch_skip_data;
    wire dma_enable, dma_ready, raw_valid, raw_ready;
    wire core_last;
    wire [63:0] dma_data, raw_data;
    assign error_o = stem_error || graph_error || scratch_error;
    wire graph_logit_phase;
    assign logit_valid_o = scratch_write && scratch_address >= 32'd602112 &&
                           scratch_address <= 32'd603111 && graph_logit_phase;
    // 602112 is 588 * 1024, so its low ten bits are zero.
    assign logit_index_o = scratch_address[9:0];
    assign logit_o = scratch_write_data;
    // Stored-logit reads are available between graph executions.
    assign logit_read_ready_o = graph_ready_o && !graph_start_i && !stem_valid &&
                               logit_read_index_i < 10'd1000;
    wire read_stored_logit = logit_read_i && logit_read_ready_o;
    assign stored_logit_o = scratch_read_data;

    wire [3365:0] rgb_request;
    wire [3191:0] rgb_response;
    wire [1:0] shared_pair_image_read;
    wire [23:0] shared_pair_image_address;
    wire [335:0] shared_pair_image_data;
    wire [1:0] shared_image_read;
    wire [41:0] shared_image_write;
    wire [23:0] shared_image_address;
    wire shared_weight_read;
    wire [20:0] shared_weight_write;
    wire [8:0] shared_weight_address;
    wire [55:0] shared_stem_data;
    wire [335:0] shared_image_data;
    wire [167:0] shared_weight_data;
    reg shared_graph_busy;
    always @(posedge clk_i or negedge rst_ni)
        if (!rst_ni) shared_graph_busy <= 0;
        else if (graph_start_i && graph_ready_o) shared_graph_busy <= 1;
        else if (graph_done_o) shared_graph_busy <= 0;
    wire shared_stem_phase = !shared_graph_busy;
`ifndef SYNTHESIS
    always @(posedge clk_i) if (rst_ni && graph_start_i && graph_ready_o &&
                              (!stem_ready_o || image_write_i || stem_weight_write_i || stem_start_i))
        $fatal(1,"Shared memory requires separate stem and graph phases");
`endif
    openeye_stem_frontend #(.CHANNEL_LANES(3), .REGISTERED_OPERANDS(1)) frontend (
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
        .clk_i(clk_i), .rst_ni(rst_ni), .image_write_i(image_write_i),
        .weight_write_i(stem_weight_write_i), .write_address_i(setup_address_i),
        .write_data_i(setup_data_i), .coefficient_write_i(stem_coefficient_write_i),
        .coefficient_address_i(setup_address_i), .multiplier_i(stem_multiplier_i),
        .bias_i(stem_bias_i), .start_i(stem_start_i), .command_ready_o(stem_ready_o),
        .valid_o(pair_valid), .ready_i(1'b1), .data_o(stem_data0), .data1_o(stem_data1), .done_o(stem_done_o),
        .invalid_o(stem_error)
    );

  wire [3:0] compact_template;
  wire [7:0] compact_block;
  wire [5:0] compact_slot;
  reg [9:0] compact_rows;
  reg [11:0] compact_mask;
  reg [13:0] compact_words;
  always @* begin
    compact_rows = 0;
    compact_mask = 0;
    compact_words = 0;
    case (compact_template)
      0: begin compact_rows = 896; compact_mask = 12'h3ff; compact_words = 8960; end
      1: begin compact_rows = 896; compact_mask = 12'h7fe; compact_words = 8960; end
      2: begin compact_rows = 896; compact_mask = 12'h1fe; compact_words = 7168; end
      3: begin compact_rows = 224; compact_mask = 12'h7df; compact_words = 2240; end
      5: begin compact_rows = 224; compact_mask = 12'h7df; compact_words = 2240; end
      6: begin compact_rows = 896; compact_mask = 12'hfff; compact_words = 6272; end
      7: begin compact_rows = 224; compact_mask = 12'h07f; compact_words = 1568; end
      8: begin compact_rows = 224; compact_mask = 12'h07f; compact_words = 1568; end
      9: begin compact_rows = 56; compact_mask = 12'h3cf; compact_words = 448; end
      default: begin end
    endcase
  end
    wire adjacent_read;
    wire [19:0] adjacent_base;
    wire [11:0] adjacent_plane;
    wire [23:0] adjacent_data;
    wire [19:0] adjacent_address = adjacent_base + {8'd0,adjacent_plane};
    wire [7:0] adjacent_byte;
    assign adjacent_data[7:0] = adjacent_byte;
    wire cache_fill, cache_small, cache_tiny, cache_micro, cache_region, cache_read;
    wire [15:0] cache_address;
    reg cache_valid, saved_region;
    reg [11:0] fill_pixel;
    reg [8:0] fill_channel;
    reg [15:0] fill_group;
    wire scratch_read_pair, scratch_write_pair;
    wire [7:0] scratch_read_data1, scratch_write_data1;
    wire capture_byte = stem_valid || (scratch_write && cache_fill);
    wire capture_pair = !stem_valid && scratch_write && scratch_write_pair && cache_fill;
    wire [7:0] capture_data = stem_valid ? stem_data : scratch_write_data[7:0];
    wire [15:0] fill_address = fill_group + fill_pixel;
    wire small_fill = !stem_valid && cache_small;
    wire tiny_fill = !stem_valid && cache_tiny;
    wire micro_fill = !stem_valid && cache_micro;
    wire [11:0] plane_last = micro_fill ? 12'd48 : tiny_fill ? 12'd195 : small_fill ? 12'd783 : 12'd3135;
    wire end_plane = (fill_pixel + (capture_pair ? 12'd1 : 12'd0)) == plane_last;
    always @(posedge clk_i) begin
        if (!rst_ni || (stem_start_i && stem_ready_o)) begin
            stem_even_addr<=0;
            stem_second<=0;
        end else begin
            stem_second<=pair_valid;
            if (pair_valid) delayed_stem<=stem_data1;
            if (stem_second) stem_even_addr<=stem_even_addr+(end_plane ? 18'd3137 : 18'd1);
        end
    end
`ifndef SYNTHESIS
    always @(posedge clk_i) if (rst_ni && ((pair_valid && stem_second) ||
        (stem_valid && (stem_second!=fill_channel[0] || scratch_write || stem_outputs>=200704))))
        $fatal(1,"Stem write port conflict or address outside the activation");
`endif
    wire end_cache = end_plane && fill_channel==(micro_fill ? 9'd511 : tiny_fill ? 9'd255 : small_fill ? 9'd127 : 9'd63);
    always @(posedge clk_i) begin
        if (!rst_ni) begin
            cache_valid <= 0;
            saved_region <= 0;
            fill_pixel <= 0;
            fill_channel <= 0;
            fill_group <= 0;
        end else if (stem_valid) begin
            cache_valid<=stem_second && end_cache;
            saved_region<=0;
            if (!stem_second) fill_channel<=fill_channel+1'b1;
            else begin
                fill_channel<=end_plane ? (end_cache ? 0 : fill_channel+1'b1) : fill_channel-1'b1;
                fill_pixel<=end_plane ? 0 : fill_pixel+1'b1;
                if (end_plane && fill_channel[1:0]==3)
                    fill_group<=end_cache ? 0 : fill_group+16'd3136;
            end
        end else if (capture_byte) begin
            cache_valid <= end_cache;
            saved_region <= !stem_valid && cache_region;
            if (end_plane) begin
                fill_pixel <= 0;
                fill_channel <= end_cache ? 0 : fill_channel+1'b1;
                if (fill_channel[1:0]==3)
                    fill_group <= end_cache ? 0 : fill_group+(micro_fill ? 16'd49 : tiny_fill ? 16'd196 : small_fill ? 16'd784 : 16'd3136);
            end else fill_pixel <= fill_pixel + (capture_pair ? 12'd2 : 12'd1);
        end else if (scratch_write && ((saved_region && scratch_address>=401408 && scratch_address<802816) ||
                                      (!saved_region && (scratch_address<200704 || scratch_address>=802816))))
            cache_valid <= 0;
    end

    // Only channels 2 and 3 are missing from C. Eight bytes share a URAM row.
    (* ram_style="ultra" *) reg [63:0] companion[0:12543];
    reg [63:0] companion_q;
    reg [1:0] companion_pixel_q;
    always @(posedge clk_i) begin
        if (cache_read) begin
            companion_q <= companion[cache_address[15:2]];
            companion_pixel_q <= cache_address[1:0];
        end
        for (int b=0; b<8; b++) begin
            if (capture_byte && fill_channel[1] && {fill_address[1:0],fill_channel[0]}==b)
                companion[fill_address[15:2]][8*b+:8] <= capture_data;
            else if (capture_pair && fill_channel[1] && {fill_address[1:0] + 2'd1,fill_channel[0]}==b)
                companion[fill_address[15:2]][8*b+:8] <= scratch_write_data1;
        end
    end
    assign adjacent_data[23:8] = companion_q[16*companion_pixel_q+:16];
    openeye_graph_engine #(
        .PARALLEL_RESIDUAL_READ(1), .FRAME_CAPACITY(10752), .FRAME_LANE_BITS(21),
        .POSTOPS_RESOURCE(2), .POSTOPS_PIPELINED(1), .INDEX_COUNTERS(1), .FAST_SCATTER(1),
        .SCATTER_PIPELINED(1), .FRAME_REGISTERED_READ(1), .GAP_SERIAL_DIVIDE(1),
        .ACTIVATION_PIPELINED_READ(1), .DMA_ACK_REFILL(1), .ACTIVATION_CURSOR_ADDRESS(1),
        .ACTIVATION_NATIVE_ONLY(1), .ACTIVATION_BOUNDED_GEOMETRY(1)
    ) engine (
        .fetch_address,.scale_address,.want_weight,
        .rgb_request,.rgb_response,.stem_phase(shared_stem_phase),
        .clk_i(clk_i), .rst_ni(rst_ni), .start_i(graph_start_i),
        .command_ready_o(graph_ready_o), .instruction_address_o(instruction_address_o),
        .rank_enable_i(rank_enable_i),.rank3_enable_i(rank3_enable_i),.dense4_enable_i(dense4_enable_i),.cache_valid_i(cache_valid),.cache_region_i(saved_region),
        .cache_fill_o(cache_fill),.cache_small_o(cache_small),.cache_tiny_o(cache_tiny),.cache_micro_o(cache_micro),.cache_region_o(cache_region),.cache_read_o(cache_read),.cache_address_o(cache_address),
        .adjacent_read(adjacent_read),.adjacent_base(adjacent_base),.adjacent_plane(adjacent_plane),.adjacent_data(adjacent_data),.spatial_weight_address(spatial_weight_address_o),.expanded_i(expanded_i),.weight_valid_i(weight_valid_i),.spatial_weight_data(spatial_weight_data_i),
        .instruction_i(instruction_i), .packet_address_o(packet_address_o), .packet_data_i(packet_data_i),
        .coefficient_address_o(coefficient_address_o), .coefficient_multiplier_i(coefficient_multiplier_i),
        .coefficient_bias_i(coefficient_bias_i), .memory_read_o(scratch_read),
        .memory_write_o(scratch_write), .memory_address_o(scratch_read_address),
        .memory_write_address_o(scratch_address), .post_write_ready_i(1'b1),
        .memory_data_i(scratch_read_data), .memory_data_o(scratch_write_data),
        .memory_read_pair_o(scratch_read_pair), .memory_write_pair_o(scratch_write_pair),
        .memory_data1_i(scratch_read_data1), .memory_data1_o(scratch_write_data1),
        .scratch_skip_read_o(scratch_skip_read), .scratch_skip_address_o(scratch_skip_address),
        .scratch_skip_data_i(scratch_skip_data), .enable_dma_o(dma_enable), .data_dma_o(dma_data),
        .ready_dma_i(dma_ready), .core_valid_i(raw_valid), .core_data_i(raw_data), .core_ready_o(raw_ready),
    .compact_template_o(compact_template),.compact_words_i(compact_words),
    .compact_block_i(compact_block),.compact_slot_i(compact_slot),.native_last_i(core_last),
        .done_o(graph_done_o), .invalid_o(graph_error), .instruction_done_o(),
        .completed_instruction_o(), .accepted_words_o(accepted_words_o), .raw_words_o(raw_words_o),
        .elapsed_cycles_o(elapsed_cycles_o), .logit_phase_o(graph_logit_phase)
    );

    openeye_postops_dual_address_scratch scratch (
        .clk_i(clk_i), .rst_ni(rst_ni), .read_i(scratch_read || read_stored_logit), .write_i(stem_valid || scratch_write),
        .read_pair_i(scratch_read_pair && !read_stored_logit),
        .write_pair_i(!stem_valid && scratch_write_pair),
        .data1_i(scratch_write_data1), .data1_o(scratch_read_data1),
        .read_adjacent_i(adjacent_read), .adjacent_address_i({12'd0,adjacent_address}),
        .adjacent_data_o(adjacent_byte),
        .read_skip_i(scratch_skip_read), .read_logit_i(read_stored_logit),
        .write_logit_i(scratch_write && graph_logit_phase),
        .read_address_i(read_stored_logit ? {22'd588,logit_read_index_i} : scratch_read_address),
        .write_address_i(stem_valid ? {14'b0,stem_outputs} : scratch_address),
        .skip_address_i(scratch_skip_address), .data_i(stem_valid ? {{56{stem_data[7]}},stem_data} : scratch_write_data),
        .data_o(scratch_read_data), .skip_data_o(scratch_skip_data), .error_o(scratch_error)
    );

    assign dma_ready=1'b1;
    assign raw_valid=1'b0;
    assign core_last=1'b0;
    assign raw_data=0;
    assign compact_block=0;
    assign compact_slot=0;
    for(genvar parity=0;parity<2;parity++) begin:side
      for(genvar rgb=0;rgb<3;rgb++) begin:channel
        localparam BYTE=parity*21+rgb*7;
        wire [55:0] weight_read_data;
        if(parity==0) assign shared_weight_data[rgb*56+:56]=weight_read_data;
        openeye_stem_psum_uram #(.WEIGHTS(parity==0)) stem_bank(
          .clk_i(clk_i),.stem_phase_i(shared_stem_phase),
          .pair_image_read_i(shared_pair_image_read[parity]),.pair_image_address_i(shared_pair_image_address[parity*12+:12]),
          .pair_image_data_o(shared_pair_image_data[BYTE*8+:56]),
          .image_read_i(shared_image_read[parity]),.image_write_i(shared_image_write[BYTE+:7]),
          .image_address_i(shared_image_address[parity*12+:12]),.image_data_o(shared_image_data[BYTE*8+:56]),
          .weight_read_i(parity==0 && shared_weight_read),.weight_write_i(parity==0 ? shared_weight_write[rgb*7+:7] : 7'd0),
          .weight_address_i(shared_weight_address),.weight_data_o(weight_read_data),.stem_data_i(shared_stem_data),
          .psum_read_i(2'b0),.psum_write_i(2'b0),.psum_address_i(20'b0),.psum_data_i(84'b0),.psum_data_o());
      end
    end
endmodule
