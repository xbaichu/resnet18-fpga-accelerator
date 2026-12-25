// One 64-bit mask word describes two banks of eight filters. Each bank
// then receives one word per retained channel rank. Reuse the two physical
// channel RAMs, writing channels 0/1 together, then channels 2/3.
module openeye_p256_weight_unpack (
    input wire clk, reset, load, word_valid,
    input wire [2:0] retained,
    input wire [63:0] word_i,
    input wire [4:0] final_bank,
    input wire kernel3, compact_rank3,
    output wire last_word, output wire before_overlap,
    output wire [4:0] bank_o,
    output wire [8:0] row_o,
    output wire [1:0] write_o,
    output wire [63:0] even_o, odd_o
);
    reg [9:0] channel_row;
    reg [4:0] bank;
    reg [2:0] phase;
    reg second_bank;
    reg [63:0] masks, rank0, rank1;
    reg tail;
    reg [63:0] saved_even, saved_odd;
    reg [4:0] saved_bank;
    reg [8:0] saved_row;
    assign before_overlap = channel_row < 448; // First 224 two-channel rows.
    wire accept = load && word_valid;
    wire sparse = retained != 4;
    // In the 3:4 stage-4 stream, one header covers two banks. Each
    // independently has two or three data words, with no backtracking.
    wire [31:0] selectors = second_bank ? masks[63:32] : masks[31:0];
    wire short_bank = compact_rank3 && selectors[3];
    wire final_phase = phase == (short_bank ? 3'd2 : retained);
    wire commit_word = accept && sparse && final_phase;
    wire end_row = bank == final_bank;
    wire [9:0] final_channel = kernel3 ? 575 : 63;
    assign last_word = accept && end_row &&
        (sparse ? (final_phase && channel_row == final_channel-3) :
                   channel_row == final_channel);

    wire [255:0] decoded;
    for (genvar f=0; f<8; f=f+1) begin : filter
        wire [1:0] omitted = selectors[4*f+:2];
        // Two low-six-bit values, plus a third spread between the
        // header and two data bytes. Reconstruct signed INT8 before use.
        wire [7:0] a = rank0[8*f+:8];
        wire [7:0] b = word_i[8*f+:8];
        wire [1:0] prefix = f==0 ? {2{selectors[2]}} : selectors[4*f+2+:2];
        wire [7:0] first = short_bank ? {{2{a[5]}},a[5:0]} : a;
        wire [7:0] second = short_bank ? {{2{b[5]}},b[5:0]} : rank1[8*f+:8];
        wire [7:0] last = short_bank ? {{2{prefix[1]}},prefix,b[7:6],a[7:6]} : b;
        wire [3:0] mask = compact_rank3 ? ~(4'b0001 << omitted) : selectors[4*f+:4];
        for (genvar c=0; c<4; c=c+1) begin : channel
            localparam [3:0] LOWER = (1<<c)-1;
            wire [3:0] lower_bits = mask & LOWER;
            wire [1:0] rank = {1'b0,lower_bits[0]} + {1'b0,lower_bits[1]} + {1'b0,lower_bits[2]};
            assign decoded[c*64+f*8+:8] = !mask[c] ? 8'd0 :
                rank == 0 ? first :
                rank == 1 && retained == 3 ? second : last;
        end
    end
    assign bank_o = tail ? saved_bank : bank;
    assign row_o = tail ? saved_row : channel_row[9:1];
    assign write_o = tail || commit_word ? 2'b11 :
                     accept && !sparse ? (channel_row[0] ? 2'b10 : 2'b01) : 0;
    assign even_o = tail ? saved_even : sparse ? decoded[63:0] : word_i;
    assign odd_o = tail ? saved_odd : sparse ? decoded[127:64] : word_i;
    always @(posedge clk) begin
        tail <= commit_word;
        if (reset || !load) begin
            channel_row <= 0;
            bank <= 0;
            second_bank <= 0;
            phase <= 0;
            tail <= 0;
        end else if (accept) begin
            if (!sparse) begin
                bank <= end_row ? 0 : bank+1'b1;
                if (end_row) channel_row <= channel_row+1'b1;
            end else if (phase == 0) begin
                masks <= word_i;
                phase <= 1;
            end else if (final_phase) begin
                saved_even <= decoded[191:128];
                saved_odd <= decoded[255:192];
                saved_bank <= bank;
                saved_row <= channel_row[9:1]+1'b1;
                phase <= second_bank ? 0 : 1;
                second_bank <= !second_bank;
                bank <= end_row ? 0 : bank+1'b1;
                if (end_row) channel_row <= channel_row+4;
            end else begin
                if (phase==1) rank0 <= word_i;
                if (phase==2) rank1 <= word_i;
                phase <= phase+1'b1;
            end
        end
    end
endmodule
