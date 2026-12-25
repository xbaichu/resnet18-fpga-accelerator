// Drive the 64-bit input port from a file and watch the output port.
// A word is held until the core accepts it.
reg in_valid=0;
reg [63:0] in_data=0;
wire in_ready;
wire [2:0] in_kind;    // 0 program, 1 weight, 2 coefficient, 3 image
wire [3:0] in_bytes;
integer source_fd, accepted=0, logit_count=0;
integer first_edge=-1, image_edge=-1, final_edge=-1;
string ingress;
initial begin
    if (!$value$plusargs("INGRESS=%s",ingress)) $fatal(1,"Missing input");
    source_fd=$fopen(ingress,"r");
    if (!source_fd) $fatal(1,"Cannot open input");
    repeat(4) @(negedge clk);
    rst=1;
    @(negedge clk);
    while ($fscanf(source_fd,"%h",in_data)==1) begin
        in_valid=1;
        do @(posedge clk); while(!in_ready);
        @(negedge clk);
    end
    if (!$feof(source_fd)) $fatal(1,"Malformed input");
    in_valid=0;
    in_data=0;
    $fclose(source_fd);
end
always @(posedge clk) if(rst) begin
    if(in_valid && in_ready) begin
        if(first_edge<0) first_edge=elapsed;
        if(in_kind==3 && image_edge<0) image_edge=elapsed;
        if(in_kind>3 || (in_bytes!=7 && in_bytes!=8) || (in_bytes==7 && |in_data[63:56]) ||
           final_edge>=0) $fatal(1,"Invalid input transfer");
        accepted++;
    end
    if(logit_valid) begin
        if(image_edge<0 || logit_index!=logit_count || logit_count>=1000)
            $fatal(1,"Invalid logit order");
        logit_count++;
        if(logit_count==1000) final_edge=elapsed;
    end
end
task automatic check_link;
    if(in_valid || first_edge<0 || image_edge<=first_edge || final_edge<=image_edge ||
       logit_count!=1000) $fatal(1,"Incomplete run");
    $display("RUN_PASS words=%0d logits=%0d first=%0d last=%0d cycles=%0d",
             accepted,logit_count,first_edge,final_edge,final_edge-first_edge);
endtask
