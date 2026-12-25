// Generated-only replacement for the registered stem convolution module.
// K adjacent X taps per channel lane per cycle; bank image by source X mod K.
// Model bytes, FXY output order and signed INT32 arithmetic remain unchanged.
`timescale 1ns/1ps
(* keep_hierarchy = "yes" *) module openeye_stem_conv_bram #(
  parameter integer WIDTH=224,HEIGHT=224,CHANNELS=3,FILTERS=64,KERNEL=7,STRIDE=2,
  parameter integer CHANNEL_LANES=3,
  localparam integer CHANNEL_GROUPS=CHANNELS/CHANNEL_LANES,
  localparam integer OUTPUT_WIDTH=(WIDTH+STRIDE-1)/STRIDE,
  localparam integer OUTPUT_HEIGHT=(HEIGHT+STRIDE-1)/STRIDE,
  localparam integer IMAGE_PLANE=WIDTH*HEIGHT,
  localparam integer WEIGHT_PLANE=FILTERS*KERNEL*KERNEL,
  localparam integer X_GROUPS=(WIDTH+KERNEL-1)/KERNEL,
  localparam integer MACS=CHANNEL_LANES*KERNEL,
  localparam integer TREE_LEAVES=1<<$clog2(MACS)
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
  input wire clk_i,rst_ni,image_write_i,weight_write_i,
  input wire [31:0] write_address_i,
  input wire [55:0] write_data_i,
  input wire start_i,
  output wire command_ready_o,
  output wire valid_o,
  input wire ready_i,
  output wire signed [31:0] data_o, data1_o,
  output wire [31:0] filter_o,x_o,y_o,
  output reg done_o,invalid_o
);
  reg active;
  // Ascending channel, even/odd bank, row. A complete seven-tap row per beat.
  wire [1:0] image_lane = write_address_i>=14336 ? 2'd2 : write_address_i>=7168 ? 2'd1 : 2'd0;
  wire [12:0] image_in_plane=write_address_i[12:0]-(image_lane==2 ? 13'd6144 : image_lane==1 ? 13'd7168 : 13'd0);
  wire image_parity=image_in_plane>=13'd3584;
  wire [11:0] image_write_slot=image_in_plane[11:0]-(image_parity ? 12'd3584 : 12'd0);
  wire [1:0] weight_lane=write_address_i>=896 ? 2'd2 : write_address_i>=448 ? 2'd1 : 2'd0;
  wire [8:0] weight_write_slot=write_address_i[8:0]-(weight_lane==2 ? 9'd384 : weight_lane==1 ? 9'd448 : 9'd0);
`ifndef SYNTHESIS
  initial if (WIDTH!=224 || HEIGHT!=224 || CHANNELS!=3 || FILTERS!=64 ||
              KERNEL!=7 || STRIDE!=2 || CHANNEL_LANES!=3)
    $fatal(1,"Row ingress requires the fixed 224x224 stem geometry");
  always @(posedge clk_i) if (rst_ni && !active) begin
    if (image_write_i && (image_lane!=write_address_i/7168 ||
         image_write_slot!=write_address_i%3584 ||
         image_parity!==1'(write_address_i/3584)))
      $fatal(1,"Row image write address changed");
    if (weight_write_i && (weight_lane!=write_address_i/448 || weight_write_slot!=write_address_i%448))
      $fatal(1,"Row weight write address changed");
  end
`endif
  localparam integer ROTATE_WEIGHTS = 1;
  reg fetching, loading_weights, weight_pending;
  reg [3:0] weight_index, weight_response_index;
  reg [5:0] f;
  // Read paired coordinates (0,1), (2,3), ... (224,225).
  // The first pair primes the line. Four more pairs cover four
  // stride-2 outputs. The first tap batch uses only the odd vector.
  reg [7:0] cursor;
  wire [2:0] ky=cursor[2:0]-3'd2;
  wire use_tap=cursor!=0;
  wire end_line=cursor==224;
  reg row_prime;
  reg row_use;
  reg [6:0] x;
  reg signed [6:0] first_x_group;
  reg [2:0] first_bank;
  reg [167:0] filter_weights[0:13];
  reg [671:0] weight_row;
  reg row_pending, row_end;
  reg [2:0] first_bank_q;
  reg first_parity_q;
  reg row_first_valid, row_next_valid;
  reg [5:0] emit_filter;
  reg [6:0] emit_x, emit_y;
  wire row_ready;
  wire issue = active && fetching && !loading_weights && (!row_pending || row_ready);
  wire consume = valid_o && ready_i;
  wire last_filter = f == 62 && x == 111 && end_line;
  wire signed [6:0] next_x_group = first_x_group + 7'sd1;
  wire first_parity = first_x_group[0];

  wire load_weight = rst_ni && !active && weight_write_i && write_address_i<1344;
  assign shared_stem_data = write_data_i;
  assign shared_weight_read = active && loading_weights && weight_index<14;
  assign shared_weight_address = load_weight ? weight_write_slot : 9'(f)*9'd7+9'(weight_index);
  for (genvar lane=0; lane<3; lane++) begin : weight_write
    for (genvar tap=0; tap<7; tap++) begin : bytes
      assign shared_weight_write[lane*7+tap] = load_weight && weight_lane==2'(lane);
    end
  end

  wire [167:0] newest;
  reg [167:0] history[0:5];
  wire [167:0] lookahead;
  wire advance_two=1'b1;
  wire [671:0] aligned_weights;
  for (genvar lane=0; lane<12; lane++) begin : align_weights
    wire [55:0] original = weight_row[lane*56+:56];
    wire [55:0] rotate1, rotate2, rotate4;
    for (genvar bank=0; bank<7; bank++) begin : taps
      // Both rows of all four pixels use the same physical bank order. Rotate
      // one shared weight vector in the opposite direction.
      assign rotate1[bank*8+:8] = first_bank_q[0] ? original[((bank+6)%7)*8+:8] : original[bank*8+:8];
      assign rotate2[bank*8+:8] = first_bank_q[1] ? rotate1[((bank+5)%7)*8+:8] : rotate1[bank*8+:8];
      assign rotate4[bank*8+:8] = first_bank_q[2] ? rotate2[((bank+3)%7)*8+:8] : rotate2[bank*8+:8];
    end
    assign aligned_weights[lane*56+:56] = ROTATE_WEIGHTS ? rotate4 : original;
  end
  if (1) begin : align_image
    wire [7:0] input_y=cursor;
    wire y_valid=input_y<224;
    wire left_valid = y_valid && first_x_group>=0 && first_x_group<32;
    wire right_valid = y_valid && next_x_group>=0 && next_x_group<32;
    wire [11:0] left_addr = 12'(first_x_group[4:1])*12'd224 + 12'(input_y);
    wire [11:0] right_addr = 12'(next_x_group[4:1])*12'd224 + 12'(input_y);
    wire [335:0] captured = shared_image_data;
    for (genvar parity=0; parity<2; parity++) begin : ports
      wire read_first = first_parity == 1'(parity);
      wire read_enable = issue && (read_first ? left_valid : right_valid);
      wire [11:0] read_address = read_first ? left_addr : right_addr;
      if (1) begin : port_a
        wire write_enable = rst_ni && !active && image_write_i &&
                            write_address_i<21504 && image_parity==1'(parity);
        // Both ports read the same parity group. The last
        // (224,225) pair is pure padding, so neither port reads.
        assign shared_pair_image_read[parity] = read_enable && advance_two;
        assign shared_pair_image_address[parity*12+:12] = read_address + 12'd1;
        assign shared_image_read[parity] = read_enable;
        assign shared_image_address[parity*12+:12] = write_enable ? image_write_slot : read_address;
        for (genvar byte_index=0; byte_index<21; byte_index++) begin : bytes
          assign shared_image_write[parity*21+byte_index] = write_enable &&
               image_lane==2'(byte_index/7);
        end
      end
    end
    always @(posedge clk_i) if (issue) begin
      row_first_valid <= left_valid;
      row_next_valid <= right_valid;
    end

    for (genvar lane=0; lane<3; lane++) begin : rgb
      wire [55:0] horizontal, rotate1, rotate2;
      for (genvar bank=0; bank<7; bank++) begin : pixels
        wire first = 3'(bank)>=first_bank_q;
        wire parity = first ? first_parity_q : !first_parity_q;
        wire [7:0] even_data = captured[(lane*7+bank)*8+:8];
        wire [7:0] odd_data = captured[(21+lane*7+bank)*8+:8];
        wire [7:0] even_b = shared_pair_image_data[(lane*7+bank)*8+:8];
        wire [7:0] odd_b = shared_pair_image_data[(21+lane*7+bank)*8+:8];
        assign lookahead[(lane*7+bank)*8+:8] = (first ? row_first_valid : row_next_valid) ?
                                                  (parity ? odd_b : even_b) : 8'd0;
        assign horizontal[bank*8+:8] = (first ? row_first_valid : row_next_valid) ?
                                             (parity ? odd_data : even_data) : 8'd0;
        assign rotate1[bank*8+:8] = first_bank_q[0] ? horizontal[((bank+1)%7)*8+:8] : horizontal[bank*8+:8];
        assign rotate2[bank*8+:8] = first_bank_q[1] ? rotate1[((bank+2)%7)*8+:8] : rotate1[bank*8+:8];
        assign newest[(lane*7+bank)*8+:8] = ROTATE_WEIGHTS ? horizontal[bank*8+:8] :
            (first_bank_q[2] ? rotate2[((bank+4)%7)*8+:8] : rotate2[bank*8+:8]);
      end
    end
  end

  // Register pairs in order. The first pair of each line clears
  // the preceding two entries, independent of prior filter data.
  always @(posedge clk_i) if(row_pending && row_ready) begin
      history[0]<=lookahead;
      history[1]<=newest;
      for(integer h=2;h<6;h=h+1)
          history[h]<=row_prime ? 0 : history[h-2];
  end
  wire signed [22:0] pair_raw[0:1];
  wire [1:0] pair_ready, pair_valid;
  for (genvar k=0; k<2; k++) begin : simultaneous_filters
    openeye_p256_stem_double conv_four (
      .rgb_request(rgb_request[1683*k+:1683]),.rgb_response(rgb_response[1596*k+:1596]),
      .clk_i(clk_i), .rst_ni(rst_ni), .valid_i(row_pending && row_use),
      .end_i(row_end), .ready_o(pair_ready[k]),
      .samples_i({lookahead,newest,history[0],history[1],history[2],history[3],history[4],history[5]}),
      .weights_i(aligned_weights[336*k+:336]), .ready_i(ready_i), .valid_o(pair_valid[k]),
      .sum_o(pair_raw[k]));
  end
  assign row_ready = pair_ready[0];
  assign valid_o = pair_valid[0];
  assign data_o = {{9{pair_raw[0][22]}}, pair_raw[0]};
  assign data1_o = {{9{pair_raw[1][22]}}, pair_raw[1]};
`ifndef SYNTHESIS
  always @(posedge clk_i) if (rst_ni && (pair_ready[0]!==pair_ready[1] || pair_valid[0]!==pair_valid[1]))
    $fatal(1,"Parallel stem result queues out of lockstep");
`endif
  assign filter_o = {26'd0,emit_filter};
  assign x_o = {25'd0,emit_x};
  assign y_o = {25'd0,emit_y};
  assign command_ready_o = !active;
  always @(posedge clk_i) begin
    if (weight_pending) filter_weights[weight_response_index] <= shared_weight_data;
    if (issue) begin
      row_prime<=!use_tap;
      // Pairs of rows (-,0), (1,2), (3,4), (5,6).
      case (ky[2:1])
        0: weight_row<={filter_weights[7],168'd0,filter_weights[0],168'd0};
        1: weight_row<={filter_weights[9],filter_weights[8],filter_weights[2],filter_weights[1]};
        2: weight_row<={filter_weights[11],filter_weights[10],filter_weights[4],filter_weights[3]};
        3: weight_row<={filter_weights[13],filter_weights[12],filter_weights[6],filter_weights[5]};
      endcase
      row_use <= use_tap;
      first_bank_q <= first_bank;
      first_parity_q <= first_parity;
      row_end <= use_tap && ky==6;
    end
  end
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      active<=0; fetching<=0; loading_weights<=0; weight_pending<=0; row_pending<=0;
      weight_index<=0; weight_response_index<=0; f<=0; x<=0; cursor<=8'd0;
      first_x_group<=-7'sd1; first_bank<=4;
      emit_filter<=0; emit_x<=0; emit_y<=0; done_o<=0; invalid_o<=0;
    end else begin
      done_o <= 0;
      if (start_i && command_ready_o) begin
        active<=1; fetching<=1; loading_weights<=1; weight_index<=0;
        f<=0; x<=0; cursor<=8'd0; first_x_group<=-7'sd1; first_bank<=4;
        emit_filter<=0; emit_x<=0; emit_y<=0;
      end
      if ((!command_ready_o && (start_i || image_write_i || weight_write_i)) ||
          (image_write_i && write_address_i>=21504) ||
          (weight_write_i && write_address_i>=1344)) invalid_o<=1;
      weight_pending <= shared_weight_read;
      if (shared_weight_read) begin
        weight_response_index <= weight_index;
        weight_index <= weight_index + 1'b1;
      end
      if (weight_pending && weight_response_index==13) loading_weights<=0;
      if (!row_pending || row_ready) row_pending<=issue;
      if (issue) begin
        if (!end_line) cursor<=cursor+8'd2;
        else begin
          cursor<=8'd0;
          if (x<111) begin
            x<=x+1'b1;
            if (first_bank>=5) begin first_x_group<=next_x_group; first_bank<=first_bank-3'd5; end
            else first_bank<=first_bank+3'd2;
          end else if (last_filter) fetching<=0;
          else begin
            f<=f+6'd2; x<=0; first_x_group<=-7'sd1; first_bank<=4;
            loading_weights<=1; weight_index<=0;
          end
        end
      end
      if (consume) begin
        if (emit_y<111) emit_y<=emit_y+1'b1;
        else begin
          emit_y<=0;
          if (emit_x<111) emit_x<=emit_x+1'b1;
          else begin
            emit_x<=0;
            if (emit_filter==62) begin active<=0; done_o<=1; end
            else emit_filter<=emit_filter+6'd2;
          end
        end
      end
    end
  end
endmodule

// Two adjacent vertical taps per clock on 42 shared pairs. Four output
// pixels times 21 horizontal RGB terms. The first batch has a disabled
// even row, then two new rows on each of the next three accepted clocks.
// The graph owns every lane again after maxpool drains.
module openeye_p256_stem_double (
    input wire clk_i,rst_ni,valid_i,end_i,ready_i,
    input wire [1343:0] samples_i,
    input wire [335:0] weights_i,
    output wire [1682:0] rgb_request,
    input wire [1595:0] rgb_response,
    output wire ready_o,valid_o,
    output wire signed [22:0] sum_o
);
    reg [2:0] last;
    reg first, emitting, reduce_valid, output_valid;
    reg [1:0] index;
    reg [1595:0] saved;
    wire put=!output_valid || ready_i;
    wire advance=!reduce_valid || put;
    wire pop=emitting && advance;
    wire finish=pop && index==3;
    assign ready_o=!last[2] || !emitting || finish;
    assign rgb_request={ready_o,valid_i,first,weights_i,samples_i};
    assign valid_o=output_valid;

    always @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            first<=1;
            last<=0;
            index<=0;
            emitting<=0;
            reduce_valid<=0;
            output_valid<=0;
        end else begin
            if (put) output_valid<=reduce_valid;
            if (advance) reduce_valid<=emitting;
            if (pop) begin
                index<=index+1'b1;
                if (finish) emitting<=0;
            end
            if (ready_o) begin
                last<={last[1:0],valid_i && end_i};
                if (valid_i) first<=end_i;
                if (last[2]) begin
                    index<=0;
                    emitting<=1;
                end
            end
        end
    end
    always @(posedge clk_i) if (ready_o && last[2]) saved<=rgb_response;
    wire signed [20:0] term[0:20];
    wire [20:0] correction;
    for (genvar n=0;n<21;n++) begin: unpack
        wire [37:0] left=saved[38*n+:38];
        wire [37:0] right=saved[38*(21+n)+:38];
        wire [37:0] pair=index[1] ? right : left;
        wire [18:0] raw=index[0] ? pair[37:19] : pair[18:0];
        assign term[n]={{2{raw[18]}},raw};
        assign correction[n]=index[0] && pair[18];
    end
    // Keep the same signed correction until the last adder, including
    // when the downstream affine pipeline or output FIFO stalls.
    reg signed [20:0] partial[0:6];
    reg [1:0] borrow[0:6];
    for (genvar j=0;j<7;j++) begin: triplet
        always @(posedge clk_i) if (pop) begin
            partial[j]<=term[3*j]+term[3*j+1]+term[3*j+2];
            borrow[j]<=2'(correction[3*j])+2'(correction[3*j+1])+2'(correction[3*j+2]);
        end
    end
    reg signed [22:0] lower,upper;
    reg [4:0] credit;
    always @(posedge clk_i) if (reduce_valid && put) begin
        lower<=partial[0]+partial[1]+partial[2]+partial[3];
        upper<=partial[4]+partial[5]+partial[6];
        credit<=5'(borrow[0])+5'(borrow[1])+5'(borrow[2])+5'(borrow[3])+
                5'(borrow[4])+5'(borrow[5])+5'(borrow[6]);
    end
    assign sum_o=lower+upper+$signed({18'd0,credit});
`ifndef SYNTHESIS
    integer batch=0;
    always @(posedge clk_i) begin
        if (!rst_ni) batch<=0;
        else if (valid_i && ready_o) begin
            if (end_i!==(batch==3) || first!==(batch==0))
                $fatal(1,"RGB batch alignment changed");
            if (first && weights_i[167:0]!==0)
                $fatal(1,"Eight physical rows for seven taps must pad the first input");
            batch<=end_i ? 0 : batch+1;
        end
    end
`endif
endmodule

module openeye_p256_double_lane #(parameter integer NUMBER=0) (
    input wire clk_i, clear_i, enable_i, stem_i,
    input wire signed [7:0] x0,x1,y0,y1,w0,w1,
    input wire [1682:0] rgb_request,
    output wire [37:0] rgb_result,
    output wire signed [24:0] low_o,encoded_high_o
);
    localparam integer TAP=8*(NUMBER%21);
    localparam integer BASE=672*(NUMBER/21)+TAP;
    openeye_p256_joint_dot joint (
        .clk_i(clk_i),.clear_i(clear_i),.step_i(!stem_i || rgb_request[1682]),
        .enable_i(stem_i ? rgb_request[1681] : enable_i),.first_i(stem_i && rgb_request[1680]),
        .x0(stem_i ? rgb_request[BASE+:8] : x0),
        .x1(stem_i ? rgb_request[BASE+168+:8] : x1),
        .y0(stem_i ? rgb_request[BASE+336+:8] : y0),
        .y1(stem_i ? rgb_request[BASE+504+:8] : y1),
        .w0(stem_i ? rgb_request[1344+TAP+:8] : w0),
        .w1(stem_i ? rgb_request[1512+TAP+:8] : w1),
        .low_o(low_o),.encoded_high_o(encoded_high_o),.stem_result_o(rgb_result)
    );
endmodule
