// Layer-wise MAC30 filter tiles. The 64-bit parameter port streams actual INT8
// weights. Each cycle broadcasts live activation bytes across the selected filters.
module openeye_filter_parallel #(parameter integer LANES=256, OVERLAP_OUTPUT=1, INPUT_LANES=2, SHARE_STRIP=1) (
    input wire [3365:0] rgb_request,
    output wire [3191:0] rgb_response,
    input wire stem_phase,
    input wire clk, reset, start, weight_valid_i,
    input wire [2:0] retained_i, input wire rank2_i,
    output wire weight_request_o,
    input wire [21:0] weight_base, output wire [21:0] weight_address,
    input wire [63:0] weight_word,
    input wire [19:0] source_base, output wire [19:0] source_address,
    output wire source_read, input wire signed [7:0] activation,
    input wire [55:0] adjacent_activation,
    output wire [15:0] compact_address,
    input wire [5:0] input_side, output_side,
    input wire [9:0] filters, input wire [3:0] groups,
    input wire kernel3, stride2,
    output wire valid, input wire ready, output wire accumulate,
    output wire second_valid, output wire [17:0] second_destination,
    output wire signed [20:0] second_partial, output wire [17:0] destination, output wire signed [20:0] partial,
    input wire strip_active_i,
    input wire [2559:0] strip_operands_i, input wire [191:0] strip_choices_i,
    input wire [2:0] strip_control_i,
    input wire [7:0] strip_emit_index_i,
    output wire [41:0] strip_selected_o,
    input wire [8:0] strip_weight_wr_address, strip_weight_rd_address,
    input wire [15:0] strip_weight_wr_valid,
    input wire [15:0] strip_weight_tags,
    output wire [2559:0] strip_weight_record,
    input wire strip_odd_write, two_quartets,
    input wire strip_issue,
    input wire [63:0] strip_payload,
    input wire strip_tail, strip_tail_lane, strip_tail_rank2, strip_tail_stage1,
    input wire [8:0] strip_tail_addr,
    input wire [3:0] strip_tail_bank,
    input wire [79:0] strip_tail_data,
    output wire done
);
    // Both independent quartets share one
    // DSP cascade.
    if (LANES!=256 || !OVERLAP_OUTPUT || INPUT_LANES!=2 || !SHARE_STRIP)
        initial $error("Expected the shared P256 two-channel schedule");
