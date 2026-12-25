// One bank of eight filters. Both parities read their own weights
// and two offset bits. All mask decoding takes place on the write side.
module openeye_stage2_strip_lanes(
    input wire clk, two_ranks, padded_rank, read_valid,
    input wire [7:0] far_record, odd_far_record,
    input wire [71:0] record, odd_record,
    output wire [79:0] operands, odd_operands
);
    for(genvar h=0;h<2;h++) begin: parity
        wire [71:0] item=h==0 ? record : odd_record;
        wire [7:0] far_bits=h==0 ? far_record : odd_far_record;
        for(genvar f=0;f<8;f++) begin: filter_lane
            wire next_channel = item[64+f];
            wire far_channel = two_ranks && far_bits[f];
            wire [9:0] payload = {item[8*f+:8],far_channel,next_channel};
            if(h==0) assign operands[10*f+:10]=payload;
            else assign odd_operands[10*f+:10]=payload;
`ifndef SYNTHESIS
            always @(posedge clk) if(read_valid && !padded_rank && next_channel && far_channel)
                $fatal(1,"Reserved selector used by a sparse rank");
`endif
        end
    end
endmodule
