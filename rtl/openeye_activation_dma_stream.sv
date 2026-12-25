// Activation SRAM -> paired-channel OpenEye raw 64-bit DMA order.
// CXY INT8 SRAM: READ_LATENCY=0 combinational, READ_LATENCY=1 registered read.
// In registered mode issue one address, then consume its data at the next edge;
// padding never issues a read. Both modes include memory wait cycles in timeline.
// Channel slices are 64, used channels 4(K3)/8(K1). Stage eight complete words,
// then send them in reverse order as OpenEye's RAM-cell shift writer requires.
// Mapping: native/halo copy and far padding, or CXY raster after predecimation.
`timescale 1ns/1ps
module openeye_activation_dma_stream #(
  parameter integer READ_LATENCY=0,
  parameter integer PIPELINED_READ=0,
  parameter integer CURSOR_ADDRESS=0,
  parameter integer NATIVE_ONLY=0,
  parameter integer BOUNDED_GEOMETRY=0
) (
  input wire clk_i,rst_ni,start_i,
  output wire command_ready_o,
  input wire [31:0] base_address_i,
  input wire [15:0] source_width_i,source_height_i,source_channels_i,
  input wire [15:0] channel_start_i,
  input wire [15:0] target_width_i,target_height_i,
  input wire [15:0] source_x_start_i,copy_width_i,copy_height_i,
  input wire raster_i,predecimate_i,
  input wire [3:0] used_channels_i,
  output wire read_enable_o,
  output wire [31:0] read_address_o,
  input wire [7:0] read_data_i,
  output wire valid_o,
  input wire ready_i,
  output wire [63:0] data_o,
  output reg done_o,invalid_o
);
  reg active,sending,final_group,read_pending;
  // 64*56*56=200704 fits18 bits. Keep address arithmetic at32 bits.
  localparam integer GEOMETRY_BITS=BOUNDED_GEOMETRY!=0 ? 6 : 16;
  localparam integer CHANNEL_BITS=BOUNDED_GEOMETRY!=0 ? 9 : 16;
  localparam integer BYTE_COUNT_BITS=BOUNDED_GEOMETRY!=0 ? 18 : 32;
  reg [31:0] base;
  reg [BYTE_COUNT_BITS-1:0] total_bytes,processed;
  reg [GEOMETRY_BITS-1:0] source_width,source_height,target_width,target_height;
  reg [CHANNEL_BITS-1:0] channel_start;
  reg [GEOMETRY_BITS-1:0] source_x_start,copy_width,copy_height;
  reg raster,predecimate;
  reg [3:0] used_channels;
  reg [GEOMETRY_BITS-1:0] x,y;
  // Legal target dimensions are <=256, so x*target_height+y fits16bits.
  reg [15:0] raster_cursor;
  reg [6:0] channel_group,channel_in_group;
  reg [5:0] fill;
  reg [2:0] send_word;
  reg [511:0] staging;
  wire [31:0] logical_width=(source_width+(predecimate?1:0))/(predecimate?2:1);
  wire [31:0] logical_height=(source_height+(predecimate?1:0))/(predecimate?2:1);
  wire [31:0] raster_pixel=CURSOR_ADDRESS!=0 ? {16'd0,raster_cursor} : x*target_height+y;
  wire [31:0] mapped_x=raster ? (raster_pixel/logical_height)*(predecimate?2:1) : source_x_start+x;
  wire [31:0] mapped_y=raster ? (raster_pixel%logical_height)*(predecimate?2:1) : y;
  wire pad=raster ? raster_pixel>=logical_width*logical_height : x>=copy_width || y>=copy_height;
  wire pipelined=PIPELINED_READ!=0 && READ_LATENCY==1;
  wire address_ready;
  wire consume=active && address_ready && !sending && (pad || READ_LATENCY==0 || read_pending);
  wire block_last=fill==63 || processed==total_bytes-1;
  // While consuming the previous response, issue the following byte on the
  // same SRAM port. Padding supplies its own zero and needs no SRAM request.
  // Do not read ahead across the reversal/send boundary of a 64-byte block.
  wire next_pixel=channel_in_group==used_channels-1;
  wire next_row=next_pixel && x==target_width-1;
  wire next_group=next_row && y==target_height-1;
  wire [15:0] next_x=next_pixel ? (next_row ? 16'd0 : x+16'd1) : x;
  wire [15:0] next_y=next_row ? (next_group ? 16'd0 : y+16'd1) : y;
  wire [6:0] next_channel=next_pixel ? 7'd0 : channel_in_group+7'd1;
  wire [6:0] next_channel_group=next_group ? channel_group+used_channels : channel_group;
  wire [15:0] next_cursor=next_pixel ?
      (next_row ? (next_group ? 16'd0 : y+16'd1) : raster_cursor+target_height) : raster_cursor;
  wire ahead=pipelined && consume;
  wire [15:0] request_x=ahead ? next_x : x,request_y=ahead ? next_y : y;
  wire [6:0] request_channel=ahead ? next_channel : channel_in_group;
  wire [6:0] request_group=ahead ? next_channel_group : channel_group;
  wire [31:0] request_pixel=CURSOR_ADDRESS!=0 ?
      {16'd0,(ahead ? next_cursor : raster_cursor)} : request_x*target_height+request_y;
  wire [31:0] request_mapped_x=raster ? (request_pixel/logical_height)*(predecimate?2:1) : source_x_start+request_x;
  wire [31:0] request_mapped_y=raster ? (request_pixel%logical_height)*(predecimate?2:1) : request_y;
  wire request_pad=raster ? request_pixel>=logical_width*logical_height : request_x>=copy_width || request_y>=copy_height;
  assign command_ready_o=!active;
  assign read_enable_o=active && address_ready && !sending &&
      (pipelined ? !request_pad && !(consume && block_last) : !pad && (READ_LATENCY==0 || !read_pending));
  wire command_accepted = start_i && command_ready_o && !((READ_LATENCY!=0 && READ_LATENCY!=1) || (PIPELINED_READ!=0 && READ_LATENCY!=1) ||
           (NATIVE_ONLY!=0 && (raster_i || predecimate_i)) ||
           (BOUNDED_GEOMETRY!=0 && (NATIVE_ONLY==0 ||
            source_width_i>56 || source_height_i>56 || source_channels_i>512 ||
            target_width_i>56 || target_height_i>56)) ||
           source_width_i==0 || source_height_i==0 || target_width_i==0 || target_height_i==0 ||
           channel_start_i+32'd64>source_channels_i || (used_channels_i!=4 && used_channels_i!=8) ||
           target_width_i>256 || target_height_i>256 ||
           (!raster_i && (source_x_start_i+32'(copy_width_i)>source_width_i || copy_height_i>source_height_i)));
  generate if (BOUNDED_GEOMETRY != 0) begin : address_cursor
    // Native CXY. The legal limits are 56 rows/columns and 512 channels.
    // Retain 32-bit byte addresses, including wraparound at 2**32.
    reg [1:0] setup;
    reg [11:0] plane_size, origin_x_offset;
    reg [20:0] first_channel_offset;
    reg [31:0] origin_address;
    reg [31:0] group_base, row_base, pixel_base, address;

    // The source dimensions and offsets are checked by the command decoder.
    // Separate the multiplications from each other and the scratch read port.
    // The encoder is already busy during these two additional setup edges.
    wire [5:0] input_height = source_height_i[5:0];
    wire [11:0] group_span = plane_size;
    wire [31:0] following_group = group_base +
        (used_channels == 8 ? {17'd0,group_span,3'b000} : {18'd0,group_span,2'b00});
    wire [31:0] following_row = row_base + 32'd1;
    wire [31:0] following_pixel = pixel_base + {26'd0,source_height};
    wire [31:0] following_channel = address + {20'd0,plane_size};
    wire [31:0] following_address =
        next_group ? following_group :
        next_row ? following_row :
        next_pixel ? following_pixel : following_channel;
    wire [31:0] initial_address = origin_address + {11'd0,first_channel_offset};

    assign address_ready = setup == 0;
    assign read_address_o = ahead ? following_address : address;
    always @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        setup <= 0;
        plane_size <= 0;
        origin_x_offset <= 0;
        first_channel_offset <= 0;
        origin_address <= 0;
        group_base <= 0;
        row_base <= 0;
        pixel_base <= 0;
        address <= 0;
      end else if (command_accepted) begin
        setup <= 2;
        plane_size <= source_width_i[5:0] * input_height;
        origin_x_offset <= source_x_start_i[5:0] * input_height;
      end else if (setup == 2) begin
        setup <= 1;
        first_channel_offset <= channel_start * plane_size;
        origin_address <= base + {20'd0,origin_x_offset};
      end else if (setup == 1) begin
        setup <= 0;
        group_base <= initial_address;
        row_base <= initial_address;
        pixel_base <= initial_address;
        address <= initial_address;
      end else if (consume) begin
        if (next_group) group_base <= following_group;
        if (next_row) row_base <= next_group ? following_group : following_row;
        if (next_pixel) pixel_base <= following_address;
        address <= following_address;
      end
    end
  end else begin : generic_address
    assign address_ready = 1'b1;
    assign read_address_o=pipelined ?
      base+(channel_start+request_group+request_channel)*source_width*source_height+request_mapped_x*source_height+request_mapped_y :
      base+(channel_start+channel_group+channel_in_group)*source_width*source_height+mapped_x*source_height+mapped_y;
  end endgenerate
  assign valid_o=active && sending;
  assign data_o=staging[send_word*64+:64];
  always @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      active<=0;sending<=0;final_group<=0;read_pending<=0;base<=0;total_bytes<=0;processed<=0;
      source_width<=1;source_height<=1;channel_start<=0;target_width<=0;target_height<=0;
      source_x_start<=0;copy_width<=0;copy_height<=0;raster<=0;predecimate<=0;used_channels<=4;
      x<=0;y<=0;raster_cursor<=0;channel_group<=0;channel_in_group<=0;fill<=0;send_word<=7;staging<=0;
      done_o<=0;invalid_o<=0;
    end else begin
      done_o<=0;
      if(start_i && command_ready_o)begin
        if(!command_accepted)invalid_o<=1;
        else begin
          active<=1;sending<=0;final_group<=0;read_pending<=0;staging<=0;fill<=0;send_word<=7;
          base<=base_address_i;total_bytes<=32'd64*target_width_i*target_height_i;processed<=0;
          source_width<=source_width_i;source_height<=source_height_i;channel_start<=channel_start_i;
          target_width<=target_width_i;target_height<=target_height_i;
          source_x_start<=source_x_start_i;copy_width<=copy_width_i;copy_height<=copy_height_i;
          raster<=NATIVE_ONLY!=0 ? 1'b0 : raster_i;predecimate<=NATIVE_ONLY!=0 ? 1'b0 : predecimate_i;used_channels<=used_channels_i;
          x<=0;y<=0;raster_cursor<=0;channel_group<=0;channel_in_group<=0;
        end
      end else if(start_i)invalid_o<=1;
      if(pipelined)read_pending<=read_enable_o;
      else if(READ_LATENCY==1 && read_enable_o)read_pending<=1;
      if(consume)begin
        if(CURSOR_ADDRESS!=0)raster_cursor<=next_cursor;
        if(!pipelined)read_pending<=0;
        staging[fill*8+:8]<=pad ? 8'd0 : read_data_i;
        processed<=processed+1;
        if(channel_in_group==used_channels-1)begin
          channel_in_group<=0;
          if(x==target_width-1)begin
            x<=0;
            if(y==target_height-1)begin y<=0;channel_group<=channel_group+used_channels;end
            else y<=y+1'b1;
          end else x<=x+1'b1;
        end else channel_in_group<=channel_in_group+1'b1;
        if(fill==63 || processed==total_bytes-1)begin
          fill<=0;sending<=1;send_word<=7;final_group<=processed==total_bytes-1;
        end else fill<=fill+1'b1;
      end
      if(valid_o && ready_i)begin
        if(send_word==0)begin
          send_word<=7;sending<=0;staging<=0;
          if(final_group)begin active<=0;done_o<=1;end
        end else send_word<=send_word-1'b1;
      end
    end
  end
endmodule
