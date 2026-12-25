// One 256-output tile, either 64 filters x 4 pixels or 128 filters x 2 pixels.
module openeye_stage2_strip_layer(
    input wire clk,reset,start,dense_stream,act_write,input wire [7:0] act_byte,
    input wire stage1,stage3,stage4,stride2,rank2_stream,stage1_full_schedule,stage2_full_schedule,input wire [31:0] stage1_data,
    output wire cache_read, cache_write,
    output wire [14:0] cache_read_address, cache_write_address,
    output wire [1:0] cache_write_lane,
    input wire [31:0] cache_data,
    input wire weight_valid,input wire [63:0] weight,
    output wire weight_ready,done,issue,error,read4,
    output wire [11:0] read_pixel,output wire [8:0] read_channel,output wire [31:0] read_data,
    output wire [2559:0] operands, output wire [191:0] choices,output wire [2:0] mac_control,output wire [7:0] mac_emit_index, input wire [41:0] mac_selected,
    output wire [8:0] strip_weight_wr_address, strip_weight_rd_address,
    output wire [15:0] strip_weight_wr_valid,
    output wire [15:0] strip_weight_tags,
    output wire strip_odd_write, two_quartets,
    input wire [2559:0] strip_weight_record,
    input wire sink_ready,output wire sink_valid,sink_acc,sink_second,
    output wire [63:0] strip_payload,
    output reg strip_tail, strip_tail_lane, strip_tail_rank2, strip_tail_stage1,
    output reg [8:0] strip_tail_addr, output reg [3:0] strip_tail_bank,
    output reg [79:0] strip_tail_data,
    output wire [17:0] sink_addr0,sink_addr1,output wire [41:0] sink_partials
);
    localparam IDLE=0,LOAD=1,RUN=2,END_GROUP=3,FINISHED=4;
    reg [2:0] state,slot;
    reg [3:0] block_id;
    reg [3:0] wt,wq;
    reg [5:0] dense_offset;
    reg dense;
    reg [2:0] group_id;
    wire [2:0] last_group=stage4 ? 7 : stage3 ? (stride2 ? 1 : 3) : (stage1 || stride2 ? 0 : 1);
    reg [1:0] ended_half,saved_half;
    reg ended_single,saved_single;
    wire right_single;
    wire [1:0] half_filters;
    assign done=state==FINISHED;
    // Compact panels fit in two half banks (144 or 216 rows).
    // The stage-2 dense groups require 288 rows each. Reverse the 16
    // blocks of 32 addresses for group 1: 15..9 are available while
    // group 0 still reads blocks 0..8. Wait before writing blocks 8,7.
    // One panel = one group at stage 2, half a group at stage 3.
    wire overlap_allowed = 1'b1;
    wire dense_overlap = 1'b1;
    wire use_pages=!stage1 && (!dense || dense_overlap) && two_quartets;
    reg [4:0] write_panel;
    reg [1:0] page_full;
    wire [4:0] last_panel=stage4 ? 5'd31 : stage3 ? {1'b0,last_group,1'b1} : {2'b0,last_group};
    wire [4:0] current_panel=stage4 ? {group_id,half_filters} : stage3 ? {1'b0,group_id,half_filters[0]} : {2'b0,group_id};
    wire next_pending=write_panel<=last_panel;
    reg all_loaded;
    wire page_empty=!page_full[write_panel[0]];
    wire dense_safe=!dense || wt<7 || !(|page_full);
    wire load_window=state==LOAD || state==RUN || state==END_GROUP;
    assign weight_ready=use_pages ?
        load_window && next_pending && !all_loaded && page_empty && dense_safe &&
        (overlap_allowed || !(|page_full)) : state==LOAD;
    wire load=weight_ready && weight_valid;
    wire two_ranks=rank2_stream;
    reg [63:0] masks;
    wire r2_compact=two_ranks && (&masks[63:60]);
    wire last_slot=slot==(two_ranks ? (r2_compact ? 3'd3 : 3'd4) : masks[35] ? 3'd5 : 3'd6);
    wire last_block=block_id==(stage1 ? 4'd3 : 4'd7);
    wire end_quartet=dense ? dense_offset==(stage1 ? 6'd31 : 6'd63) : last_slot && last_block;
    wire [1:0] final_rank=(dense || (stage1 ? stage1_full_schedule : stage2_full_schedule)) ? 2'd3 : two_ranks ? 2'd1 : 2'd2;
    wire [11:0] last_output_tile=stage4 ? 12'd48 : stage1 ? 12'd3132 : stage3 ? 12'd194 : 12'd782;

    // Both geometries use channel pair 0/1 in scratch and 2/3 in the
    // existing companion. There is no stage-specific feature-map store.
    assign cache_read_address=0;
    assign cache_write_address=0;
    assign cache_write_lane=0;
    assign cache_write=0;
    assign cache_read=0;
    assign read_data=stage1_data;

    wire [11:0] pixel;
    wire [3:0] tap,quartet;
    wire [1:0] rank_id;
    wire [127:0] samples, odd_samples;
    assign two_quartets=1'b1;
    assign strip_odd_write=two_quartets && wq[0];
    wire [2:0] reader_group;
    wire issue_valid, reader_done;
    reg drain,emitting,read_valid,product_valid;
    reg [1:0] pending_products;
    wire panel_ready=!use_pages || page_full[current_panel[0]];
    wire consume=state==RUN && !drain && reader_group==group_id && panel_ready;
    wire end_panel_load=load && end_quartet && wq==15 && wt==8;
    assign issue=consume && issue_valid;
    // A group starts activation prefetch only after loading its weights. The
    // next group can prefetch once the previous group's reader has advanced.
    wire allow_read=state==RUN && read_channel[8:6]==group_id;
    wire request;
    assign read4=request && allow_read;
    openeye_stage2_strip_reader reader(.clk,.reset,.start,.stage1,.stage3,.stage4,.stride2,.half_filters,.right_single,.two_quartets,.final_rank,.read_ready(allow_read),
        .read_valid(request),.read_pixel,.read_channel,.read_data,.issue_ready(consume),
        .issue_valid,.group_id(reader_group),.output_pixel(pixel),.tap,.quartet,.rank_id,.samples,.odd_samples,.done(reader_done));
    wire last_tile_issue=(tap==(!stride2 && pixel>=(stage4 ? 12'd42 : stage1 ? 12'd3080 : stage3 ? 12'd182 : 12'd756) ? 5 : 8)) && quartet==(two_quartets ? 14 : 15) && rank_id==final_rank;
    reg [11:0] ended_pixel,saved_pixel;
    reg [7:0] emit_index;
    reg [1:0] read_rank;
    wire padded_rank = !dense && (two_ranks ? read_rank[1] : (&read_rank));
    // An empty slot still traverses the issue and drain counters.
    // Suppress its DSP update once at the shared clock enable instead
    // of forcing 256 independent eight-bit payloads to zero.
    wire operand_valid=read_valid && !padded_rank;
    // Select three candidates once, in parallel with the BRAM read. Each
    // filter's tag then selects one of those, or the ordinary weight pair.
    for(genvar h=0; h<2; h++) begin: parity
      wire [127:0] pxs=h==0 ? samples : odd_samples;
      for(genvar pixel_index=0; pixel_index<4; pixel_index++) begin: rank_samples
        wire [31:0] px = (!stage1 && pixel_index>=2) ?
            pxs[32*(pixel_index%2)+:32] : pxs[32*pixel_index+:32];
        for(genvar d=0; d<3; d++) begin: offset
            wire [1:0] slot_id = rank_id + 2'(d);
            reg [7:0] value_q;
            always @(posedge clk) if(issue) value_q <= px[8*slot_id+:8];
            assign choices[96*h+32*d+8*pixel_index+:8] = value_q;
        end
      end
    end
    wire ready;
    wire emit_done=emitting && ready && (&emit_index[6:0]);
    wire capture=drain && !read_valid && !(|pending_products) && !product_valid && (!emitting || emit_done);
    // Pair order of the completed PSUM registers is [bank][filter].
    // Preserve the original channel-major emission sequence in both modes.
    assign mac_emit_index = stage1 ? {1'b0,emit_index[0],emit_index[6:1]} : emit_index;
    wire write_second_rank=r2_compact ? (slot==2) : (slot==2 || slot==(two_ranks ? 3'd4 : 3'd5));
    wire write_third_rank=!two_ranks && (slot==3 || slot==6);
    // Two 128-filter sets. Ranks 0 and 1 take rows 0..143,
    // rank 2 takes rows 144..215, bit 8 selects the filter set.
    wire [1:0] dense_rank=stage1 ? dense_offset[4:3] : dense_offset[5:4];
    wire [7:0] wr_half=write_third_rank ? 8'd144+{1'b0,wt,wq[3:1]} :
                       {wt,wq[3:1],write_second_rank};
    wire [7:0] rd_half=rank_id==2 ? 8'd144+{1'b0,tap,quartet[3:1]} :
                       {tap,quartet[3:1],rank_id[0]};
    // The one-quartet control needs twice the rows and is used only at
    // stages 1 and 2. The physical build always reads both parities.
    wire [8:0] wr_old=write_third_rank ? 9'd288+{1'b0,wt,wq} : {wt,wq,write_second_rank};
    wire [8:0] rd_old=rank_id==2 ? 9'd288+{1'b0,tap,quartet} : {tap,quartet,rank_id[0]};
    wire [3:0] dense_write_tap=wt^{4{use_pages && write_panel[0]}};
    wire [3:0] dense_read_tap=tap^{4{use_pages && current_panel[0]}};
    assign strip_weight_wr_address=dense ? {dense_write_tap,wq[3:1],dense_rank} :
        two_quartets ? {use_pages && write_panel[0],wr_half} : wr_old;
    assign strip_weight_rd_address=dense ? {dense_read_tap,quartet[3:1],rank_id} :
        two_quartets ? {use_pages && current_panel[0],rd_half} : rd_old;

    // Idea H11/H16: Zero-divider LUT6 (3,3,2) Base-6 2:4 mask sub-block decoders (22b -> 8x4b masks)
    function automatic [11:0] dec_b6_3(input [7:0] code);
        case (code)
            8'd0: dec_b6_3 = 12'h333;
            8'd1: dec_b6_3 = 12'h335;
            8'd2: dec_b6_3 = 12'h336;
            8'd3: dec_b6_3 = 12'h339;
            8'd4: dec_b6_3 = 12'h33a;
            8'd5: dec_b6_3 = 12'h33c;
            8'd6: dec_b6_3 = 12'h353;
            8'd7: dec_b6_3 = 12'h355;
            8'd8: dec_b6_3 = 12'h356;
            8'd9: dec_b6_3 = 12'h359;
            8'd10: dec_b6_3 = 12'h35a;
            8'd11: dec_b6_3 = 12'h35c;
            8'd12: dec_b6_3 = 12'h363;
            8'd13: dec_b6_3 = 12'h365;
            8'd14: dec_b6_3 = 12'h366;
            8'd15: dec_b6_3 = 12'h369;
            8'd16: dec_b6_3 = 12'h36a;
            8'd17: dec_b6_3 = 12'h36c;
            8'd18: dec_b6_3 = 12'h393;
            8'd19: dec_b6_3 = 12'h395;
            8'd20: dec_b6_3 = 12'h396;
            8'd21: dec_b6_3 = 12'h399;
            8'd22: dec_b6_3 = 12'h39a;
            8'd23: dec_b6_3 = 12'h39c;
            8'd24: dec_b6_3 = 12'h3a3;
            8'd25: dec_b6_3 = 12'h3a5;
            8'd26: dec_b6_3 = 12'h3a6;
            8'd27: dec_b6_3 = 12'h3a9;
            8'd28: dec_b6_3 = 12'h3aa;
            8'd29: dec_b6_3 = 12'h3ac;
            8'd30: dec_b6_3 = 12'h3c3;
            8'd31: dec_b6_3 = 12'h3c5;
            8'd32: dec_b6_3 = 12'h3c6;
            8'd33: dec_b6_3 = 12'h3c9;
            8'd34: dec_b6_3 = 12'h3ca;
            8'd35: dec_b6_3 = 12'h3cc;
            8'd36: dec_b6_3 = 12'h533;
            8'd37: dec_b6_3 = 12'h535;
            8'd38: dec_b6_3 = 12'h536;
            8'd39: dec_b6_3 = 12'h539;
            8'd40: dec_b6_3 = 12'h53a;
            8'd41: dec_b6_3 = 12'h53c;
            8'd42: dec_b6_3 = 12'h553;
            8'd43: dec_b6_3 = 12'h555;
            8'd44: dec_b6_3 = 12'h556;
            8'd45: dec_b6_3 = 12'h559;
            8'd46: dec_b6_3 = 12'h55a;
            8'd47: dec_b6_3 = 12'h55c;
            8'd48: dec_b6_3 = 12'h563;
            8'd49: dec_b6_3 = 12'h565;
            8'd50: dec_b6_3 = 12'h566;
            8'd51: dec_b6_3 = 12'h569;
            8'd52: dec_b6_3 = 12'h56a;
            8'd53: dec_b6_3 = 12'h56c;
            8'd54: dec_b6_3 = 12'h593;
            8'd55: dec_b6_3 = 12'h595;
            8'd56: dec_b6_3 = 12'h596;
            8'd57: dec_b6_3 = 12'h599;
            8'd58: dec_b6_3 = 12'h59a;
            8'd59: dec_b6_3 = 12'h59c;
            8'd60: dec_b6_3 = 12'h5a3;
            8'd61: dec_b6_3 = 12'h5a5;
            8'd62: dec_b6_3 = 12'h5a6;
            8'd63: dec_b6_3 = 12'h5a9;
            8'd64: dec_b6_3 = 12'h5aa;
            8'd65: dec_b6_3 = 12'h5ac;
            8'd66: dec_b6_3 = 12'h5c3;
            8'd67: dec_b6_3 = 12'h5c5;
            8'd68: dec_b6_3 = 12'h5c6;
            8'd69: dec_b6_3 = 12'h5c9;
            8'd70: dec_b6_3 = 12'h5ca;
            8'd71: dec_b6_3 = 12'h5cc;
            8'd72: dec_b6_3 = 12'h633;
            8'd73: dec_b6_3 = 12'h635;
            8'd74: dec_b6_3 = 12'h636;
            8'd75: dec_b6_3 = 12'h639;
            8'd76: dec_b6_3 = 12'h63a;
            8'd77: dec_b6_3 = 12'h63c;
            8'd78: dec_b6_3 = 12'h653;
            8'd79: dec_b6_3 = 12'h655;
            8'd80: dec_b6_3 = 12'h656;
            8'd81: dec_b6_3 = 12'h659;
            8'd82: dec_b6_3 = 12'h65a;
            8'd83: dec_b6_3 = 12'h65c;
            8'd84: dec_b6_3 = 12'h663;
            8'd85: dec_b6_3 = 12'h665;
            8'd86: dec_b6_3 = 12'h666;
            8'd87: dec_b6_3 = 12'h669;
            8'd88: dec_b6_3 = 12'h66a;
            8'd89: dec_b6_3 = 12'h66c;
            8'd90: dec_b6_3 = 12'h693;
            8'd91: dec_b6_3 = 12'h695;
            8'd92: dec_b6_3 = 12'h696;
            8'd93: dec_b6_3 = 12'h699;
            8'd94: dec_b6_3 = 12'h69a;
            8'd95: dec_b6_3 = 12'h69c;
            8'd96: dec_b6_3 = 12'h6a3;
            8'd97: dec_b6_3 = 12'h6a5;
            8'd98: dec_b6_3 = 12'h6a6;
            8'd99: dec_b6_3 = 12'h6a9;
            8'd100: dec_b6_3 = 12'h6aa;
            8'd101: dec_b6_3 = 12'h6ac;
            8'd102: dec_b6_3 = 12'h6c3;
            8'd103: dec_b6_3 = 12'h6c5;
            8'd104: dec_b6_3 = 12'h6c6;
            8'd105: dec_b6_3 = 12'h6c9;
            8'd106: dec_b6_3 = 12'h6ca;
            8'd107: dec_b6_3 = 12'h6cc;
            8'd108: dec_b6_3 = 12'h933;
            8'd109: dec_b6_3 = 12'h935;
            8'd110: dec_b6_3 = 12'h936;
            8'd111: dec_b6_3 = 12'h939;
            8'd112: dec_b6_3 = 12'h93a;
            8'd113: dec_b6_3 = 12'h93c;
            8'd114: dec_b6_3 = 12'h953;
            8'd115: dec_b6_3 = 12'h955;
            8'd116: dec_b6_3 = 12'h956;
            8'd117: dec_b6_3 = 12'h959;
            8'd118: dec_b6_3 = 12'h95a;
            8'd119: dec_b6_3 = 12'h95c;
            8'd120: dec_b6_3 = 12'h963;
            8'd121: dec_b6_3 = 12'h965;
            8'd122: dec_b6_3 = 12'h966;
            8'd123: dec_b6_3 = 12'h969;
            8'd124: dec_b6_3 = 12'h96a;
            8'd125: dec_b6_3 = 12'h96c;
            8'd126: dec_b6_3 = 12'h993;
            8'd127: dec_b6_3 = 12'h995;
            8'd128: dec_b6_3 = 12'h996;
            8'd129: dec_b6_3 = 12'h999;
            8'd130: dec_b6_3 = 12'h99a;
            8'd131: dec_b6_3 = 12'h99c;
            8'd132: dec_b6_3 = 12'h9a3;
            8'd133: dec_b6_3 = 12'h9a5;
            8'd134: dec_b6_3 = 12'h9a6;
            8'd135: dec_b6_3 = 12'h9a9;
            8'd136: dec_b6_3 = 12'h9aa;
            8'd137: dec_b6_3 = 12'h9ac;
            8'd138: dec_b6_3 = 12'h9c3;
            8'd139: dec_b6_3 = 12'h9c5;
            8'd140: dec_b6_3 = 12'h9c6;
            8'd141: dec_b6_3 = 12'h9c9;
            8'd142: dec_b6_3 = 12'h9ca;
            8'd143: dec_b6_3 = 12'h9cc;
            8'd144: dec_b6_3 = 12'ha33;
            8'd145: dec_b6_3 = 12'ha35;
            8'd146: dec_b6_3 = 12'ha36;
            8'd147: dec_b6_3 = 12'ha39;
            8'd148: dec_b6_3 = 12'ha3a;
            8'd149: dec_b6_3 = 12'ha3c;
            8'd150: dec_b6_3 = 12'ha53;
            8'd151: dec_b6_3 = 12'ha55;
            8'd152: dec_b6_3 = 12'ha56;
            8'd153: dec_b6_3 = 12'ha59;
            8'd154: dec_b6_3 = 12'ha5a;
            8'd155: dec_b6_3 = 12'ha5c;
            8'd156: dec_b6_3 = 12'ha63;
            8'd157: dec_b6_3 = 12'ha65;
            8'd158: dec_b6_3 = 12'ha66;
            8'd159: dec_b6_3 = 12'ha69;
            8'd160: dec_b6_3 = 12'ha6a;
            8'd161: dec_b6_3 = 12'ha6c;
            8'd162: dec_b6_3 = 12'ha93;
            8'd163: dec_b6_3 = 12'ha95;
            8'd164: dec_b6_3 = 12'ha96;
            8'd165: dec_b6_3 = 12'ha99;
            8'd166: dec_b6_3 = 12'ha9a;
            8'd167: dec_b6_3 = 12'ha9c;
            8'd168: dec_b6_3 = 12'haa3;
            8'd169: dec_b6_3 = 12'haa5;
            8'd170: dec_b6_3 = 12'haa6;
            8'd171: dec_b6_3 = 12'haa9;
            8'd172: dec_b6_3 = 12'haaa;
            8'd173: dec_b6_3 = 12'haac;
            8'd174: dec_b6_3 = 12'hac3;
            8'd175: dec_b6_3 = 12'hac5;
            8'd176: dec_b6_3 = 12'hac6;
            8'd177: dec_b6_3 = 12'hac9;
            8'd178: dec_b6_3 = 12'haca;
            8'd179: dec_b6_3 = 12'hacc;
            8'd180: dec_b6_3 = 12'hc33;
            8'd181: dec_b6_3 = 12'hc35;
            8'd182: dec_b6_3 = 12'hc36;
            8'd183: dec_b6_3 = 12'hc39;
            8'd184: dec_b6_3 = 12'hc3a;
            8'd185: dec_b6_3 = 12'hc3c;
            8'd186: dec_b6_3 = 12'hc53;
            8'd187: dec_b6_3 = 12'hc55;
            8'd188: dec_b6_3 = 12'hc56;
            8'd189: dec_b6_3 = 12'hc59;
            8'd190: dec_b6_3 = 12'hc5a;
            8'd191: dec_b6_3 = 12'hc5c;
            8'd192: dec_b6_3 = 12'hc63;
            8'd193: dec_b6_3 = 12'hc65;
            8'd194: dec_b6_3 = 12'hc66;
            8'd195: dec_b6_3 = 12'hc69;
            8'd196: dec_b6_3 = 12'hc6a;
            8'd197: dec_b6_3 = 12'hc6c;
            8'd198: dec_b6_3 = 12'hc93;
            8'd199: dec_b6_3 = 12'hc95;
            8'd200: dec_b6_3 = 12'hc96;
            8'd201: dec_b6_3 = 12'hc99;
            8'd202: dec_b6_3 = 12'hc9a;
            8'd203: dec_b6_3 = 12'hc9c;
            8'd204: dec_b6_3 = 12'hca3;
            8'd205: dec_b6_3 = 12'hca5;
            8'd206: dec_b6_3 = 12'hca6;
            8'd207: dec_b6_3 = 12'hca9;
            8'd208: dec_b6_3 = 12'hcaa;
            8'd209: dec_b6_3 = 12'hcac;
            8'd210: dec_b6_3 = 12'hcc3;
            8'd211: dec_b6_3 = 12'hcc5;
            8'd212: dec_b6_3 = 12'hcc6;
            8'd213: dec_b6_3 = 12'hcc9;
            8'd214: dec_b6_3 = 12'hcca;
            8'd215: dec_b6_3 = 12'hccc;
            default: dec_b6_3 = 12'h333;
        endcase
    endfunction
    function automatic [7:0] dec_b6_2(input [5:0] code);
        case (code)
            6'd0: dec_b6_2 = 8'h33;
            6'd1: dec_b6_2 = 8'h35;
            6'd2: dec_b6_2 = 8'h36;
            6'd3: dec_b6_2 = 8'h39;
            6'd4: dec_b6_2 = 8'h3a;
            6'd5: dec_b6_2 = 8'h3c;
            6'd6: dec_b6_2 = 8'h53;
            6'd7: dec_b6_2 = 8'h55;
            6'd8: dec_b6_2 = 8'h56;
            6'd9: dec_b6_2 = 8'h59;
            6'd10: dec_b6_2 = 8'h5a;
            6'd11: dec_b6_2 = 8'h5c;
            6'd12: dec_b6_2 = 8'h63;
            6'd13: dec_b6_2 = 8'h65;
            6'd14: dec_b6_2 = 8'h66;
            6'd15: dec_b6_2 = 8'h69;
            6'd16: dec_b6_2 = 8'h6a;
            6'd17: dec_b6_2 = 8'h6c;
            6'd18: dec_b6_2 = 8'h93;
            6'd19: dec_b6_2 = 8'h95;
            6'd20: dec_b6_2 = 8'h96;
            6'd21: dec_b6_2 = 8'h99;
            6'd22: dec_b6_2 = 8'h9a;
            6'd23: dec_b6_2 = 8'h9c;
            6'd24: dec_b6_2 = 8'ha3;
            6'd25: dec_b6_2 = 8'ha5;
            6'd26: dec_b6_2 = 8'ha6;
            6'd27: dec_b6_2 = 8'ha9;
            6'd28: dec_b6_2 = 8'haa;
            6'd29: dec_b6_2 = 8'hac;
            6'd30: dec_b6_2 = 8'hc3;
            6'd31: dec_b6_2 = 8'hc5;
            6'd32: dec_b6_2 = 8'hc6;
            6'd33: dec_b6_2 = 8'hc9;
            6'd34: dec_b6_2 = 8'hca;
            6'd35: dec_b6_2 = 8'hcc;
            default: dec_b6_2 = 8'h33;
        endcase
    endfunction
    // A handshake accepts at most eight weights. Decode only that bank.
    // One mask register and one 8-filter decoder serve all sixteen banks.
    always @(posedge clk) if(load && !dense && slot==0) masks<=weight;
    wire upper_bank=slot>(two_ranks ? 2 : 3);
    wire [21:0] active_b6=upper_bank ? masks[43:22] : masks[21:0];
    wire [31:0] b6_masks={dec_b6_2(active_b6[21:16]), dec_b6_3(active_b6[15:8]), dec_b6_3(active_b6[7:0])};
    wire [31:0] active_masks=r2_compact ? b6_masks : (upper_bank ? masks[63:32] : masks[31:0]);
    wire [1:0] write_rank=write_third_rank ? 2 : write_second_rank ? 1 : 0;
    // Unified H16 short_packet across ALL Stage 1-4 3:4 layers + r2_compact Base-6 6-bit pair tail!
    wire short_packet=!dense && !two_ranks && active_masks[3];
    wire r2_tail_fire=!dense && r2_compact && slot==3;
    reg [31:0] r2_carry;
    always @(posedge clk) begin
        if(load && r2_compact && slot==1) r2_carry[15:0]<=weight[63:48];
        if(load && r2_compact && slot==2) r2_carry<=weight[63:32];
    end
    wire [71:0] third_data;
    wire [79:0] r2_tail_data;
    always @(posedge clk) begin
        strip_tail<=!reset && !start && load && ((short_packet && write_second_rank) || r2_tail_fire);
        if(load && ((short_packet && write_second_rank) || r2_tail_fire)) begin
            strip_tail_rank2<=r2_tail_fire;
            strip_tail_stage1<=stage1;
            strip_tail_data<=r2_tail_fire ? r2_tail_data : {8'd0, third_data};
            strip_tail_lane<=wq[0];
            strip_tail_bank<={block_id[2:0],upper_bank};
            strip_tail_addr<=r2_tail_fire ? {use_pages && write_panel[0], wt, wq[3:1], 1'b1}
                                          : {use_pages && write_panel[0], 8'd144+{1'b0,wt,wq[3:1]}};
        end
    end
    for(genvar f=0;f<8;f++) begin: decode
        wire [3:0] mask=active_masks[4*f+:4];
        wire [7:0] payload=weight[8*f+:8];
        wire [1:0] prefix=f==0 ? {2{mask[2]}} : mask[3:2];
        reg [1:0] low_q;
        always @(posedge clk)
            if(load && (slot==1 || slot==4)) low_q<=payload[7:6];
        wire [5:0] r2_s1=weight[6*f+:6];
        wire [5:0] r2_s2={weight[4*f+:4], r2_carry[2*f+:2]};
        wire [5:0] r2_s3={weight[2*f+:2], r2_carry[4*f+:4]};
        wire [5:0] r2_s3_tail=weight[16+6*f+:6];
        wire [5:0] r2_val=(slot==1) ? r2_s1 : (slot==2) ? r2_s2 : r2_s3;
        assign strip_payload[8*f+:8]=r2_compact ? {{2{r2_val[5]}},r2_val} :
                                     short_packet ? {{2{payload[5]}},payload[5:0]} : payload;
        assign third_data[8*f+:8]={{2{prefix[1]}},prefix,payload[7:6],low_q};
        assign third_data[64+f]=mask[1:0]!=3;
        wire [1:0] missing=mask[1:0];
        wire [1:0] first=mask[0] ? 0 : mask[1] ? 1 : 2;
        wire [1:0] second=mask[3] ? 2 : mask[2] ? 1 : 0;
        wire [1:0] delta=write_second_rank ? second : first;
        assign strip_weight_tags[f]=two_ranks ? delta[0] : !dense && write_rank>=missing;
        assign strip_weight_tags[f+8]=two_ranks && delta[1];
        assign r2_tail_data[8*f+:8]={{2{r2_s3_tail[5]}},r2_s3_tail};
        assign r2_tail_data[64+f]=second[0];
        assign r2_tail_data[72+f]=second[1];
    end
    for(genvar b=0;b<16;b++) begin: filters
        wire dense_bank=stage1 ? dense_offset[2:0]==3'(b%8) : dense_offset[3:0]==4'(b);
        wire sparse_bank=block_id[2:0]==(stage1 ? 3'((b/2)%4) : 3'(b/2)) &&
                         upper_bank==(b%2==1) && slot!=0;
        assign strip_weight_wr_valid[b]=load && (dense ? dense_bank : sparse_bank);
        openeye_stage2_strip_lanes lanes(.clk,.two_ranks,.padded_rank,.read_valid,
            .far_record(strip_weight_record[2304+8*b+:8]),
            .odd_far_record(strip_weight_record[2432+8*b+:8]),
            .odd_record(strip_weight_record[1152+72*b+:72]),.odd_operands(operands[1280+80*b+:80]),
            .record(strip_weight_record[72*b+:72]),.operands(operands[80*b+:80]));
    end
    // The last weight read of a panel has reached the BRAM output at
    // this point. Its page is free for the group after the next one.
    wire last_panel_read=issue && last_tile_issue && pixel==last_output_tile;
    always @(posedge clk) begin
        if(reset || start) begin
            write_panel<=0;
            all_loaded<=0;
            page_full<=0;
        end else if(use_pages) begin
            if(end_panel_load) begin
                page_full[write_panel[0]]<=1;
                all_loaded<=write_panel==last_panel;
                write_panel<=write_panel+1'b1;
            end
            if(last_panel_read) page_full[current_panel[0]]<=0;
        end
    end
`ifndef SYNTHESIS
    always @(posedge clk) if(!reset && use_pages) begin
        if(load && issue && (dense ?
            strip_weight_wr_address[8:5]<=8 :
            strip_weight_wr_address[8]==strip_weight_rd_address[8]))
            $fatal(1,"Conflicting panel read and write");
        if(strip_tail && (strip_weight_wr_valid[strip_tail_bank] ||
            (issue && strip_weight_rd_address==strip_tail_addr)))
            $fatal(1,"Delayed rank write conflicts with another access");
        if(issue && !page_full[current_panel[0]]) $fatal(1,"Read before panel completed");
        if(end_panel_load && last_panel_read && current_panel[0]==write_panel[0])
            $fatal(1,"Ambiguous panel retirement");
    end
`endif
    (* max_fanout = 32 *) reg [17:0] addr_q, addr1_q;
    wire [17:0] cap_unit = stage4 ? 18'd6272 : stage3 ? 18'd25088 : stage1 ? 18'd0 : 18'd100352;
    wire [17:0] cap_base = (ended_half[0] ? cap_unit : 18'd0) + (ended_half[1] ? (cap_unit << 1) : 18'd0);
    wire [17:0] cap_addr = cap_base + {6'd0, ended_pixel};
    wire [17:0] emit_step = stage1 ? (emit_index[0] ? 18'd3134 : 18'd2) :
                            (stage4 ? 18'd49 : stage3 ? 18'd196 : 18'd784);
    assign mac_control={capture,product_valid,operand_valid};
    assign ready=sink_ready;
    assign sink_valid=emitting;
    assign sink_partials=mac_selected;
    assign error=1'b0;
    assign sink_second=!saved_single;
    assign sink_acc=|group_id; assign sink_addr0=addr_q; assign sink_addr1=addr1_q;
    always @(posedge clk) begin
        if(reset || start) begin
            state<=reset ? IDLE : LOAD;dense<=dense_stream;group_id<=0;wt<=0;wq<=0;
            block_id<=0;slot<=0;dense_offset<=0;drain<=0;emitting<=0;emit_index<=0;
            read_valid<=0;pending_products<=0;product_valid<=0;
            addr_q<=18'd0;addr1_q<=18'd1;
        end else begin
            read_valid<=issue;
            pending_products<={pending_products[0],read_valid};
            product_valid<=pending_products[1];
            if(issue) begin
                read_rank <= rank_id;
                if(last_tile_issue) begin drain<=1;ended_pixel<=pixel;ended_half<=half_filters;ended_single<=right_single;end
            end
            if(emitting && ready) begin
                emit_index<=emit_index+1'b1;
                addr_q<=addr_q+emit_step;
                addr1_q<=addr1_q+emit_step;
                if(emit_done) emitting<=0;
            end
            if(capture) begin
                drain<=0;emitting<=1;emit_index<=0;
                saved_pixel<=ended_pixel;saved_half<=ended_half;saved_single<=ended_single;
                addr_q<=cap_addr;addr1_q<=cap_addr+18'd1;
            end
            if(load) begin
                if(dense) dense_offset<=end_quartet ? 0 : dense_offset+1'b1;
                else begin
                    slot<=last_slot ? 0 : !two_ranks && slot==2 && masks[3] ? 3'd4 : slot+1'b1;
                    if(last_slot) block_id<=last_block ? 0 : block_id+1'b1;
                end
                if(end_quartet) begin
                    wq<=wq+1'b1;
                    if(wq==15) begin
                        wt<=wt==8 ? 0 : wt+1'b1;
                        if(wt==8) state<=RUN;
                    end
                end
            end
            if(emit_done && saved_pixel==last_output_tile && (stage4 ? &saved_half : !stage3 || saved_half[0])) state<=END_GROUP;
            if(state==END_GROUP) begin
                if(group_id==last_group) begin
                    if(reader_done) state<=FINISHED;
                end else begin
                    group_id<=group_id+1'b1;
                    state<=use_pages ? RUN : LOAD;
                end
            end
        end
    end
endmodule
