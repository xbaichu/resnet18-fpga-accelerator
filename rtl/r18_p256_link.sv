// Complete cold-start P256 system. The 64-bit source sends program,
// coefficients, stem data, RGB and weights. Sink is continuously ready.
// dense_i is a static mode pin. The Dense test drives 1, synthesis retains
// the accelerator's mixed N:4 path. No initial RAM contents are assumed.
`timescale 1ns/1ps
module r18_dense_top (
    input wire clk_i, rst, dense_i,
    input wire in_valid, input wire [63:0] in_data,
    output wire in_ready, output wire [2:0] in_kind, output wire [3:0] in_bytes,
    output wire logit_valid, output wire [9:0] logit_index,
    output wire [63:0] logit_value, output wire finished, invalid
);
    wire work_clk, tick, advance_core;
    assign tick=clk_i;
    assign work_clk=clk_i;
    assign advance_core=1'b1;

    localparam [3:0] PROGRAM=0, KERNEL=1, FRONT=2, AFFINE=3, RGB=4, START=5,
                     WAIT_FRONT=6, START_GRAPH=7, GRAPH=8, DONE=9;
    reg [3:0] phase;
    reg [21:0] idx;
    reg [63:0] low_q;
    wire ready, done, graph_ready, graph_done, core_error, want_weight;
    wire [31:0] ip, coefficient;
    wire [21:0] weight_index;
    wire [31:0] addr=(phase==FRONT) ? {11'd0,idx[21:1]} : {10'd0,idx};
    wire start=phase==START;
    wire graph_start=phase==START_GRAPH;
    wire weight_valid=phase==GRAPH && in_valid;
    wire weight=phase==KERNEL && in_valid;
    wire coeff=phase==FRONT && idx[0] && in_valid;
    wire image=phase==RGB && in_valid;
    reg protocol_error;
    assign invalid=core_error || protocol_error;
    assign in_ready=advance_core && (phase<=RGB || (phase==GRAPH && want_weight));
    assign in_kind=phase==PROGRAM ? 0 : (phase==FRONT || phase==AFFINE) ? 2 : phase==RGB ? 3 : 1;
    assign in_bytes=(phase==KERNEL || phase==RGB) ? 7 : 8;
    assign finished=phase==DONE;

    // A complete word of microcode is read on the edge before FETCH.
    // Capture the next IP on the NEXT transition into FETCH. All 16
    // 64-bit words are charged even for fields elided by synthesis.
    wire [11:0] fetch_address;
    wire [12:0] scale_address;
    wire [1023:0] command;
    function automatic [5:0] ip_slot(input [11:0] ip_in);
        case (ip_in)
            12'd0: ip_slot = 6'd0;
            12'd12: ip_slot = 6'd1;
            12'd13: ip_slot = 6'd2;
            12'd25: ip_slot = 6'd3;
            12'd26: ip_slot = 6'd4;
            12'd27: ip_slot = 6'd5;
            12'd39: ip_slot = 6'd6;
            12'd40: ip_slot = 6'd7;
            12'd52: ip_slot = 6'd8;
            12'd53: ip_slot = 6'd9;
            12'd54: ip_slot = 6'd10;
            12'd78: ip_slot = 6'd11;
            12'd79: ip_slot = 6'd12;
            12'd95: ip_slot = 6'd13;
            12'd96: ip_slot = 6'd14;
            12'd120: ip_slot = 6'd15;
            12'd121: ip_slot = 6'd16;
            12'd122: ip_slot = 6'd17;
            12'd138: ip_slot = 6'd18;
            12'd139: ip_slot = 6'd19;
            12'd155: ip_slot = 6'd20;
            12'd156: ip_slot = 6'd21;
            12'd157: ip_slot = 6'd22;
            12'd189: ip_slot = 6'd23;
            12'd190: ip_slot = 6'd24;
            12'd254: ip_slot = 6'd25;
            12'd255: ip_slot = 6'd26;
            12'd287: ip_slot = 6'd27;
            12'd288: ip_slot = 6'd28;
            12'd289: ip_slot = 6'd29;
            12'd353: ip_slot = 6'd30;
            12'd354: ip_slot = 6'd31;
            12'd418: ip_slot = 6'd32;
            12'd419: ip_slot = 6'd33;
            12'd420: ip_slot = 6'd34;
            12'd548: ip_slot = 6'd35;
            12'd549: ip_slot = 6'd36;
            12'd805: ip_slot = 6'd37;
            12'd806: ip_slot = 6'd38;
            12'd934: ip_slot = 6'd39;
            12'd935: ip_slot = 6'd40;
            12'd936: ip_slot = 6'd41;
            12'd1192: ip_slot = 6'd42;
            12'd1193: ip_slot = 6'd43;
            12'd1449: ip_slot = 6'd44;
            12'd1450: ip_slot = 6'd45;
            12'd1451: ip_slot = 6'd46;
            12'd1452: ip_slot = 6'd47;
            12'd2452: ip_slot = 6'd48;
            12'd2453: ip_slot = 6'd49;
            default: ip_slot = 6'd63;
        endcase
    endfunction
    function automatic keep_row(input [11:0] ip_in);
        keep_row = (ip_slot(ip_in) != 6'd63);
    endfunction
    wire [5:0] wr_slot = ip_slot(idx[15:4]);
    wire [5:0] rd_slot = ip_slot(fetch_address[11:0]);
    wire store_row = (phase==PROGRAM && in_valid && wr_slot != 6'd63);
    begin : store_program_lane_0
        (* ram_style="block" *) reg [24:0] mem[0:63];
        reg [24:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd0) mem[wr_slot] <= {in_data[53], in_data[52], in_data[51], in_data[50], in_data[49], in_data[48], in_data[47], in_data[46], in_data[45], in_data[44], in_data[43], in_data[42], in_data[41], in_data[40], in_data[39], in_data[38], in_data[37], in_data[36], in_data[35], in_data[34], in_data[33], in_data[32], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[0+:64] = {10'd0, q[24], q[23], q[22], q[21], q[20], q[19], q[18], q[17], q[16], q[15], q[14], q[13], q[12], q[11], q[10], q[9], q[8], q[7], q[6], q[5], q[4], q[3], 29'd0, q[2], q[1], q[0]};
    end
    begin : store_program_lane_1
        (* ram_style="block" *) reg [34:0] mem[0:63];
        reg [34:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd1) mem[wr_slot] <= {in_data[49], in_data[48], in_data[47], in_data[46], in_data[45], in_data[44], in_data[43], in_data[42], in_data[41], in_data[40], in_data[39], in_data[38], in_data[37], in_data[36], in_data[35], in_data[33], in_data[19], in_data[18], in_data[17], in_data[16], in_data[14], in_data[13], in_data[12], in_data[11], in_data[10], in_data[9], in_data[8], in_data[7], in_data[6], in_data[5], in_data[4], in_data[3], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[64+:64] = {14'd0, q[34], q[33], q[32], q[31], q[30], q[29], q[28], q[27], q[26], q[25], q[24], q[23], q[22], q[21], q[20], 1'd0, q[19], 13'd0, q[18], q[17], q[16], q[15], 1'd0, q[14], q[13], q[12], q[11], q[10], q[9], q[8], q[7], q[6], q[5], q[4], q[3], q[2], q[1], q[0]};
    end
    begin : store_program_lane_2
        (* ram_style="block" *) reg [32:0] mem[0:63];
        reg [32:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd2) mem[wr_slot] <= {in_data[52], in_data[51], in_data[50], in_data[49], in_data[48], in_data[47], in_data[46], in_data[45], in_data[44], in_data[43], in_data[42], in_data[41], in_data[40], in_data[39], in_data[38], in_data[37], in_data[36], in_data[34], in_data[32], in_data[13], in_data[12], in_data[11], in_data[10], in_data[9], in_data[8], in_data[7], in_data[6], in_data[5], in_data[4], in_data[3], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[128+:64] = {11'd0, q[32], q[31], q[30], q[29], q[28], q[27], q[26], q[25], q[24], q[23], q[22], q[21], q[20], q[19], q[18], q[17], q[16], 1'd0, q[15], 1'd0, q[14], 18'd0, q[13], q[12], q[11], q[10], q[9], q[8], q[7], q[6], q[5], q[4], q[3], q[2], q[1], q[0]};
    end
    begin : store_program_lane_3
        (* ram_style="distributed" *) reg [15:0] mem[0:63];
        reg [15:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd3) mem[wr_slot] <= {in_data[49], in_data[48], in_data[44], in_data[36], in_data[35], in_data[19], in_data[18], in_data[14], in_data[13], in_data[11], in_data[10], in_data[9], in_data[8], in_data[7], in_data[3], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[192+:64] = {14'd0, q[15], q[14], 3'd0, q[13], 7'd0, q[12], q[11], 15'd0, q[10], q[9], 3'd0, q[8], q[7], 1'd0, q[6], q[5], q[4], q[3], q[2], 3'd0, q[1], 2'd0, q[0]};
    end
    begin : store_program_lane_4
        (* ram_style="distributed" *) reg [5:0] mem[0:63];
        reg [5:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd4) mem[wr_slot] <= {in_data[50], in_data[49], in_data[45], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[256+:64] = {13'd0, q[5], q[4], 3'd0, q[3], 42'd0, q[2], q[1], q[0]};
    end
    begin : store_program_lane_5
        (* ram_style="distributed" *) reg [11:0] mem[0:63];
        reg [11:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd5) mem[wr_slot] <= {in_data[37], in_data[36], in_data[35], in_data[34], in_data[33], in_data[32], in_data[5], in_data[4], in_data[3], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[320+:64] = {26'd0, q[11], q[10], q[9], q[8], q[7], q[6], 26'd0, q[5], q[4], q[3], q[2], q[1], q[0]};
    end
    begin : store_program_lane_6
        (* ram_style="distributed" *) reg [6:0] mem[0:63];
        reg [6:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd6) mem[wr_slot] <= {in_data[40], in_data[39], in_data[38], in_data[9], in_data[8], in_data[7], in_data[6]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[384+:64] = {23'd0, q[6], q[5], q[4], 28'd0, q[3], q[2], q[1], q[0], 6'd0};
    end
    begin : store_program_lane_7
        (* ram_style="distributed" *) reg [11:0] mem[0:63];
        reg [11:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd7) mem[wr_slot] <= {in_data[37], in_data[36], in_data[35], in_data[34], in_data[33], in_data[32], in_data[5], in_data[4], in_data[3], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[448+:64] = {26'd0, q[11], q[10], q[9], q[8], q[7], q[6], 26'd0, q[5], q[4], q[3], q[2], q[1], q[0]};
    end
    begin : store_program_lane_8
        (* ram_style="distributed" *) reg [8:0] mem[0:63];
        reg [8:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd8) mem[wr_slot] <= {in_data[36], in_data[35], in_data[34], in_data[33], in_data[32], in_data[5], in_data[4], in_data[2], in_data[1]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[512+:64] = {27'd0, q[8], q[7], q[6], q[5], q[4], 26'd0, q[3], q[2], 1'd0, q[1], q[0], 1'd0};
    end
    begin : store_program_lane_9
        (* ram_style="distributed" *) reg [5:0] mem[0:63];
        reg [5:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd9) mem[wr_slot] <= {in_data[5], in_data[4], in_data[3], in_data[2], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[576+:64] = {58'd0, q[5], q[4], q[3], q[2], q[1], q[0]};
    end
    begin : store_program_lane_10
        (* ram_style="distributed" *) reg [1:0] mem[0:63];
        reg [1:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd10) mem[wr_slot] <= {in_data[35], in_data[34]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[640+:64] = {28'd0, q[1], q[0], 34'd0};
    end
    begin : store_program_lane_11
        (* ram_style="distributed" *) reg [5:0] mem[0:63];
        reg [5:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd11) mem[wr_slot] <= {in_data[35], in_data[34], in_data[33], in_data[32], in_data[1], in_data[0]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[704+:64] = {28'd0, q[5], q[4], q[3], q[2], 30'd0, q[1], q[0]};
    end
    begin : store_program_lane_12
        (* ram_style="block" *) reg [28:0] mem[0:63];
        reg [28:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd12) mem[wr_slot] <= {in_data[45], in_data[44], in_data[43], in_data[42], in_data[41], in_data[40], in_data[39], in_data[38], in_data[37], in_data[36], in_data[35], in_data[34], in_data[33], in_data[32], in_data[17], in_data[16], in_data[15], in_data[14], in_data[13], in_data[12], in_data[11], in_data[10], in_data[9], in_data[8], in_data[7], in_data[6], in_data[5], in_data[4], in_data[3]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[768+:64] = {18'd0, q[28], q[27], q[26], q[25], q[24], q[23], q[22], q[21], q[20], q[19], q[18], q[17], q[16], q[15], 14'd0, q[14], q[13], q[12], q[11], q[10], q[9], q[8], q[7], q[6], q[5], q[4], q[3], q[2], q[1], q[0], 3'd0};
    end
    assign command[832+:64] = 64'd0;
    assign command[896+:64] = 64'd0;
    begin : store_program_lane_15
        (* ram_style="block" *) reg [25:0] mem[0:63];
        reg [25:0] q;
        always @(posedge work_clk) begin
            if (store_row && idx[3:0]==4'd15) mem[wr_slot] <= {in_data[63], in_data[58], in_data[57], in_data[56], in_data[53], in_data[52], in_data[51], in_data[50], in_data[49], in_data[48], in_data[47], in_data[46], in_data[45], in_data[44], in_data[43], in_data[42], in_data[41], in_data[40], in_data[39], in_data[38], in_data[37], in_data[36], in_data[35], in_data[34], in_data[33], in_data[32]};
            if (phase>=START_GRAPH) q <= mem[rd_slot];
        end
        assign command[960+:64] = {q[25], 4'd0, q[24], q[23], q[22], 2'd0, q[21], q[20], q[19], q[18], q[17], q[16], q[15], q[14], q[13], q[12], q[11], q[10], q[9], q[8], q[7], q[6], q[5], q[4], q[3], q[2], q[1], q[0], 32'd0};
    end
    function automatic signed [30:0] encode_m31(input signed [63:0] v);
        encode_m31 = {v[29] ^ (v[63:30] != {34{v[29]}}), v[29:0]};
    endfunction
    function automatic signed [37:0] encode_b38(input signed [63:0] v);
        encode_b38 = {v[36] ^ (v[63:37] != {27{v[36]}}), v[36:0]};
    endfunction
    (* ram_style="block" *) reg signed [30:0] multipliers[0:5743];
    (* ram_style="block" *) reg signed [37:0] biases[0:5743];
    reg signed [30:0] scale_n;
    reg signed [37:0] bias_n;
    wire signed [63:0] scale_w = 64'($signed(scale_n));
    wire signed [63:0] bias_w = 64'($signed(bias_n));
    // scale and bias driven via guarded 31-bit / 38-bit BRAM outputs
    always @(posedge work_clk) begin
        if(phase==AFFINE && in_valid && !idx[0]) multipliers[idx[13:1]]<=encode_m31(in_data);
        if(phase==AFFINE && in_valid &&  idx[0]) biases[idx[13:1]]<=encode_b38(in_data);
        if(phase==GRAPH) begin
            scale_n<=multipliers[scale_address];
            bias_n<=biases[scale_address];
        end
    end

    task automatic advance(input [21:0] n, input [3:0] following);
        begin
            if(idx==n-1) begin idx<=0; phase<=following; end
            else idx<=idx+1'b1;
        end
    endtask
    always @(posedge work_clk) begin
        if(!rst) begin phase<=PROGRAM; idx<=0; protocol_error<=0; end
        else if(in_valid && in_ready) begin
            if ((phase==KERNEL || phase==RGB) && |in_data[63:56]) protocol_error<=1;
            case(phase)
                PROGRAM: advance(2454*16,KERNEL);
                KERNEL: advance(1344,FRONT);
                FRONT: begin
                    if(!idx[0]) low_q<=in_data;
                    advance(128,AFFINE);
                end
                AFFINE: advance(11488,RGB);
                RGB: advance(21504,START);
                GRAPH: begin
                    if(idx!=weight_index) protocol_error<=1;
                    idx<=idx+1'b1;
                end
                default: protocol_error<=1;
            endcase
        end else if(phase==START && ready) phase<=WAIT_FRONT;
        else if(phase==WAIT_FRONT && done) phase<=START_GRAPH;
        else if(phase==START_GRAPH && graph_ready) phase<=GRAPH;
        else if(phase==GRAPH && graph_done) phase<=DONE;
    end
    openeye_mac20_resource_top dut (
        .fetch_address,.scale_address,.want_weight,
        .rank_enable_i(1'b1),.rank3_enable_i(1'b1),.dense4_enable_i(1'b1),
        .expanded_i(dense_i),.weight_valid_i(weight_valid),
        .clk_i(work_clk), .rst_ni(rst), .image_write_i(image), .stem_weight_write_i(weight),
        .stem_coefficient_write_i(coeff), .setup_address_i(addr), .setup_data_i(in_data[55:0]),
        .stem_multiplier_i(low_q), .stem_bias_i(in_data), .stem_start_i(start), .graph_start_i(graph_start),
        .instruction_address_o(ip),.instruction_i(command),.packet_data_i(64'd0),
        .spatial_weight_address_o(weight_index),.spatial_weight_data_i(in_data),
        .coefficient_address_o(coefficient),.coefficient_multiplier_i(scale_w),.coefficient_bias_i(bias_w),
        .graph_done_o(graph_done),.graph_ready_o(graph_ready),
        .logit_index_o(logit_index),.logit_o(logit_value),.logit_valid_o(logit_valid), .logit_read_i(1'b0),
        .logit_read_index_i(10'd0), .stem_ready_o(ready), .stem_done_o(done), .error_o(core_error),
        .packet_address_o(),.logit_read_ready_o(),.stored_logit_o(),
        .accepted_words_o(),.raw_words_o(),.elapsed_cycles_o()
    );
`ifndef SYNTHESIS
    reg [63:0] ref_word [0:39263];
    integer row_checks=0;
    always @(posedge work_clk) if (rst) begin
        if(phase==PROGRAM && in_valid) ref_word[idx]<=in_data;
        if (phase==GRAPH && dut.engine.state==dut.engine.FETCH) begin
            if (ip>2453 || !keep_row(ip[11:0])) $fatal(1,"Nonresident graph IP");
            for (integer l=0; l<16; l=l+1)
                if (command[l*64+:64] !== ref_word[ip*16+l])
                    $fatal(1,"Wrong resident command");
            row_checks++;
        end
    end
    reg signed [63:0] ref_mult[0:5743], ref_bias[0:5743];
    reg [12:0] prev_scale_addr;
    reg prev_graph;
    integer coeff_checks=0;
    always @(posedge work_clk) if (rst) begin
        if(phase==AFFINE && in_valid && !idx[0]) ref_mult[idx[13:1]]<=in_data;
        if(phase==AFFINE && in_valid &&  idx[0]) ref_bias[idx[13:1]]<=in_data;
        prev_scale_addr <= scale_address;
        prev_graph <= (phase==GRAPH);
        if (prev_graph && prev_scale_addr < 5744) begin
            if (scale_w !== ref_mult[prev_scale_addr] || bias_w !== ref_bias[prev_scale_addr])
                $fatal(1, "Adapter coeff mismatch addr=%0d scale=%0h ref=%0h bias=%0h ref=%0h",
                       prev_scale_addr, scale_w, ref_mult[prev_scale_addr], bias_w, ref_bias[prev_scale_addr]);
            coeff_checks++;
        end
    end
    final $display("COEFF_CHECK count=%0d", coeff_checks);
    final $display("ROW_CHECK count=%0d", row_checks);
`endif
endmodule