`ifndef SYNTHESIS
    always @(posedge clk) if(!reset && rank2_i) $fatal(1,"Legacy rank2 path");
`endif
    reg [1:0] pending_products;
    localparam IDLE=0, LOAD=1, ISSUE=2, DRAIN=3, EMIT=4, FINISH=5;
    localparam BANKS=LANES/8, BANK_BITS=$clog2(BANKS);
    reg [2:0] state;
    reg [21:0] weight_cursor;
    reg [9:0] filter_base;
    reg [3:0] group_index;
    reg [5:0] x,y,channel;
    reg [1:0] kx,ky;
    reg [BANK_BITS-1:0] load_bank;
    reg [9:0] weight_row, tap_row;
    reg [$clog2(LANES)-1:0] lane;
    reg [11:0] pixel;
    reg [17:0] filter_offset, output_address;
    reg [19:0] image_base, channel_offset;
    // Linear offset of input row x*stride and kernel row kx. Both advance
    // only at row boundaries; an activation read needs no row multiply.
    reg [11:0] pixel_row, kernel_row;
    wire [11:0] input_row_step = stride2 ? {input_side,1'b0} : input_side;
    wire [11:0] first_kernel_row = kernel3 ? -12'(input_side) : 12'd0;
    wire [11:0] image_plane=input_side*input_side;
    wire [11:0] output_plane=output_side*output_side;
    wire [7:0] ix=(stride2 ? {1'b0,x,1'b0} : {2'b0,x})+kx-kernel3;
    wire [7:0] iy=(stride2 ? {1'b0,y,1'b0} : {2'b0,y})+ky-kernel3;
    wire inside_image=ix<input_side && iy<input_side;
    wire last_tap=!kernel3 || (kx==2 && ky==2);
    wire last_tile=filter_base+LANES>=filters;
    wire [9:0] live_lanes=last_tile ? filters-filter_base : LANES;
    wire [BANK_BITS-1:0] final_bank=OVERLAP_OUTPUT ? (live_lanes-1'b1)>>3 : BANKS-1;
    wire last_load;
    wire [4:0] write_bank;
    wire [8:0] write_row;
    wire [1:0] write_enable;
    wire [63:0] write_data [0:1];
    // All 3x3 layers with two input lanes consume 288 rows.
    // Reuse the existing 224 spare rows for dense 14x14 convolutions
    // and stride-2 transitions too. Keep the stream format independent.
    wire compact_site=LANES==256 && INPUT_LANES==2 && kernel3 && !stride2 &&
                      input_side==7 && output_side==7 && filters==512 && groups==8;
    wire extra_ring = 1'b1;
    wire ring_mode=compact_site || (extra_ring && LANES==256 && INPUT_LANES==2 &&
                   kernel3 && !rank2_i && (output_side==14 || output_side==7));
    reg [3:0] read_page,write_page,tail_page;
    reg clear_unpack;
    wire before_overlap;
    wire more_panels=!last_tile || group_index+1<groups;
    wire ahead=ring_mode && more_panels && (state==ISSUE || state==DRAIN);
    wire unpack_load=(state==LOAD || ahead) && !clear_unpack;
    wire requesting=unpack_load && (state==LOAD || before_overlap);
    assign weight_request_o=requesting;
    wire [3:0] store_page=clear_unpack ? tail_page : write_page;
    always @(posedge clk) begin
        if(reset || start) begin
            read_page<=0;write_page<=0;tail_page<=0;clear_unpack<=0;
        end else begin
            clear_unpack<=ring_mode && last_load;
            if(ring_mode && last_load) begin
                tail_page<=write_page;read_page<=write_page;write_page<=write_page+4'd9;
            end
        end
    end
    openeye_p256_weight_unpack ingress(.clk(clk),.reset(reset),.load(unpack_load),
        .compact_rank3(compact_site && retained_i==3),.before_overlap(before_overlap),.word_valid(weight_valid_i && requesting),.retained(retained_i),.word_i(weight_word),
        .final_bank(final_bank),.kernel3(kernel3),.last_word(last_load),
        .bank_o(write_bank),.row_o(write_row),.write_o(write_enable),
        .even_o(write_data[0]),.odd_o(write_data[1]));
    wire last_lane=lane==LANES-1 || filter_base+{1'b0,lane}+1==filters;
    assign source_read=state==ISSUE && inside_image;
    wire [11:0] spatial_offset = pixel_row + kernel_row + iy;
    assign source_address=image_base+channel_offset+spatial_offset;
    reg [14:0] compact_group;
    assign compact_address=(channel_offset >> 2) + spatial_offset;
    assign weight_address=weight_cursor;
    assign destination=OVERLAP_OUTPUT ? emit_address : output_address;
    reg emitting, saved_accumulate;
    reg [$clog2(LANES)-1:0] emit_lane, emit_last;
    reg [17:0] emit_address;
    // Odd output planes alternate bank bit 0; the 196-word plane alternates bit 2.
    // Faster emission applies only to whole filter pairs for these graph geometries.
    wire pair_enabled=((output_side==28 && !kernel3) || output_side==1 || output_side==7 || output_side==14);
    assign second_valid=emitting && pair_enabled && emit_lane!=emit_last;
    assign second_destination=emit_address+output_plane;
    wire [$clog2(LANES)-1:0] next_lane=emit_lane+1'b1;
    wire emit_consumed=emitting && ready && (emit_lane==emit_last || (second_valid && next_lane==emit_last));
    wire capture=state==DRAIN && !read_q && !(|pending_products) && !product_q &&
                 (!OVERLAP_OUTPUT || !emitting || emit_consumed);

`ifndef SYNTHESIS
    integer seen_pixels=0, plane_starts=0, largest_pixel=0;
    always @(posedge clk) if (!reset && capture) begin
        if (output_side==0 || x>=output_side || y>=output_side ||
            {6'd0,pixel} !== (18'(x)*18'(output_side)+18'(y)))
            $fatal(1,"Spatial coordinate outside the pixel counter contract");
        if (!pixel) plane_starts++;
        if (pixel>largest_pixel) largest_pixel=pixel;
        seen_pixels++;
    end
    final $display("PIXEL_PASS checks=%0d planes=%0d largest=%0d",
                   seen_pixels,plane_starts,largest_pixel);
`endif
    assign valid=OVERLAP_OUTPUT ? emitting : state==EMIT;
    assign accumulate=OVERLAP_OUTPUT ? saved_accumulate : group_index!=0;
    assign done=state==FINISH && (!OVERLAP_OUTPUT || !emitting);
    always @(posedge clk) begin
        if(reset) emitting<=0;
        else if(OVERLAP_OUTPUT) begin
            if(emitting && ready) begin
                emit_lane<=next_lane+second_valid;
                emit_address<=second_destination+(second_valid ? output_plane : 0);
                if(emit_consumed) emitting<=0;
            end
            if(capture) begin
                emitting<=1;
                saved_accumulate<=group_index!=0;
                emit_lane<=0; emit_last<=live_lanes-1'b1;
                emit_address<=filter_offset+{6'd0,pixel};
            end
        end
    end

    wire strip_active=SHARE_STRIP && strip_active_i;
    wire [63:0] weights [0:INPUT_LANES-1][0:BANKS-1];
    for(genvar c=0;c<INPUT_LANES;c++) begin: channel_bank
        for(genvar b=0;b<BANKS;b++) begin: bank
            wire normal_write=write_enable[c] && (rank2_i
                ? (b<16 && write_bank==b%8 && write_row[0]==(b>=8))
                : write_bank==b);
            wire [8:0] normal_write_address=rank2_i ? write_row>>1 : 9'(write_row+{store_page,5'b0});
            wire [8:0] normal_read_address=rank2_i ? 9'(tap_row>>2) : 9'(tap_row/INPUT_LANES+{read_page,5'b0});
            if(SHARE_STRIP) begin: shared_weight
                // Each of the two existing DSP input banks retains one parity.
                // The canonical channels still use their original addresses.
                // The spare 8 tag bits of banks 16..31 carry the second
                // offset bit. No extra read port or feature-map replica.
                // A delayed third rank and a new packet may use opposite banks.
                // Share these muxes across eight banks of the same parity.
                wire late=(b<16 || strip_tail_rank2) && strip_tail && strip_tail_bank[0]==(b%2==1);
                wire tail_bank_hit=strip_tail_stage1 ? (strip_tail_bank[2:1]==2'((b/2)%4)) : (strip_tail_bank[3:1]==3'((b/2)%8));
                wire write_tail=late && tail_bank_hit && strip_tail_lane==(c==0);
                wire [63:0] shared_write_data = strip_active && b<16 ?
                    (late ? strip_tail_data[63:0] : strip_payload) : write_data[c];
                wire strip_write=strip_weight_wr_valid[b%16] && (strip_odd_write==(c==0));
                // Packed ranks and canonical channel rows are used by
                // different layers. Both fit in one 512x72 BRAM.
                (* ram_style="block" *) reg [71:0] mem[0:511];
                reg [71:0] q;
                wire [8:0] write_address=strip_active ? (late ? strip_tail_addr : strip_weight_wr_address) : normal_write_address;
                wire [8:0] read_address=strip_active ? strip_weight_rd_address : normal_read_address;
                wire [7:0] tags=strip_active ? (late ? (b<16 ? strip_tail_data[71:64] : strip_tail_data[79:72]) : strip_weight_tags[8*(b/16)+:8]) : 8'd0;
                always @(posedge clk) begin
                    if(strip_active ? strip_write || write_tail : normal_write)
                        mem[write_address] <= {tags,shared_write_data};
                    if(strip_active ? strip_issue : source_read)
                        q <= mem[read_address];
                end
                assign weights[c][b]=q[63:0];
                if(b<16) assign strip_weight_record[1152*(1-c)+72*b+:72]=q;
                else assign strip_weight_record[2304+128*(1-c)+8*(b-16)+:8]=q[71:64];
            end else begin: canonical_weight
                (* ram_style="block" *) reg [63:0] mem[0:(LANES==256 && INPUT_LANES==2 ? 512 : 576/INPUT_LANES)-1];
                reg [63:0] q;
                always @(posedge clk) begin
                    if(normal_write) mem[normal_write_address] <= write_data[c];
                    if(source_read) q <= mem[normal_read_address];
                end
                assign weights[c][b]=q;
            end
        end
    end
    if(!SHARE_STRIP) assign strip_weight_record='0;
    reg read_q, product_q;
    wire signed [24:0] sums [0:LANES-1];
    wire strip_capture=strip_control_i[2];
    wire save_pair=strip_active ? strip_capture : capture;
    wire clear_pair=reset || save_pair || (!strip_active && state==LOAD);
    // The first graph fetch is the clean handover edge. No dot product
    // can issue on it. A new RGB group replaces P on its first update.
    reg previous_stem;
    always @(posedge clk) previous_stem<=reset || stem_phase;
    wire handover=previous_stem && !stem_phase;
`ifndef SYNTHESIS
    always @(posedge clk) if (!reset) begin
        if (handover && (strip_active ? strip_control_i[0] : read_q))
            $fatal(1,"Unexpected operand on handover");
        if (!stem_phase && rgb_request[1681]) $fatal(1,"Overlapping stem and graph");
    end
`endif
    wire strip_operand_valid=strip_control_i[0];
    // In the compact schedule both DSPs of each pair contribute to
    // the same two PSUMs, one from each independent quartet.
    wire [63:0] operands = strip_active ? 64'd0 : {adjacent_activation,activation};
    for(genvar i=0;i<LANES;i+=2) begin: pair
        wire [15:0] samples_pair[0:1];
        wire [7:0] factors[0:1];
        wire signed [24:0] low,encoded_high;
        reg signed [24:0] saved_low,saved_high;
        for(genvar c=0;c<INPUT_LANES;c++) begin: multiply
            wire [7:0] broadcast=operands[8*c+:8];
            wire [7:0] sample0=weights[c][i/8][8*(i%8)+:8];
            wire [7:0] sample1=weights[c][i/8][8*(i%8)+8+:8];
            wire [15:0] samples;
            wire [7:0] factor;
            if(SHARE_STRIP) begin: strip_lane
                // Selector 3 is reserved for the original input-channel path.
                // The N:M offsets take values 0, 1 or 2. One LUT6 per bit.
                localparam integer HALF = (i/128)*16 + 96*c;
                localparam [63:0] MUX4 = 64'hff00_f0f0_cccc_aaaa;
                wire [9:0] lane_record=strip_operands_i[1280*c+10*(i/2)+:10];
                wire [1:0] choice=strip_active ? lane_record[1:0] : 2'd3;
                wire [15:0] canonical={sample1,sample0};
                for(genvar bit_id=0;bit_id<16;bit_id++) begin: mux
                    assign samples[bit_id]=MUX4[{choice,canonical[bit_id],
                        strip_choices_i[64+HALF+bit_id],strip_choices_i[32+HALF+bit_id],
                        strip_choices_i[HALF+bit_id]}];
                end
                // The two bit selects use one shared control and four
                // data inputs, so both truth tables fit in a LUT6_2.
                wire [7:0] payload=(c==0 || two_quartets) ? lane_record[9:2] : 8'd0;
                for(genvar k=0;k<4;k++) begin: pair_mux
                    openeye_p256_mux_pair pick(.a(broadcast[2*k+:2]),
                        .b(payload[2*k+:2]),.use_b(strip_active),.result(factor[2*k+:2]));
                end
            end else begin: basic_lane
                assign samples={sample1,sample0};
                assign factor=broadcast;
            end
            assign samples_pair[c]=samples;
            assign factors[c]=factor;
        end
        if (i<168) begin: time_shared
            openeye_p256_double_lane #(.NUMBER((i/2)%42)) mul(
                .clear_i(reset || handover || (!stem_phase && clear_pair)),
                .stem_i(stem_phase),.rgb_request(rgb_request[1683*(i/84)+:1683]),.rgb_result(rgb_response[38*(i/2)+:38]),
                .clk_i(clk),.enable_i(strip_active ? strip_operand_valid : read_q),
                .x0(samples_pair[0][7:0]),.x1(samples_pair[1][7:0]),
                .y0(samples_pair[0][15:8]),.y1(samples_pair[1][15:8]),
                .w0(factors[0]),.w1(factors[1]),
                .low_o(low),.encoded_high_o(encoded_high));
        end else begin: graph_only
            openeye_p256_rank_feedback mul(
                .clear_i(clear_pair),
                .clk_i(clk),.enable_i(strip_active ? strip_operand_valid : read_q),
                .x0(samples_pair[0][7:0]),.x1(samples_pair[1][7:0]),
                .y0(samples_pair[0][15:8]),.y1(samples_pair[1][15:8]),
                .w0(factors[0]),.w1(factors[1]),
                .low_o(low),.encoded_high_o(encoded_high));
        end
        // Snapshot both packed lanes only after the wrap counter has settled.
        always @(posedge clk) if(save_pair) begin
            saved_low<=low;
            saved_high<=encoded_high;
        end
        assign sums[i]=saved_low;
        assign sums[i+1]=saved_high;
    end
    wire [$clog2(LANES)-1:0] base_index = OVERLAP_OUTPUT ? emit_lane : lane;
    wire [$clog2(LANES)-1:0] strip_index= $clog2(LANES)'(strip_emit_index_i << 1);
    function automatic [24:0] select_psum_four(
        input [1:0] sel,
        input [24:0] a, b, c, d
    );
        // A 4:1 mux uses the six inputs of one LUT per result bit.
        localparam [63:0] MUX4 = 64'hff00_f0f0_cccc_aaaa;
        for (integer n=0;n<25;n++)
            select_psum_four[n] = MUX4[{sel,d[n],c[n],b[n],a[n]}];
    endfunction

    wire signed [24:0] selected, selected_second;
    if (LANES==256 && OVERLAP_OUTPUT) begin: paired_output
        wire [6:0] pair_index = strip_active ? strip_index[7:1] : base_index[7:1];
        wire [24:0] pair_result [0:1];
        for (genvar parity=0;parity<2;parity++) begin: bank
            wire [24:0] groups4 [0:31], groups16 [0:7], groups64 [0:1];
            for (genvar n=0;n<32;n++) begin: first_level
                assign groups4[n] = select_psum_four(pair_index[1:0],
                    sums[8*n+parity], sums[8*n+2+parity], sums[8*n+4+parity], sums[8*n+6+parity]);
            end
            for (genvar n=0;n<8;n++) begin: second_level
                assign groups16[n] = select_psum_four(pair_index[3:2],
                    groups4[4*n], groups4[4*n+1], groups4[4*n+2], groups4[4*n+3]);
            end
            for (genvar n=0;n<2;n++) begin: third_level
                assign groups64[n] = select_psum_four(pair_index[5:4],
                    groups16[4*n], groups16[4*n+1], groups16[4*n+2], groups16[4*n+3]);
            end
            assign pair_result[parity] = pair_index[6] ? groups64[1] : groups64[0];
        end
        // Subtract the lower lane's signed carry once at readout, not in
        // 128 simultaneous adders. Projection outputs can be single-lane.
        // The shared multipliers leave 18 low bits plus three wrap bits.
        // The other pairs leave 19 low bits plus two wrap bits.
        wire signed [2:0] carry=pair_index<84 ? pair_result[0][20:18] :
                                           {pair_result[0][20],pair_result[0][20:19]};
        wire signed [24:0] corrected_high=$signed(pair_result[1])-25'(carry);
        assign selected = !strip_active && base_index[0] ? corrected_high : pair_result[0];
        assign selected_second = corrected_high;
`ifndef SYNTHESIS
        always @(posedge clk)
            if (!reset && !strip_active && second_valid && base_index[0])
                $fatal(1, "Paired PSUM read must start at an even lane");
`endif
    end else begin: indexed_output
        assign selected = sums[strip_active ? strip_index : base_index];
        assign selected_second = sums[strip_active ? strip_index + 1'b1 : next_lane];
    end
    assign strip_selected_o = SHARE_STRIP ? {selected_second[20:0], selected[20:0]} : '0;
    assign partial=selected[20:0];
    assign second_partial=selected_second[20:0];
`ifndef SYNTHESIS
    always @(posedge clk) if(second_valid && ready && selected_second!=$signed(second_partial))
        $fatal(1,"Second partial exceeds scatter input width");
`endif
`ifndef SYNTHESIS
    always @(posedge clk) if(valid && ready && selected!=$signed(partial))
        $fatal(1,"Partial exceeds scatter input width");
`endif
    always @(posedge clk) begin
        read_q<=source_read;
        pending_products<={pending_products[0],read_q};
        product_q<=pending_products[1];
        if(requesting && weight_valid_i) weight_cursor<=weight_cursor+1'b1;
        if(reset) begin state<=IDLE;read_q<=0;pending_products<=0;product_q<=0;end
        else case(state)
            IDLE:if(start) begin
                state<=LOAD;weight_cursor<=weight_base;image_base<=source_base;
                filter_base<=0;group_index<=0;filter_offset<=0;compact_group<=0;
                weight_row<=0;load_bank<=0;pixel<=0;x<=0;y<=0;
                pixel_row<=0;kernel_row<=first_kernel_row;
                channel<=0;channel_offset<=0;kx<=0;ky<=0;tap_row<=0;lane<=0;
            end
            LOAD:if(weight_valid_i) begin
                load_bank<=load_bank==final_bank ? 0 : load_bank+1'b1;
                if(load_bank==final_bank) weight_row<=weight_row+1'b1;
                if(last_load) begin state<=ISSUE;weight_row<=0;end
            end
            ISSUE:begin
                // Skip all 64 channel positions of an out-of-image tap.
                if(!inside_image || channel==(rank2_i ? 60 : 64-INPUT_LANES)) begin
                    channel<=0;channel_offset<=0;
                    tap_row<={tap_row[9:6]+1'b1,6'b0};
                    if(!kernel3 || ky==2)begin
                        ky<=0;kx<=kx+1'b1;
                        kernel_row<=last_tap ? first_kernel_row : kernel_row+input_side;
                    end
                    else ky<=ky+1'b1;
                    if(last_tap)begin kx<=0;ky<=0;tap_row<=0;state<=DRAIN;end
                end else begin
                    channel<=channel+(rank2_i ? 4 : INPUT_LANES);
                    channel_offset<=channel_offset+(rank2_i ? 20'd12544 : image_plane*INPUT_LANES);
                    tap_row<=tap_row+(rank2_i ? 4 : INPUT_LANES);
                end
            end
            DRAIN,EMIT:if(state==DRAIN ? capture : ready) begin
                if(state==DRAIN && !OVERLAP_OUTPUT)begin
                    state<=EMIT;output_address<=filter_offset+{6'd0,pixel};lane<=0;
                end else begin
                lane<=lane+1'b1;output_address<=output_address+output_plane;
                if(OVERLAP_OUTPUT || last_lane)begin
                    lane<=0;state<=ISSUE;pixel<=pixel+1'b1;
                    if(y+1==output_side) begin
                        y<=0;x<=x+1'b1;
                        pixel_row<=x+1==output_side ? 12'd0 : pixel_row+input_row_step;
                        if(x+1==output_side)begin
                            x<=0;pixel<=0;state<=LOAD;
                            filter_base<=filter_base+LANES;filter_offset<=filter_offset+output_plane*LANES;
                            if(last_tile)begin
                                filter_base<=0;filter_offset<=0;group_index<=group_index+1'b1;
                                image_base<=image_base+{image_plane,6'b0};compact_group<=compact_group+{image_plane,3'b0};
                                if(group_index+1==groups)state<=FINISH;
                            end
                        end
                    end else y<=y+1'b1;
                end
            end
            end
            FINISH:if(done)state<=IDLE;
        endcase
    end
endmodule

// Value ranges for the ResNet-18 weights. For
// |x|,|y|<=127, x+(y<<19) fits a signed 27-bit DSP48E2 pre-adder.
// The two products can change lo by at most 32258. Only 11 -> 00 or
// 00 -> 11 in [18:17] crosses a multiple of 2^19. Each 64-channel
// partial has |sum| <= 127*sum(|w|) <= 1047242. Thus the quotient
// is in [-2,1]. Subtract it *after* selecting the pair.
module openeye_p256_rank_feedback(
    input wire clk_i, clear_i, enable_i,
    input wire signed [7:0] x0,x1,y0,y1,w0,w1,
    output wire signed [24:0] low_o, encoded_high_o
);
    reg [1:0] valid;
    reg [1:0] previous;
    reg signed [1:0] wraps;
    wire [47:0] pair_total;
`ifndef SYNTHESIS
    always @(posedge clk_i)
        if(enable_i && !clear_i &&
            (x0==8'sh80 || y0==8'sh80 || w0==8'sh80 ||
             x1==8'sh80 || y1==8'sh80 || w1==8'sh80))
            $fatal(1,"Operand outside the symmetric INT8 contract");
`endif
    always @(posedge clk_i) begin
        if(clear_i) begin
            valid<=0;
            previous<=0;
            wraps<=0;
        end else begin
            valid<={valid[0],enable_i};
            previous<=pair_total[18:17];
            case({previous,pair_total[18:17]})
                4'b1100: wraps<=wraps+2'sd1;
                4'b0011: wraps<=wraps-2'sd1;
                default: wraps<=wraps;
            endcase
        end
    end
`ifdef DOMINO_PORTABLE_DSP_SIM
    reg signed [7:0] a0,a1,b0,b1,f0,f1;
    reg signed [47:0] first,second,total;
    wire signed [26:0] top0={b0,19'b0}, top1={b1,19'b0};
    wire signed [26:0] op0=27'(top0)+27'(a0), op1=27'(top1)+27'(a1);
    always @(posedge clk_i) begin
        if(enable_i) begin
            a0<=x0; a1<=x1; b0<=y0; b1<=y1; f0<=w0; f1<=w1;
        end
        first<=op0*f0;
        second<=op1*f1;
        if(clear_i) total<=0;
        else if(valid[1]) total<=total+first+second;
    end
    assign pair_total=total;
`else
    wire [47:0] forward;
    for(genvar i=0;i<2;i++) begin: dot
        wire [7:0] high_byte=i==0 ? y0 : y1;
        wire [7:0] low_byte=i==0 ? x0 : x1;
        wire [7:0] weight=i==0 ? w0 : w1;
        // DSP 0 emits M. DSP 1 adds W=P, Z=PCIN and X+Y=M.
        localparam [8:0] MODE=(i==0) ? 9'b000000101 : 9'b010010101;
        wire [47:0] result, chain, prev;
        wire update, flush;
        if(i==0) begin
            assign prev=0;
            assign update=1'b1;
            assign flush=1'b0;
            assign forward=chain;
        end else begin
            assign prev=forward;
            assign update=valid[1];
            assign flush=clear_i;
            assign pair_total=result;
        end
        DSP48E2 #(
            .AMULTSEL("AD"),.BMULTSEL("B"),.PREADDINSEL("A"),
            .USE_MULT("MULTIPLY"),.USE_SIMD("ONE48"),
            .AREG(1),.BREG(1),.ACASCREG(1),.BCASCREG(1),.CREG(0),
            .DREG(1),.ADREG(0),.MREG(i),.PREG(1),
            .INMODEREG(0),.ALUMODEREG(0),.OPMODEREG(0),
            .CARRYINREG(0),.CARRYINSELREG(0)
        ) mac (
            .CLK(clk_i),.A({{3{high_byte[7]}},high_byte,19'b0}),
            .D({{19{low_byte[7]}},low_byte}),.B({{10{weight[7]}},weight}),
            .C(48'd0),.ACIN(30'b0),.BCIN(18'b0),
            .PCIN(prev),.PCOUT(chain),.P(result),
            .INMODE(5'b00100),.OPMODE(MODE),.ALUMODE(4'b0),
            .CARRYIN(1'b0),.CARRYINSEL(3'b0),.CARRYCASCIN(1'b0),.MULTSIGNIN(1'b0),
            .CEA1(1'b0),.CEA2(enable_i),.CEB1(1'b0),.CEB2(enable_i),
            .CEC(1'b0),.CED(enable_i),.CEAD(1'b0),.CEM(1'b1),.CEP(update),
            .CEALUMODE(1'b0),.CECARRYIN(1'b0),.CECTRL(1'b0),.CEINMODE(1'b0),
            .RSTA(1'b0),.RSTB(1'b0),.RSTC(1'b0),.RSTD(1'b0),.RSTALUMODE(1'b0),
            .RSTALLCARRYIN(1'b0),.RSTCTRL(1'b0),.RSTINMODE(1'b0),.RSTM(1'b0),.RSTP(flush)
        );
    end
`endif
    assign low_o={{4{wraps[1]}},wraps,pair_total[18:0]};
    assign encoded_high_o=pair_total[43:19];
endmodule

// Two DSP48E2s shared in time between the stem and the spatial engine.
// Shift 18 accommodates the full signed INT8 input domain of the stem,
// including (-128 << 18) - 128. The spatial PSUM bound is still 21 bits.
// P = low + (high << 18). Keep floor(low/2^18) for the readout correction.
module openeye_p256_joint_dot (
    input wire clk_i, clear_i, step_i, enable_i, first_i,
    input wire signed [7:0] x0,x1,y0,y1,w0,w1,
    output wire signed [24:0] low_o, encoded_high_o,
    output wire [37:0] stem_result_o
);
    wire [47:0] packed_sum;
    reg [2:0] valid, first;
    reg [1:0] prev;
    reg signed [2:0] wraps;
    // |delta| <= 32768, less than a quarter of 2^18. No wrap can
    // occur without crossing 11 -> 00 (positive) or 00 -> 11 (negative).
    wire [3:0] boundary={prev,packed_sum[17:16]};
    wire signed [2:0] next_wraps = first[2] ? {3{packed_sum[17]}} :
        boundary==4'b1100 ? wraps+3'sd1 :
        boundary==4'b0011 ? wraps-3'sd1 : wraps;
    always @(posedge clk_i) begin
        if (clear_i) begin
            valid<=0; first<=0; prev<=0; wraps<=0;
        end else if (step_i) begin
            valid<={valid[1:0],enable_i};
            first<={first[1:0],first_i && enable_i};
            if (valid[2]) begin
                prev<=packed_sum[17:16];
                wraps<=next_wraps;
            end
        end
    end
    assign low_o={{4{wraps[2]}},wraps,packed_sum[17:0]};
    assign encoded_high_o=packed_sum[42:18];
    // Seven rows, two products/row. |low|,|high| <= 229376 < 2^18.
    // The stem captures a cycle earlier than the spatial mux, so use
    // next_wraps. The upper lane borrows one iff the low lane is negative.
    assign stem_result_o={packed_sum[36:18],next_wraps[0],packed_sum[17:0]};

`ifdef DOMINO_PORTABLE_DSP_SIM
    reg signed [7:0] xl[0:1], yh[0:1], w[0:1];
    reg signed [47:0] product[0:1], result;
    always @(posedge clk_i) if (step_i) begin
        if (enable_i) begin
            xl[0]<=x0; xl[1]<=x1;
            yh[0]<=y0; yh[1]<=y1;
            w[0]<=w0; w[1]<=w1;
        end
        for (integer i=0; i<2; i=i+1)
            product[i]<=((48'(yh[i]) <<< 18)+48'(xl[i]))*w[i];
    end
    always @(posedge clk_i) begin
        if (clear_i) result<=0;
        else if (step_i && valid[1])
            result<=(first[1] ? 48'sd0 : result)+product[0]+product[1];
    end
    assign packed_sum=result;
`else
    wire [47:0] forward;
    for (genvar i=0;i<2;i++) begin: dot
        wire [7:0] hi=i==0 ? y0 : y1;
        wire [7:0] lo=i==0 ? x0 : x1;
        wire [7:0] factor=i==0 ? w0 : w1;
        // First DSP emits M. Second adds M and PCIN, plus P on all
        // updates except the first pair of a new seven-row window.
        wire [8:0] mode=i==0 ? 9'b000000101 :
            (first[1] ? 9'b000010101 : 9'b010010101);
        wire [47:0] value,chain,pc;
        wire take=step_i && enable_i;
        wire update, flush;
        if (i==0) begin
            assign pc=0;
            assign forward=chain;
            assign update=step_i;
            assign flush=1'b0;
        end else begin
            assign pc=forward;
            assign packed_sum=value;
            assign update=step_i && valid[1];
            assign flush=clear_i;
        end
        DSP48E2 #(
            .AMULTSEL("AD"),.BMULTSEL("B"),.PREADDINSEL("A"),
            .USE_MULT("MULTIPLY"),.USE_SIMD("ONE48"),
            .AREG(1),.BREG(1),.ACASCREG(1),.BCASCREG(1),.CREG(0),
            .DREG(1),.ADREG(0),.MREG(i),.PREG(1),
            .INMODEREG(0),.ALUMODEREG(0),.OPMODEREG(0),
            .CARRYINREG(0),.CARRYINSELREG(0)
        ) mac (
            .CLK(clk_i),.A({{4{hi[7]}},hi,18'b0}),
            .D({{19{lo[7]}},lo}),.B({{10{factor[7]}},factor}),
            .C(48'd0),.ACIN(30'b0),.BCIN(18'b0),
            .PCIN(pc),.PCOUT(chain),.P(value),
            .INMODE(5'b00100),.OPMODE(mode),.ALUMODE(4'b0),
            .CARRYIN(1'b0),.CARRYINSEL(3'b0),.CARRYCASCIN(1'b0),.MULTSIGNIN(1'b0),
            .CEA1(1'b0),.CEA2(take),.CEB1(1'b0),.CEB2(take),
            .CEC(1'b0),.CED(take),.CEAD(1'b0),.CEM(step_i),
            .CEP(update),
            .CEALUMODE(1'b0),.CECARRYIN(1'b0),.CECTRL(1'b0),.CEINMODE(1'b0),
            .RSTA(1'b0),.RSTB(1'b0),.RSTC(1'b0),.RSTD(1'b0),
            .RSTINMODE(1'b0),.RSTALUMODE(1'b0),.RSTCTRL(1'b0),
            .RSTALLCARRYIN(1'b0),.RSTM(1'b0),.RSTP(flush)
        );
    end
`endif
endmodule

// Two independent one-bit 2:1 selectors with the same control.
// I5=1 selects the high truth table for O6. O5 uses the low half.
module openeye_p256_mux_pair (
    input wire [1:0] a,b,
    input wire use_b,
    output wire [1:0] result
);
    localparam [63:0] INIT=64'hff00_f0f0_cccc_aaaa;
`ifdef DOMINO_PORTABLE_DSP_SIM
    wire [4:0] idx={use_b,b[1],a[1],b[0],a[0]};
    assign result={INIT[{1'b1,idx}],INIT[{1'b0,idx}]};
`else
    LUT6_2 #(.INIT(INIT)) gate (
        .I0(a[0]),.I1(b[0]),.I2(a[1]),.I3(b[1]),.I4(use_b),.I5(1'b1),
        .O5(result[0]),.O6(result[1]));
`endif
endmodule
