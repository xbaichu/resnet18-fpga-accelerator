`timescale 1ns/1ps
// Passive monitor for one image. Attribute every edge in (first RGB, last logit].
module openeye_mac30_filter_parallel_ledger #(parameter WEIGHT_WORDS=1) (
    input wire clk, rst, image_write, graph_start, last_logit,
    input wire [31:0] image_address, opcode,
    input wire [4:0] graph_state,
    input wire [2:0] backend_state,
    input wire weight_available, input wire [31:0] expected_words,
    input wire [21:0] weight_address
);
    integer image_edges=0, stem_edges=0, controller_edges=0, weight_edges=0, compute_edges=0;
    integer affine_edges=0, residual_edges=0, gap_edges=0, logit_edges=0;
    integer weight_stall_edges=0;
    bit started=0, graph=0, finished=0;
    time start_time;
    always @(posedge clk) if(rst && !finished) begin
        if(image_write && image_address==0) begin
            if(started) $fatal(1,"Duplicate image start");
            started=1;
            start_time=$time;
        end else if(started) begin
            if(image_write) image_edges++;
            else if(!graph) stem_edges++;
            else if(graph_state==4 && backend_state==1) begin
                if(weight_address!=weight_edges) $fatal(1,"Skipped or repeated weight address");
                if(weight_available) weight_edges++;
                else weight_stall_edges++;
            end else if(graph_state==4) compute_edges++;
            else if(graph_state==0 || graph_state==1 || graph_state==19) controller_edges++;
            else case(opcode)
                2: affine_edges++;
                3: residual_edges++;
                4: gap_edges++;
                5: logit_edges++;
                default: $fatal(1,"Unclassified measured edge");
            endcase
            if(graph_start) graph=1;
            if(last_logit) begin
                if(weight_edges!=expected_words || image_edges!=21503 ||
                   ($time-start_time)/10 != image_edges+stem_edges+controller_edges+weight_edges+
                   weight_stall_edges+compute_edges+affine_edges+residual_edges+gap_edges+logit_edges)
                    $fatal(1,"Incomplete weight, image or cycle coverage");
                $display("EXCLUSIVE_EDGES image=%0d stem_handover=%0d controller=%0d weight=%0d backend_other=%0d affine=%0d residual=%0d gap=%0d logit=%0d",
                         image_edges,stem_edges,controller_edges,weight_edges,compute_edges,affine_edges,residual_edges,gap_edges,logit_edges);
                $display("WEIGHT_WAIT_EDGES %0d",weight_stall_edges);
                finished=1;
            end
        end
    end
endmodule

bind openeye_mac30_filter_parallel_network_tb openeye_mac30_filter_parallel_ledger #(.WEIGHT_WORDS(WEIGHT_WORDS)) ledger (
`ifdef MAC30_MIXED_NETWORK
    .weight_available(weight_valid),.expected_words(expected_words),
`else
    .weight_available(1'b1),.expected_words(WEIGHT_WORDS),
`endif
    .clk(engine_clk),.rst(rst),.image_write(image),.image_address(addr),.graph_start(graph_start),
    .last_logit(logit_valid && logit_index==999),.opcode(system_top.dut.engine.op),
    .graph_state(system_top.dut.engine.state),.backend_state(system_top.dut.engine.strip_site ? {2'b00,system_top.dut.engine.strip_load} :
                                          system_top.dut.engine.pair_site ? {2'b00,system_top.dut.engine.pair_load} :
                                          {2'b00,system_top.dut.engine.spatial.requesting}),.weight_address(weight_index)
);
