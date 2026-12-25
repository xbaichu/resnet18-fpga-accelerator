// Split read/write addresses for the compact graph's existing bank layout.
// Residual main/shortcut reads share an offset but select different byte lanes.
module openeye_postops_dual_address_scratch #(
  parameter integer LOGIT_BITS = 53
) (
  input wire clk_i, rst_ni,
  input wire read_i, write_i, read_skip_i, read_adjacent_i,
  input wire read_pair_i, write_pair_i,
  input wire [7:0] data1_i,
  output wire [7:0] data1_o,
  input wire [31:0] adjacent_address_i,
  output wire [7:0] adjacent_data_o,
  input wire read_logit_i, write_logit_i,
  input wire [31:0] read_address_i, write_address_i, skip_address_i,
  input wire [63:0] data_i,
  output wire [63:0] data_o, skip_data_o,
  output reg error_o
);
  localparam integer WORDS = 200704, MAIN_WORDS = 184320;
  localparam integer MAIN1 = 2*WORDS, MAIN2 = 3*WORDS, SKIP = 4*WORDS;

  function automatic [31:0] offset(input [31:0] address);
    if (address >= SKIP) offset = address-SKIP;
    else if (address >= MAIN2) offset = address-MAIN2;
    else if (address >= MAIN1) offset = address-MAIN1;
    else offset = address;
  endfunction

  function automatic bank_b(input [31:0] address);
    bank_b = address >= MAIN1 && address < SKIP;
  endfunction

  function automatic fits(input [31:0] address, input [31:0] off, input logit);
    if (logit) fits = address >= MAIN2 && address < SKIP && off < 1000;
    else fits = address < WORDS || bank_b(address) || (address >= SKIP && off < 100352);
  endfunction

  // All five region boundaries (MAIN_WORDS=0x2D000, WORDS=0x31000, MAIN1=0x62000,
  // MAIN2=0x93000, SKIP=0xC4000) are exact multiples of 4096 (12'h000), so URAM
  // bank/tail/page decode reduces to 8-bit arithmetic on addr[19:12] (zero 32-bit CARRY8s).
  function automatic [5:0] page_off(input [7:0] p);
    if (p >= 8'd196) page_off = 6'(p - 8'd196);
    else if (p >= 8'd147) page_off = 6'(p - 8'd147);
    else if (p >= 8'd98) page_off = 6'(p - 8'd98);
    else page_off = p[5:0];
  endfunction
  wire [5:0] read_page_fast = page_off(read_address_i[19:12]);
  wire [5:0] write_page_fast = page_off(write_address_i[19:12]);
  wire [5:0] adj_page_fast = page_off(adjacent_address_i[19:12]);
  wire [17:0] read_off18 = {read_page_fast, read_address_i[11:0]};
  wire [17:0] write_off18 = {write_page_fast, write_address_i[11:0]};
  wire [17:0] adj_off18 = {adj_page_fast, adjacent_address_i[11:0]};
  wire read_b_fast = (read_address_i[19:12] >= 8'd98) && (read_address_i[19:12] < 8'd196);
  wire write_b_fast = (write_address_i[19:12] >= 8'd98) && (write_address_i[19:12] < 8'd196);
  wire adj_b_fast = (adjacent_address_i[19:12] >= 8'd98) && (adjacent_address_i[19:12] < 8'd196);
  wire read_tail_fast = read_page_fast >= 6'd45;
  wire write_tail_fast = write_page_fast >= 6'd45;
  wire adj_tail_fast = adj_page_fast >= 6'd45;

  // Keep full 32-bit checking exclusively for the sticky error_o observer latch.
  wire [31:0] read_offset = offset(read_address_i);
  wire [31:0] write_offset = offset(write_address_i);
  wire [31:0] skip_offset = skip_address_i >= SKIP ? skip_address_i-SKIP : skip_address_i;
  wire read_b = bank_b(read_address_i);
  wire write_b = bank_b(write_address_i);
  wire [31:0] adjacent_offset = offset(adjacent_address_i);
  wire alias_access = read_i && write_i && read_logit_i == write_logit_i &&
      read_offset == write_offset && (read_b == write_b || (read_skip_i && !write_b));
  wire invalid = (read_i && !fits(read_address_i,read_offset,read_logit_i)) ||
      (write_i && (!fits(write_address_i,write_offset,write_logit_i) ||
        (write_logit_i ? data_i[63:LOGIT_BITS] != {(64-LOGIT_BITS){data_i[LOGIT_BITS-1]}} :
                         data_i[63:8] != {56{data_i[7]}}))) ||
      (read_skip_i && (!read_i || !read_b || read_address_i < MAIN2 || read_logit_i ||
          skip_offset != read_offset ||
          !(skip_address_i < WORDS || (skip_address_i >= SKIP && skip_offset < 100352)))) ||
      (read_adjacent_i && (!read_i || write_i || read_skip_i || read_logit_i ||
       !fits(adjacent_address_i,adjacent_offset,1'b0))) ||
      alias_access;
  wire allow = rst_ni && !error_o;
  wire primary_read = allow && read_i;
  wire primary_write = allow && write_i;

  wire adjacent_read = allow && read_adjacent_i;
  reg bank_b_q, tail_q, logit_q, skip_valid_q;
  reg adjacent_b_q, adjacent_tail_q;
  always @(posedge clk_i) if (adjacent_read) begin
    adjacent_b_q <= adj_b_fast;
    adjacent_tail_q <= adj_tail_fast;
  end
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      error_o <= 0;
      bank_b_q <= 0;
      tail_q <= 0;
      logit_q <= 0;
      skip_valid_q <= 0;
    end else begin
      if (invalid) error_o <= 1;
      if (primary_read) begin
        bank_b_q <= read_b_fast;
        tail_q <= read_tail_fast;
        logit_q <= read_logit_i;
        skip_valid_q <= read_skip_i;
      end
    end
  end

  wire [7:0] read_a, read_b_data, read_a1, read_b1, tail_a, tail_b, tail_a1, tail_b1;
  wire [7:0] adjacent_a, adjacent_b_data, adjacent_tail_data;
  assign adjacent_data_o = adjacent_tail_q ? adjacent_tail_data :
                           (adjacent_b_q ? adjacent_b_data : adjacent_a);
  wire [17:0] port_b_offset = read_adjacent_i ? adj_off18 : write_off18;
  wire [LOGIT_BITS-1:0] logit_data;
  openeye_postops_uram_bank bank_a (
    .clk_i(clk_i), .read_i(primary_read && !read_logit_i && !read_tail_fast && (!read_b_fast || read_skip_i)),
    .write_i(primary_write && !write_logit_i && !write_tail_fast && !write_b_fast),
    .write_pair_i(write_pair_i), .data1_i(data1_i),
    .read_second_i(adjacent_read && !adj_tail_fast && !adj_b_fast),
    .read_offset_i(read_off18), .port_b_offset_i(port_b_offset), .write_offset_i(write_off18),
    .data_i(data_i[7:0]), .data_o(read_a), .data1_o(read_a1), .second_data_o(adjacent_a)
  );
  openeye_postops_uram_bank bank_b_ram (
    .clk_i(clk_i), .read_i(primary_read && !read_logit_i && !read_tail_fast && read_b_fast),
    .write_i(primary_write && !write_logit_i && !write_tail_fast && write_b_fast),
    .write_pair_i(write_pair_i), .data1_i(data1_i),
    .read_second_i(adjacent_read && !adj_tail_fast && adj_b_fast),
    .read_offset_i(read_off18), .port_b_offset_i(port_b_offset), .write_offset_i(write_off18),
    .data_i(data_i[7:0]), .data_o(read_b_data), .data1_o(read_b1), .second_data_o(adjacent_b_data)
  );
  openeye_postops_uram_tail tail_ram (
    .clk_i(clk_i), .read_i(primary_read && !read_logit_i && read_tail_fast),
    .write_i(primary_write && !write_logit_i && write_tail_fast), .write_bank_b_i(write_b_fast),
    .write_pair_i(write_pair_i), .data1_i(data1_i),
    .read_second_i(adjacent_read && adj_tail_fast), .second_bank_b_i(adj_b_fast),
    .read_offset_i(read_off18[13:0]), .port_b_offset_i(port_b_offset[13:0]),
    .data_i(data_i[7:0]), .data_a_o(tail_a), .data_b_o(tail_b),
    .data_a1_o(tail_a1), .data_b1_o(tail_b1),
    .second_data_o(adjacent_tail_data)
  );
  openeye_scratch_bank #(.DATA_BITS(LOGIT_BITS), .DEPTH(1000)) logits (
    .clk_i(clk_i), .read_i(primary_read && read_logit_i), .write_i(primary_write && write_logit_i),
    .read_address_i(read_offset[9:0]), .write_address_i(write_offset[9:0]),
    .data_i(data_i[LOGIT_BITS-1:0]), .data_o(logit_data)
  );
  wire [7:0] a = tail_q ? tail_a : read_a;
  wire [7:0] b = tail_q ? tail_b : read_b_data;
  wire [7:0] selected = bank_b_q ? b : a;
  assign data_o = logit_q ? {{(64-LOGIT_BITS){logit_data[LOGIT_BITS-1]}},logit_data} :
                           {{56{selected[7]}},selected};
  assign skip_data_o = skip_valid_q ? {{56{a[7]}},a} : 64'd0;
  wire [7:0] a1 = tail_q ? tail_a1 : read_a1;
  wire [7:0] b1 = tail_q ? tail_b1 : read_b1;
  assign data1_o = bank_b_q ? b1 : a1;
endmodule

(* keep_hierarchy = "yes" *) module openeye_postops_uram_bank (
  input wire clk_i, read_i, write_i, write_pair_i, read_second_i,
  input wire [17:0] read_offset_i, port_b_offset_i, write_offset_i,
  input wire [7:0] data_i, data1_i,
  output wire [7:0] data_o, data1_o, second_data_o
);
  (* ram_style = "ultra", cascade_height = 1 *) reg [71:0] memory [0:20479];
  reg [71:0] read_row;
  reg [71:0] second_row;
  reg [3:0] read_lane, second_lane;
  // Five groups of 4096 rows. Lanes 0-7 hold complete even/odd pairs.
  // The 40 leading 4KiB pages fill them. The last 5 pages fill lane 8.
  function automatic [14:0] row18(input [17:0] off);
    row18 = off[17:12]>=6'd40 ? {off[14:12],off[11:0]} : {off[17:15],off[12:1]};
  endfunction
  function automatic [3:0] lane18(input [17:0] off);
    lane18 = off[17:12]>=6'd40 ? 4'd8 : {1'b0,off[14:13],off[0]};
  endfunction
  wire [14:0] read_index = row18(read_offset_i);
  wire [14:0] write_index = row18(port_b_offset_i);
  wire [3:0] write_lane = lane18(write_offset_i);
`ifndef SYNTHESIS
  always @(posedge clk_i) begin
    if (write_i && (write_index>=20480 || (write_pair_i && write_lane>=8)))
      $fatal(1,"Scratch write escaped row");
    if (read_i && read_index>=20480) $fatal(1,"Scratch read escaped row");
  end
`endif
  wire [8:0] write_mask = write_i ? (write_pair_i ? (9'b11 << write_lane) : (9'b1 << write_lane)) : 9'b0;
  wire swap_odd = write_pair_i && write_lane[0];
  wire [7:0] even_byte = swap_odd ? data1_i : data_i;
  wire [7:0] odd_byte = write_pair_i ? (swap_odd ? data_i : data1_i) : data_i;
  wire [71:0] data_b = {even_byte, odd_byte, even_byte, odd_byte, even_byte, odd_byte, even_byte, odd_byte, even_byte};
  always @(posedge clk_i)
    if (read_i) begin
      read_row <= memory[read_index];
      read_lane <= lane18(read_offset_i);
    end

  always @(posedge clk_i)
    if (read_second_i || write_i) begin
      for (integer lane = 0; lane < 9; lane++)
        if (write_mask[lane])
          memory[write_index][8*lane+:8] <= data_b[8*lane+:8];
      if (!(|write_mask))
        second_row <= memory[write_index];
    end
  // Delay the byte select with the synchronous second read. Keep the
  // address register outside the memory-inference process.
  always @(posedge clk_i)
    if (read_second_i && !write_i)
      second_lane <= lane18(port_b_offset_i);

  assign data_o = read_row[8*read_lane+:8];
  assign data1_o = (read_lane < 4'd8) ? read_row[8*(read_lane + 4'd1)+:8] : 8'd0;
  assign second_data_o = second_row[8*second_lane+:8];
endmodule

(* keep_hierarchy = "yes" *) module openeye_postops_uram_tail (
  input wire clk_i, read_i, write_i, write_bank_b_i, write_pair_i, read_second_i, second_bank_b_i,
  input wire [13:0] read_offset_i, port_b_offset_i,
  input wire [7:0] data_i, data1_i,
  output wire [7:0] data_a_o, data_b_o, data_a1_o, data_b1_o, second_data_o
);
  (* ram_style = "ultra" *) reg [63:0] memory [0:4095];
  reg [63:0] read_row, second_row;
  reg [1:0] read_lane;
  reg [2:0] second_lane;
  wire [2:0] write_lane = {write_bank_b_i,port_b_offset_i[1:0]};
  wire [7:0] write_mask = write_i ? (write_pair_i ? (8'b11 << write_lane) : (8'b1 << write_lane)) : 8'b0;
  wire swap_odd = write_pair_i && write_lane[0];
  wire [7:0] even_byte = swap_odd ? data1_i : data_i;
  wire [7:0] odd_byte = write_pair_i ? (swap_odd ? data_i : data1_i) : data_i;
  wire [63:0] data_b = {4{odd_byte, even_byte}};
  always @(posedge clk_i)
    if (read_i) begin
      read_row <= memory[read_offset_i[13:2]];
      read_lane <= read_offset_i[1:0];
    end

  always @(posedge clk_i)
    if (read_second_i || write_i) begin
      for (integer lane = 0; lane < 8; lane++)
        if (write_mask[lane])
          memory[port_b_offset_i[13:2]][8*lane+:8] <= data_b[8*lane+:8];
      if (!(|write_mask))
        second_row <= memory[port_b_offset_i[13:2]];
    end
  // Delay the byte select with the synchronous second read. Keep the
  // address register outside the memory-inference process.
  always @(posedge clk_i)
    if (read_second_i && !write_i)
      second_lane <= {second_bank_b_i,port_b_offset_i[1:0]};

  assign second_data_o = second_row[8*second_lane+:8];
  assign data_a_o = read_row[8*read_lane+:8];
  assign data_b_o = read_row[32+8*read_lane+:8];
  assign data_a1_o = read_row[8*(read_lane + 2'd1)+:8];
  assign data_b1_o = read_row[32+8*(read_lane + 2'd1)+:8];
endmodule
