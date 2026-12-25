// A shared path for 2:4, 3:4 and 4:4. Expanded ROMs, including Dense,
// also use both DSPs of the pair and the identical activation windows.
wire stage1_rank3 = retained==3;
wire stage1_strip = rank2 && (retained==2 || stage1_rank3 || retained==4) &&
                    (instruction_address_o==0 || instruction_address_o==13 ||
                     instruction_address_o==27 || instruction_address_o==40);
wire stage1_full_schedule = 1'b0;
wire stage2_enabled = 1'b1;
wire stage2_full_schedule = 1'b0;
wire stride2_enabled = 1'b1;
wire stage2_strip = stage2_enabled && (retained==3 || retained==4) && cache_valid_i &&
                    cache_region_i==(source_base!=0) &&
                    ((stride2_enabled && instruction_address_o==54) || instruction_address_o==79 || instruction_address_o==122 ||
                     instruction_address_o==139);
wire stage3_enabled = 1'b1;
wire stage3_full_schedule = 1'b0;
// Each half takes 216 rows at 3:4 or 144 at 2:4. Two 288-row
// dense halves do not fit. Leave Dense on the 256-filter path.
wire stage3_strip = stage3_enabled && (retained==2 || retained==3) &&
                    cache_valid_i && cache_region_i==(source_base!=0) &&
                    (instruction_address_o==157 || instruction_address_o==190 ||
                     instruction_address_o==289 || instruction_address_o==354);
wire stage4_enabled = 1'b1;
wire stage4_full_schedule = 1'b0;
// Groups of 64 inputs and four 128-filter pages. 4:4 still uses
// the 256-filter path on this graph and never consumes split packets.
wire stage4_target = retained==3 && stage4_enabled &&
    (instruction_address_o==549 || instruction_address_o==936 || instruction_address_o==1193);
wire stage4_strip = stage4_target && cache_valid_i && cache_region_i==(source_base!=0);
`ifndef SYNTHESIS
always @(posedge clk_i) if(rst_ni && spatial_start && stage4_target && !stage4_strip)
    $fatal(1,"Unavailable 7x7 companion for split stream");
`endif
wire pixel_site = stage1_strip || stage2_strip || stage3_strip || stage4_strip;
wire pair_site=1'b0;
reg strip_site, run_stage1, run_stage3, run_stage4, run_stride2;
always @(posedge clk_i) begin
    if (!rst_ni || state==NEXT) begin
        {strip_site,run_stage1,run_stage3,run_stage4,run_stride2} <= 5'd0;
    end else if (state==FETCH) begin
        {strip_site,run_stage1,run_stage3,run_stage4,run_stride2} <=
            {pixel_site,stage1_strip,stage3_strip,stage4_strip,stride2};
    end
end
`ifndef SYNTHESIS
always @(posedge clk_i) if (rst_ni && spatial_work && spatial_site) begin
    if ({strip_site,run_stage1,run_stage3,run_stage4,run_stride2} !==
        {pixel_site,stage1_strip,stage3_strip,stage4_strip,stride2})
        $fatal(1,"Dispatch changed while instruction was active");
end
`endif
wire strip_acc;
wire pair_load=1'b0;
wire strip_load, strip_done, strip_valid;
wire [17:0] strip_addr0, strip_addr1, base_addr0, base_addr1;
wire [20:0] base_partial, base_partial1;
wire [41:0] strip_partials, strip_selected;
wire base_done, base_valid, base_acc, base_second;
wire [21:0] base_weight_address;
reg [21:0] strip_weight_address;
always @(posedge clk_i)
    if (!rst_ni) strip_weight_address <= 0;
    else if (pixel_site && spatial_start) strip_weight_address <= rom_base;
    else if (strip_site && strip_load && weight_valid_i)
        strip_weight_address <= strip_weight_address + 1'b1;
assign spatial_weight_address = strip_site ? strip_weight_address : base_weight_address;
assign spatial_done = strip_site ? spatial_work && strip_done : base_done;
assign spatial_valid = strip_site ? strip_valid : base_valid;
wire strip_second;
assign spatial_second = strip_site ? strip_second : base_second;
assign spatial_acc = strip_site ? strip_acc : base_acc;
assign spatial_addr0 = strip_site ? strip_addr0 : base_addr0;
assign spatial_addr1 = strip_site ? strip_addr1 : base_addr1;
assign {spatial_partial1,spatial_partial} = strip_site ? strip_partials : {base_partial1,base_partial};
wire [2559:0] strip_operands;
wire [191:0] strip_choices;
wire [2:0] strip_control;
wire [7:0] strip_emit_index;
wire [8:0] strip_weight_wr_address, strip_weight_rd_address;
wire [15:0] strip_weight_wr_valid;
wire [15:0] strip_weight_tags;
wire [2559:0] strip_weight_record;
wire strip_odd_write, two_quartets;
wire strip_issue;
wire strip_read;
wire [8:0] strip_read_channel;
wire [63:0] strip_payload;
wire strip_tail, strip_tail_lane, strip_tail_rank2, strip_tail_stage1;
wire [3:0] strip_tail_bank;
wire [8:0] strip_tail_addr;
wire [79:0] strip_tail_data;
assign stage1_channel=strip_read_channel;
assign stage1_read=strip_site && strip_read;
openeye_stage2_strip_layer strip_kernel(
    .stage1(run_stage1),.stage3(run_stage3),.stage4(run_stage4),.sink_second(strip_second),.stride2(run_stride2),.rank2_stream(run_retained==2),.stage1_full_schedule,
    .stage2_full_schedule(run_stage4 ? stage4_full_schedule : run_stage3 ? stage3_full_schedule : stage2_full_schedule),.stage1_data({adjacent_data,memory_data_i[7:0]}),
    .read4(strip_read),.read_pixel(stage1_pixel),.read_channel(strip_read_channel),
    .operands(strip_operands),.choices(strip_choices),.mac_control(strip_control),
    .mac_emit_index(strip_emit_index),.mac_selected(strip_selected),
    .clk(clk_i),.reset(!rst_ni),.start(spatial_start && pixel_site),.dense_stream(retained==4),
    .act_write(1'b0),.act_byte(8'd0),.cache_data(32'd0),.issue(strip_issue),
    .strip_weight_wr_address,.strip_weight_rd_address,.strip_weight_wr_valid,
    .strip_payload,.strip_tail,.strip_tail_lane,.strip_tail_addr,.strip_tail_bank,.strip_tail_data,.strip_tail_rank2,.strip_tail_stage1,
    .strip_weight_tags,.strip_weight_record,.strip_odd_write,.two_quartets,
    .weight_valid(weight_valid_i && strip_site),
    .weight(spatial_weight_data),.weight_ready(strip_load),.done(strip_done),
    .sink_ready(dual_ready),.sink_valid(strip_valid),.sink_acc(strip_acc),
    .sink_addr0(strip_addr0),.sink_addr1(strip_addr1),.sink_partials(strip_partials));
