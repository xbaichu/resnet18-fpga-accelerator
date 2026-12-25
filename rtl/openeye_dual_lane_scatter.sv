// Both valid lanes must select different banks. Overlap accepts a new read
// while committing the previous add only if the physical rows are distinct.
module openeye_dual_lane_scatter #(
  parameter integer VALUES = 200704,
  parameter integer PIPELINE = 0,
  parameter integer SHARED_TAIL = 0
) (
  input wire clk_i, rst_ni, valid_i, accumulate_i,
  input wire [1:0] bank_bit_i, active_i,
  input wire [17:0] address0_i, address1_i,
  input wire signed [20:0] partial0_i, partial1_i,
  input wire readback_i,
  input wire readback_pair_i,
  input wire [17:0] readback_address_i,
  input wire [17:0] readback_address1_i,
  output wire signed [23:0] readback_data_o,
  output wire signed [23:0] readback_data1_o,
  output wire [1:0] bank_bit_o,
  output wire ready_o,
  output reg error_o,
  output wire [1:0] write_o,
  output wire [17:0] write_address0_o, write_address1_o,
  output wire signed [23:0] write_data0_o, write_data1_o
);
  localparam integer BANK_WORDS = VALUES / 2;
  localparam integer BANK_ADDRESS_BITS = $clog2(BANK_WORDS);
  localparam integer MAIN_WORDS = SHARED_TAIL != 0 ? 98304 : BANK_WORDS;
  wire bank0 = address0_i[5'(bank_bit_i)];
  wire bank1 = address1_i[5'(bank_bit_i)];
  wire [1:0] tail_write;
  wire [1:0] tail_accumulate;
  wire bad_input = (active_i[0] && 32'(address0_i) >= VALUES) ||
                   (active_i[1] && 32'(address1_i) >= VALUES) ||
                   (active_i == 2'b11 && bank0 == bank1) ||
                   (accumulate_i && |tail_accumulate);
  reg pending;
  reg [1:0] active_q;
  reg [17:0] address_q [2];
  reg [BANK_ADDRESS_BITS-1:0] prev_offset_q [2];
  reg [BANK_ADDRESS_BITS-2:0] prev_packed_row_q [2];
  reg signed [20:0] partial_q [2];
  reg [1:0] bank_bit_q;
  reg readback_bank_q, readback_bank1_q, readback_same_bank_q;
  reg readback_tail_q, readback_tail1_q;
  wire [1:0] same_row;
  wire [1:0] overflow;
  wire readback_bank = readback_address_i[5'(bank_bit_q)];
  wire readback_bank1 = readback_address1_i[5'(bank_bit_q)];
  wire readback_same_bank = readback_bank == readback_bank1;
  wire readback_ok = readback_i && rst_ni && !error_o && !valid_i && !pending &&
                     32'(readback_address_i) < VALUES &&
                     (!readback_pair_i || 32'(readback_address1_i) < VALUES);

  wire accept = valid_i && ready_o;
  wire accept_ok = accept && !bad_input;
  assign ready_o = rst_ni && !error_o && (!pending ||
      (PIPELINE != 0 && accumulate_i && bank_bit_i == bank_bit_q && !(|same_row)));

  function automatic [BANK_ADDRESS_BITS-1:0] offset(input [17:0] address, input [1:0] selected_bit);
    reg [BANK_ADDRESS_BITS-1:0] lower_mask;
    begin
      lower_mask = (BANK_ADDRESS_BITS'(1) << selected_bit) - 1;
      offset = (BANK_ADDRESS_BITS'(address >> 1) & ~lower_mask) |
               (BANK_ADDRESS_BITS'(address) & lower_mask);
    end
  endfunction

  function automatic [BANK_ADDRESS_BITS-2:0] packed_row(input [BANK_ADDRESS_BITS-1:0] bank_offset);
    packed_row = bank_offset[BANK_ADDRESS_BITS-1] ? bank_offset[BANK_ADDRESS_BITS-2:0] :
                 {1'b0, bank_offset[BANK_ADDRESS_BITS-3:0]};
  endfunction

  wire [17:0] write_address [2];
  wire signed [23:0] write_data [2];
  wire signed [23:0] bank_data [2];
  wire signed [23:0] bank_data1 [2];
  wire [10:0] tail_address [2];
  wire [BANK_ADDRESS_BITS-1:0] readback_offset = offset(readback_address_i,bank_bit_q);
  wire [BANK_ADDRESS_BITS-1:0] readback_offset1 = offset(readback_address1_i,bank_bit_q);
  wire readback_tail = SHARED_TAIL != 0 && 32'(readback_offset) >= MAIN_WORDS;
  wire readback_tail1 = SHARED_TAIL != 0 && 32'(readback_offset1) >= MAIN_WORDS;
  wire signed [23:0] tail_data, tail_data1;
  for (genvar bank=0; bank<2; bank=bank+1) begin: banks
    localparam logic SELECTOR = bank != 0;
    wire use_lane0 = active_i[0] && bank0 == SELECTOR;
    wire selected = use_lane0 || (active_i[1] && bank1 == SELECTOR);
    wire [17:0] current_address = use_lane0 ? address0_i : address1_i;
    wire signed [20:0] current_partial = use_lane0 ? partial0_i : partial1_i;
    wire [BANK_ADDRESS_BITS-1:0] current_offset = offset(current_address,bank_bit_i);
    wire [BANK_ADDRESS_BITS-1:0] write_offset = pending ? prev_offset_q[bank] : current_offset;
    assign same_row[bank] = pending && active_q[bank] && selected &&
        packed_row(current_offset) == prev_packed_row_q[bank];
    wire readback_primary = readback_ok && !readback_tail && readback_bank == SELECTOR;
    wire readback_other = readback_ok && readback_pair_i && !readback_tail1 &&
                          !readback_same_bank && readback_bank1 == SELECTOR;
    wire readback_selected = readback_primary || readback_other;
    wire readback_port_b = readback_ok && readback_pair_i && !readback_tail1 &&
                           readback_same_bank && readback_bank1 == SELECTOR;
    wire [BANK_ADDRESS_BITS-1:0] readback_a_off = readback_primary ? readback_offset : readback_offset1;
    wire signed [24:0] total = $signed({bank_data[bank][23],bank_data[bank]}) +
                              $signed({{4{partial_q[bank][20]}},partial_q[bank]});
    assign overflow[bank] = pending && active_q[bank] && total[24] != total[23];
    assign write_o[bank] = !error_o && (pending
        ? active_q[bank] && !(|overflow)
        : accept_ok && selected && !accumulate_i);
    assign write_address[bank] = pending ? address_q[bank] : current_address;
    assign write_data[bank] = pending ? total[23:0] : {{3{current_partial[20]}},current_partial};
    assign tail_accumulate[bank] = SHARED_TAIL != 0 && selected && 32'(current_offset) >= MAIN_WORDS;
    assign tail_write[bank] = SHARED_TAIL != 0 && write_o[bank] && 32'(write_offset) >= MAIN_WORDS;
    assign tail_address[bank] = write_offset[10:0];
    openeye_packed_accumulator_uram #(.WORDS(MAIN_WORDS)) memory_bank (
      .clk_i(clk_i), .read_i(readback_selected || (accept_ok && selected && accumulate_i)),
      .read2_i(readback_port_b),
      .write_i(write_o[bank] && !tail_write[bank]),
      .read_address_i(readback_selected ? readback_a_off : current_offset),
      .read2_address_i(readback_offset1),
      .write_address_i(write_offset),
      .data_i(write_data[bank]), .data_o(bank_data[bank]), .data1_o(bank_data1[bank])
    );
    always @(posedge clk_i) if (accept_ok && accumulate_i) begin
      address_q[bank] <= current_address;
      prev_offset_q[bank] <= current_offset;
      prev_packed_row_q[bank] <= packed_row(current_offset);
      partial_q[bank] <= current_partial;
      active_q[bank] <= selected;
    end
  end
  if (SHARED_TAIL != 0) begin: shared_tail
    initial if (VALUES != 200704) $fatal(1, "Shared tail requires 200704 logical values");
    openeye_dual_scatter_tail memory_tail (
      .clk_i(clk_i), .read_i(readback_ok && readback_tail),
      .read_pair_i(readback_ok && readback_pair_i && readback_tail1),
      .read_address_i({readback_bank, readback_offset[10:0]}),
      .read_address1_i({readback_bank1, readback_offset1[10:0]}),
      .write_i(tail_write), .write_address0_i(tail_address[0]), .write_address1_i(tail_address[1]),
      .write_data0_i(write_data[0]), .write_data1_i(write_data[1]),
      .data_o(tail_data), .data1_o(tail_data1)
    );
  end else begin: no_tail
    assign tail_data = 0;
    assign tail_data1 = 0;
  end

  assign write_address0_o = write_address[0];
  assign write_address1_o = write_address[1];
  assign write_data0_o = write_data[0];
  assign write_data1_o = write_data[1];
  assign bank_bit_o = bank_bit_q;
  assign readback_data_o = readback_tail_q ? tail_data : bank_data[readback_bank_q];
  assign readback_data1_o = readback_tail1_q ? tail_data1 :
                            (readback_same_bank_q ? bank_data1[readback_bank_q] : bank_data[readback_bank1_q]);
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pending <= 0;
      error_o <= 0;
      bank_bit_q <= 0;
      readback_bank_q <= 0;
      readback_bank1_q <= 0;
      readback_same_bank_q <= 0;
      readback_tail_q <= 0;
      readback_tail1_q <= 0;
    end else begin
      pending <= accept_ok && accumulate_i && active_i != 0;
      if (accept_ok) bank_bit_q <= bank_bit_i;
      if (readback_ok) begin
        readback_bank_q <= readback_bank;
        readback_bank1_q <= readback_bank1;
        readback_same_bank_q <= readback_same_bank;
        readback_tail_q <= readback_tail;
        readback_tail1_q <= readback_tail1;
      end
      if ((accept && bad_input) || (|overflow) || (readback_i && !readback_ok))
        error_o <= 1;
    end
  end
endmodule

// Only the first channel group reaches this storage. The two writes address
// disjoint halves. During subsequent scan, the read uses port A exclusively.
module openeye_dual_scatter_tail (
  input wire clk_i, read_i, read_pair_i,
  input wire [11:0] read_address_i, read_address1_i,
  input wire [1:0] write_i,
  input wire [10:0] write_address0_i, write_address1_i,
  input wire [23:0] write_data0_i, write_data1_i,
  output reg [23:0] data_o, data1_o
);
  (* ram_style = "ultra" *) reg [23:0] memory [0:4095];
  wire [11:0] port_a = read_i ? read_address_i : {1'b0, write_address0_i};
  wire [11:0] port_b = write_i[1] ? {1'b1, write_address1_i} : read_address1_i;
  wire write_a = write_i[0] && !read_i;
  always @(posedge clk_i)
    if (read_i || write_a) begin
      if (write_a) memory[port_a] <= write_data0_i;
      if (!write_a) data_o <= memory[port_a];
    end

  // Port B: write during accumulate, OR lane-1 readback during scan (mutually exclusive).
  always @(posedge clk_i)
    if (write_i[1] || read_pair_i) begin
      if (write_i[1]) memory[port_b] <= write_data1_i;
      if (!write_i[1]) data1_o <= memory[port_b];
    end
endmodule
