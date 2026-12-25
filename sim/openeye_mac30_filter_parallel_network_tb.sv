
`timescale 1ns/1ps
module openeye_mac30_filter_parallel_network_tb #(parameter WEIGHT_WORDS=1458688);
    reg clk=0, rst=0;
    wire logit_valid, invalid, finished;
    wire [9:0] logit_index;
    wire [63:0] logit_value;
    `include "r18_cold_link.svh"
    r18_dense_top system_top(.clk_i(clk),.dense_i(1'b0),.*);
    wire engine_clk=system_top.work_clk;
    wire done=system_top.done;
    wire graph_done=system_top.graph_done;
    wire graph_start=system_top.graph_start;
    wire image=system_top.image;
    wire weight_valid=system_top.weight_valid;
    wire [21:0] idx=system_top.idx, weight_index=system_top.weight_index;
    wire [31:0] addr=system_top.addr, ip=system_top.ip, expected_words;
    integer words;
    assign expected_words=words;
    initial if (!$value$plusargs("WORDS=%d",words) || words<1 || words>WEIGHT_WORDS)
        $fatal(1,"Bad weight count");
    always @(posedge clk) if(rst && invalid) $fatal(1,"Wrapper error");
int stage1_issues=0, stage1_reads=0, stage1_padded=0;
    always @(posedge engine_clk) if(rst && system_top.dut.engine.stage1_strip) begin
        if(system_top.dut.engine.stage1_read) stage1_reads++;
        if(system_top.dut.engine.strip_kernel.issue) begin
            stage1_issues++;
            if(system_top.dut.engine.retained!=4 && system_top.dut.engine.strip_kernel.rank_id[1] && (!system_top.dut.engine.stage1_rank3 || system_top.dut.engine.strip_kernel.rank_id[0])) stage1_padded++;
        end
    end
    final $display("STAGE1_STRIP issues=%0d reads=%0d padded=%0d",
                   stage1_issues,stage1_reads,stage1_padded);
// Simulation only. The oracle comes from the expanded weights and the fixed
// reference tensors. It is not connected to an input of the accelerator.
localparam integer RAW_SIZE=3219264, SCAN_SIZE=1681896;
reg signed [31:0] expected_psums [0:RAW_SIZE-1];
bit seen_psums [0:RAW_SIZE-1];
string raw_path;
integer raw_start, plane, group_count;
integer sent_in_group=0, observed_group=0, observed_psums=0, scanned_psums=0;
integer active_ip=-1, expected_post=-1, scanned_in_layer=0, completed_convs=0;
integer strip_hits=0, strip_issues=0, strip_reads=0, strip_padding=0;
integer strip_pairs=0, strip_words=0;
initial begin
    if(!$value$plusargs("PSUMS=%s",raw_path)) $fatal(1,"Missing raw PSUM oracle");
    $readmemh(raw_path,expected_psums);
end

task automatic check_partial(input integer address, input integer datum_in);
    integer pos, expected_value;
    begin
        if (address<0 || address>=plane || observed_group>=group_count)
            $fatal(1,"PSUM address outside tensor ip=%0d group=%0d addr=%0d",
                ip,observed_group,address);
        pos=raw_start+observed_group*plane+address;
        expected_value=expected_psums[pos];
        if(observed_group>0) expected_value-=expected_psums[pos-plane];
        if(seen_psums[pos] || expected_value!==datum_in)
            $fatal(1,"PSUM ip=%0d group=%0d addr=%0d seen=%d observed=%0d expected=%0d",
                ip,observed_group,address,seen_psums[pos],datum_in,expected_value);
        seen_psums[pos]=1;
        sent_in_group++;
        observed_psums++;
    end
endtask

always @(posedge engine_clk) if(rst) begin
    if(system_top.dut.engine.spatial_start) begin
        if(active_ip!=-1) $fatal(1,"Missing final PSUM scan at %0d",active_ip);
        active_ip=ip;
        case(ip)
            0: begin raw_start=0; plane=200704; group_count=1; expected_post=12; end
            13: begin raw_start=200704; plane=200704; group_count=1; expected_post=25; end
            27: begin raw_start=401408; plane=200704; group_count=1; expected_post=39; end
            40: begin raw_start=602112; plane=200704; group_count=1; expected_post=52; end
            54: begin raw_start=802816; plane=100352; group_count=1; expected_post=78; end
            79: begin raw_start=903168; plane=100352; group_count=2; expected_post=95; end
            96: begin raw_start=1103872; plane=100352; group_count=1; expected_post=120; end
            122: begin raw_start=1204224; plane=100352; group_count=2; expected_post=138; end
            139: begin raw_start=1404928; plane=100352; group_count=2; expected_post=155; end
            157: begin raw_start=1605632; plane=50176; group_count=2; expected_post=189; end
            190: begin raw_start=1705984; plane=50176; group_count=4; expected_post=254; end
            255: begin raw_start=1906688; plane=50176; group_count=2; expected_post=287; end
            289: begin raw_start=2007040; plane=50176; group_count=4; expected_post=353; end
            354: begin raw_start=2207744; plane=50176; group_count=4; expected_post=418; end
            420: begin raw_start=2408448; plane=25088; group_count=4; expected_post=548; end
            549: begin raw_start=2508800; plane=25088; group_count=8; expected_post=805; end
            806: begin raw_start=2709504; plane=25088; group_count=4; expected_post=934; end
            936: begin raw_start=2809856; plane=25088; group_count=8; expected_post=1192; end
            1193: begin raw_start=3010560; plane=25088; group_count=8; expected_post=1449; end
            1452: begin raw_start=3211264; plane=1000; group_count=8; expected_post=2452; end
            default: $fatal(1,"Unknown convolution ip=%0d",ip);
        endcase
        observed_group=0;
        scanned_in_layer=0;
        sent_in_group=0;
        if(system_top.dut.engine.stage2_strip) strip_hits++;
    end
    if(system_top.dut.engine.stage2_strip && system_top.dut.engine.spatial_work) begin
        if(system_top.dut.engine.strip_kernel.issue) begin
            strip_issues++;
            if(system_top.dut.engine.retained!=4 && system_top.dut.engine.strip_kernel.rank_id==3) strip_padding++;
        end
        if(system_top.dut.engine.strip_read) strip_reads++;
        if(system_top.dut.engine.strip_load && weight_valid) strip_words++;
        if(system_top.dut.engine.strip_valid && system_top.dut.engine.dual_ready) strip_pairs++;
    end
    if(system_top.dut.engine.spatial_work && system_top.dut.engine.spatial_valid && system_top.dut.engine.dual_ready) begin
        if(ip!=active_ip || system_top.dut.engine.spatial_acc!==(observed_group!=0))
            $fatal(1,"PSUM group mismatch ip=%0d group=%0d",ip,observed_group);
        check_partial(32'(system_top.dut.engine.spatial_addr0),32'($signed(system_top.dut.engine.spatial_partial)));
        if(system_top.dut.engine.spatial_second)
            check_partial(32'(system_top.dut.engine.spatial_addr1),32'($signed(system_top.dut.engine.spatial_partial1)));
        if(sent_in_group==plane) begin
            sent_in_group=0;
            observed_group++;
        end
    end
    if(system_top.dut.engine.spatial_done && (observed_group!=group_count || sent_in_group!=0))
        $fatal(1,"Incomplete partials at ip=%0d",ip);
    if(system_top.dut.engine.dual_scan && (system_top.dut.engine.post_input_fire ||
            (system_top.dut.engine.state==17 && system_top.dut.engine.logit_ready))) begin
        if(ip!=expected_post || active_ip<0 ||
           (system_top.dut.engine.state==17 ? 32'($signed(system_top.dut.engine.value)) :
                                    32'($signed(system_top.dut.engine.dual_value))) !==
           expected_psums[raw_start+(group_count-1)*plane+scanned_in_layer])
            $fatal(1,"Cumulative PSUM before affine/bias at ip=%0d idx=%0d",ip,scanned_in_layer);
        scanned_in_layer++;
        scanned_psums++;
        if(system_top.dut.engine.post_input_fire && system_top.dut.engine.post_response_pair) begin
            if(32'($signed(system_top.dut.engine.dual_value1)) !==
               expected_psums[raw_start+(group_count-1)*plane+scanned_in_layer])
                $fatal(1,"Cumulative PSUM lane1 before affine/bias at ip=%0d idx=%0d",ip,scanned_in_layer);
            scanned_in_layer++;
            scanned_psums++;
        end
        if(scanned_in_layer==plane) begin
            completed_convs++;
            active_ip=-1;
        end
    end
    if(logit_valid && logit_index==999) begin
        if(completed_convs!=20 || observed_psums!=RAW_SIZE || scanned_psums!=SCAN_SIZE)
            $fatal(1,"Incomplete pre-affine check %0d/%0d/%0d",
                   completed_convs,observed_psums,scanned_psums);
        $display("RAW_PASS layers=%0d partials=%0d scan=%0d",
                 completed_convs,observed_psums,scanned_psums);
        $display("STAGE2_STRIP layers=%0d issues=%0d reads=%0d padded=%0d pairs=%0d words=%0d",
                strip_hits,strip_issues,strip_reads,strip_padding,strip_pairs,strip_words);
    end
end
// Counts describe only accepted work on the 14x14 output path.
integer third_hits=0, third_issues=0, third_reads=0, third_padding=0;
integer third_pairs=0, third_words=0;
always @(posedge engine_clk) if (rst) begin
    if(system_top.dut.engine.spatial_start && system_top.dut.engine.stage3_strip) third_hits++;
    if(system_top.dut.engine.stage3_strip && system_top.dut.engine.spatial_work) begin
        if(system_top.dut.engine.strip_kernel.issue) begin
            third_issues++;
            if(system_top.dut.engine.strip_kernel.rank_id>=system_top.dut.engine.retained) third_padding++;
        end
        if(system_top.dut.engine.strip_read) third_reads++;
        if(system_top.dut.engine.strip_load && weight_valid) third_words++;
        if(system_top.dut.engine.strip_valid && system_top.dut.engine.dual_ready) third_pairs++;
    end
    if(logit_valid && logit_index==999)
        $display("STAGE3_STRIP layers=%0d issues=%0d reads=%0d padded=%0d pairs=%0d words=%0d",
            third_hits,third_issues,third_reads,third_padding,third_pairs,third_words);
end

// Count the accepted 64-bit transfers that take place during computation,
// separately from the mutually exclusive totals of the network ledger.
integer panel_loads=0, panel_in_run=0, panel_parallel=0;
integer panels_ready=0, panels_retired=0;
always @(posedge engine_clk) if(rst) begin
    if(system_top.dut.engine.strip_site && system_top.dut.engine.spatial_work && system_top.dut.engine.strip_kernel.use_pages) begin
        if(system_top.dut.engine.strip_kernel.load) begin
            panel_loads++;
            if(system_top.dut.engine.strip_kernel.state==2) panel_in_run++;
            if(system_top.dut.engine.strip_kernel.issue) panel_parallel++;
        end
        if(system_top.dut.engine.strip_kernel.end_panel_load) panels_ready++;
        if(system_top.dut.engine.strip_kernel.last_panel_read) panels_retired++;
    end
    if(logit_valid && logit_index==999)
        $display("PANEL_PASS words=%0d run_words=%0d same_edge=%0d completed=%0d retired=%0d",
            panel_loads,panel_in_run,panel_parallel,panels_ready,panels_retired);
end

// The two parity groups are real memory enables, not an estimate of host DMA.
integer primary_enables=0, extra_enables=0, borrowed_cycles=0;
always @(posedge engine_clk) if(rst) begin
    if(|system_top.dut.shared_pair_image_read) begin
        borrowed_cycles++;
        if(system_top.dut.shared_pair_image_read!==system_top.dut.shared_image_read || system_top.dut.shared_weight_read)
            $fatal(1,"Port B acquisition conflicts with another client");
    end
    for(integer k=0;k<2;k++) begin
        if(system_top.dut.shared_image_read[k]) primary_enables++;
        if(system_top.dut.shared_pair_image_read[k]) begin
            extra_enables++;
            if(system_top.dut.shared_pair_image_address[k*12+:12]!==system_top.dut.shared_image_address[k*12+:12]+12'd1)
                $fatal(1,"Port B must read the adjacent row");
        end
    end
    if(done) $display("STEM_PORTS_PASS primary=%0d extra=%0d borrowed=%0d",
        primary_enables,extra_enables,borrowed_cycles);
end

// Use acceptance at the real port. A blocked word must never advance the parser.
integer packet_headers=0, short_banks=0, full_banks=0, packet_words=0;
always @(posedge engine_clk) if(rst) begin
    if(system_top.dut.engine.spatial.ingress.compact_rank3 && system_top.dut.engine.spatial.ingress.accept) begin
        packet_words++;
        if(system_top.dut.engine.spatial.ingress.phase==0) packet_headers++;
        if(system_top.dut.engine.spatial.ingress.phase==1) begin
            if(system_top.dut.engine.spatial.ingress.short_bank) short_banks++;
            else full_banks++;
        end
    end
    if(logit_valid && logit_index==999)
        $display("PACKET_PASS headers=%0d short_banks=%0d full_banks=%0d words=%0d",
            packet_headers,short_banks,full_banks,packet_words);
end

// Stage 4 issues 128 filters x 2 pixels. Suppress the phantom pixel
// in the last pair of each seven-column row before PSUM accumulation.
integer fourth_hits=0, fourth_issues=0, fourth_reads=0, fourth_padding=0;
integer fourth_pairs=0, fourth_singles=0, fourth_words=0, fourth_tails=0;
always @(posedge engine_clk) if (rst) begin
    if(system_top.dut.engine.spatial_start && system_top.dut.engine.stage4_strip) fourth_hits++;
    if(system_top.dut.engine.stage4_strip && system_top.dut.engine.spatial_work) begin
        if(system_top.dut.engine.strip_issue) begin
            fourth_issues++;
            if(system_top.dut.engine.strip_kernel.rank_id==3) fourth_padding++;
        end
        if(system_top.dut.engine.strip_read) fourth_reads++;
        if(system_top.dut.engine.strip_load && weight_valid) begin
            fourth_words++;
            packet_words++;
            case(system_top.dut.engine.strip_kernel.slot)
                0: packet_headers++;
                1,4: begin
                    if(system_top.dut.engine.strip_kernel.short_packet) short_banks++;
                    else full_banks++;
                end
                default: ;
            endcase
        end
        if(system_top.dut.engine.strip_tail) fourth_tails++;
        if(system_top.dut.engine.strip_valid && system_top.dut.engine.dual_ready) begin
            if(system_top.dut.engine.spatial_second !== ((system_top.dut.engine.strip_addr0 % 7) != 6))
                $fatal(1,"Invalid second pixel on 7x7 tile");
            if(system_top.dut.engine.spatial_second) fourth_pairs++;
            else fourth_singles++;
        end
    end
    if(logit_valid && logit_index==999)
        $display("STAGE4_STRIP layers=%0d issues=%0d reads=%0d padded=%0d pairs=%0d singles=%0d words=%0d tails=%0d",
            fourth_hits,fourth_issues,fourth_reads,fourth_padding,fourth_pairs,
            fourth_singles,fourth_words,fourth_tails);
end

// Before BN and pooling. Verify data and order for every accepted scalar.
reg signed [31:0] raw_stem [0:802815];
integer raw_count=0;
string raw_stem_file;
initial begin
    if(!$value$plusargs("RAW_STEM=%s",raw_stem_file)) $fatal(1,"Missing stem oracle");
    $readmemh(raw_stem_file,raw_stem);
end
always @(posedge engine_clk) if(rst) begin
    if(system_top.dut.frontend.conv_valid && system_top.dut.frontend.conv_ready) begin
        if(raw_count>=802816 || system_top.dut.frontend.conv_filter!==2*(raw_count/25088) ||
           system_top.dut.frontend.conv_x!==(raw_count/224)%112 ||
           system_top.dut.frontend.conv_y!==(raw_count/2)%112 ||
           system_top.dut.frontend.conv_data!==raw_stem[25088*(raw_count/25088)+(raw_count/2)%12544] ||
           system_top.dut.frontend.conv_data1!==raw_stem[25088*(raw_count/25088)+(raw_count/2)%12544+12544])
            $fatal(1,"Conv7x7 pair mismatch at index %0d",raw_count);
        raw_count+=2;
    end
    if(done) begin
        if(raw_count!=802816) $fatal(1,"Incomplete raw Conv7x7");
        $display("RAW_STEM_PASS values=%0d",raw_count);
    end
end

// Count paired vectors at the shared DSP boundary and forbid a partial
// handover. Each 7-row window has four batches. The spare tap is zero.
integer rgb_batches=0,rgb_groups=0,rgb_switches=0;
always @(posedge engine_clk) if(rst) begin
    if (system_top.dut.rgb_request[1682] && system_top.dut.rgb_request[1681]) begin
        if (!system_top.dut.shared_stem_phase || system_top.dut.rgb_request[1680] !== (rgb_batches%4==0))
            $fatal(1,"Unexpected shared stem transaction at batch %0d",rgb_batches);
        if (system_top.dut.rgb_request[1680+:3]!==system_top.dut.rgb_request[3363+:3] ||
            system_top.dut.rgb_request[0+:1344]!==system_top.dut.rgb_request[1683+:1344])
            $fatal(1,"Two filters did not use the same window");
        rgb_batches++;
        if (system_top.dut.rgb_request[1680]) begin
            if (system_top.dut.rgb_request[1344+:168]!==0 || system_top.dut.rgb_request[3027+:168]!==0) $fatal(1,"Missing 7-row pad");
            rgb_groups++;
        end
    end
    if (system_top.dut.shared_pair_image_read!==system_top.dut.shared_image_read)
        $fatal(1,"Unpaired memory request");
    if (system_top.dut.engine.spatial.handover) begin
        if (rgb_batches!=401408 || rgb_groups!=100352)
            $fatal(1,"Graph started before the stem finished");
        rgb_switches++;
    end
    if (logit_valid && logit_index==999) begin
        if (rgb_switches!=1) $fatal(1,"Wrong number of ownership changes");
        $display("JOINT_NETWORK_PASS batches=%0d groups=%0d switches=%0d",rgb_batches,rgb_groups,rgb_switches);
    end
end

    always #5 clk=!clk;
    integer img, wgt, aff, count=0, elapsed=0;
    reg [7:0] stem_oracle [0:200703];
    integer stem_slot;
    reg [7:0] expected;
    string dir, weight_path;
    integer affine_file, forwarded, logits, n_forward=0, n_logit=0, first=-1, last=-1;
    integer expected_forwarded=2435048;
    reg [31:0] ref_ip, ref_address;
    reg [63:0] ref_word;
    // The frozen unfused trace stores a complete affine tensor and then
    // the corresponding residual tensor. Buffer only the former in the TB.
    // Every internal transfer is compared, even if no scratch write occurs.
    reg [63:0] affine_expected [0:200703];
    integer affine_count=0, project_count=0, tensor_values=0;
    integer affine_pos=0, residual_pos=0, fused_blocks=0;
    integer fused_ip=-1, affine_dst=0;
    string full_trace;
    task automatic load_affine_reference;
        reg [31:0] expected_ip, addr_ref;
        reg [63:0] datum_ref;
        begin
            if (affine_pos!=tensor_values || residual_pos!=tensor_values)
                $fatal(1,"Previous residual incomplete at IP %0d",ip);
            case (ip)
                25,52: tensor_values=200704;
                120,155: tensor_values=100352;
                287,418: tensor_values=50176;
                934,1449: tensor_values=25088;
                default: $fatal(1,"Unexpected fused affine IP %0d",ip);
            endcase
            fused_ip=ip;
            affine_dst=(ip==120 || ip==287 || ip==934) ? 802816 : 602112;
            if (system_top.dut.engine.a2!==affine_dst || system_top.dut.engine.a3!==tensor_values ||
                system_top.dut.engine.projection_fused!==(affine_dst==802816))
                $fatal(1,"Invalid affine destination, size or type at IP %0d",ip);
            for (integer j=0;j<tensor_values;j++) begin
                if ($fscanf(forwarded,"%h %h %h",expected_ip,addr_ref,datum_ref)!=3 ||
                    expected_ip!==ip || addr_ref!==affine_dst+j)
                    $fatal(1,"Unexpected affine reference at IP %0d, index %0d",ip,j);
                affine_expected[j]=datum_ref;
            end
            affine_pos=0;
            residual_pos=0;
            fused_blocks++;
        end
    endtask
    task automatic check_fused_reference;
        begin
            if (system_top.dut.engine.state==20) load_affine_reference();
            if (system_top.dut.engine.fused_active && system_top.dut.engine.post_output_fire) begin
                if (ip!=fused_ip || affine_pos>=tensor_values ||
                    system_top.dut.engine.post_data!==affine_expected[affine_pos])
                    $fatal(1,"Internal affine mismatch at IP %0d, index %0d",ip,affine_pos);
                if (affine_dst==802816) project_count++;
                affine_count++;
                affine_pos++;
                n_forward++;
                if (system_top.dut.engine.post_out_pair) begin
                    if (affine_pos>=tensor_values ||
                        system_top.dut.engine.post_data1!==affine_expected[affine_pos])
                        $fatal(1,"Internal affine lane1 mismatch at IP %0d, index %0d",ip,affine_pos);
                    if (affine_dst==802816) project_count++;
                    affine_count++;
                    affine_pos++;
                    n_forward++;
                end
            end
            if (system_top.dut.engine.fused_active && system_top.dut.scratch_write) begin
                if (ip!=fused_ip || residual_pos>=affine_pos ||
                    system_top.dut.scratch_address!==residual_pos)
                    $fatal(1,"Residual address/order mismatch at IP %0d, index %0d",ip,residual_pos);
                residual_pos++;
                if (system_top.dut.scratch_write_pair) residual_pos++;
            end
        end
    endtask
    task automatic finish_fused_reference;
        begin
            if (affine_pos!=tensor_values || residual_pos!=tensor_values ||
                fused_blocks!=8 || affine_count!=752640 || project_count!=175616)
                $fatal(1,"Incomplete fused residual checks");
            $display("FUSED_PASS blocks=%0d internal=%0d projections=%0d writes=%0d",
                     fused_blocks,affine_count,project_count,n_forward-affine_count);
        end
    endtask

    always @(posedge engine_clk) if (rst) begin
        if(image && addr==0) first=elapsed;
        check_fused_reference();
        if(system_top.dut.scratch_write && system_top.dut.engine.instruction[31:0]!=1) begin
            if($fscanf(forwarded,"%h %h %h",ref_ip,ref_address,ref_word)!=3 ||
               ref_ip!==(system_top.dut.engine.fused_active ? ip+1 : ip) || ref_address!==system_top.dut.scratch_address || ref_word!==system_top.dut.scratch_write_data)
                $fatal(1,"Forward %0d IP %0d/%0d address %0d/%0d value %h/%h",n_forward,ip,ref_ip,
                       system_top.dut.scratch_address,ref_address,system_top.dut.scratch_write_data,ref_word);
            n_forward++;
            if(system_top.dut.scratch_write_pair) begin
                if($fscanf(forwarded,"%h %h %h",ref_ip,ref_address,ref_word)!=3 ||
                   ref_ip!==(system_top.dut.engine.fused_active ? ip+1 : ip) || ref_address!==(system_top.dut.scratch_address+1) ||
                   ref_word!=={{56{system_top.dut.scratch_write_data1[7]}},system_top.dut.scratch_write_data1})
                    $fatal(1,"Forward lane1 %0d IP %0d/%0d address %0d/%0d value %h/%h",n_forward,ip,ref_ip,
                           system_top.dut.scratch_address+1,ref_address,{{56{system_top.dut.scratch_write_data1[7]}},system_top.dut.scratch_write_data1},ref_word);
                n_forward++;
            end
        end
        if(logit_valid) begin
            if($fscanf(logits,"%h",ref_word)!=1 || logit_index!==n_logit[9:0] || logit_value!==ref_word)
                $fatal(1,"Logit mismatch at %0d",n_logit);
            n_logit++;last=elapsed;
        end
        if(system_top.dut.engine.spatial_start) $display("LAYER_START ip=%0d edge=%0d",ip,elapsed);
        if(system_top.dut.engine.spatial_done) $display("LAYER_DONE ip=%0d edge=%0d",ip,elapsed);
    end
    always @(posedge engine_clk) if (rst) begin

        if (invalid || elapsed > 95000000) $fatal(1, "Invalid transfer or timeout at ip %0d edge %0d",ip,elapsed);
        if (system_top.dut.stem_valid) begin
            stem_slot = (count/6272)*6272 + (count/2)%3136 + (count%2)*3136;
            expected = stem_oracle[stem_slot];
            if (count>=200704 || system_top.dut.stem_outputs!==stem_slot ||
                system_top.dut.stem_data!==expected)
                $fatal(1,"Stem mismatch at %0d",count);
            count++;
        end
    end
    always @(posedge clk) if(rst) elapsed<=elapsed+1;


    initial begin
        if(!$value$plusargs("FIXTURE=%s",dir) || !$value$plusargs("FULL_TRACE=%s",full_trace)) $fatal(1,"Missing test inputs");
        forwarded=$fopen(full_trace,"r");
        $readmemh({dir,"/actual-stem.hex"},stem_oracle);
        logits=$fopen({dir,"/actual-output.hex"},"r");
        if(!forwarded || !logits) $fatal(1,"Missing graph evidence");
        wait(rst && finished);
        @(negedge clk);
        finish_fused_reference();
        check_link();
        if(idx!=expected_words || count!=200704 || n_logit!=1000 || n_forward!=2435048 ||
           first!=image_edge || last!=final_edge  ||
           $fscanf(forwarded,"%h",ref_word)==1 || $fscanf(logits,"%h",ref_word)==1)
            $fatal(1,"Incomplete graph");
        $display("NETWORK_PASS stem=%0d forwarded=%0d logits=%0d first=%0d last=%0d cycles=%0d",
                 count,n_forward,n_logit,first,last,last-first);
        $finish;
    end
endmodule
