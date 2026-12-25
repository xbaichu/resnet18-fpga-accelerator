// One tile spans four consecutive output pixels (64 filters) or two
// (128 filters). Move down the image before moving to the next tile
// column. At stride one, all three uses of a physical input row hit one
// slot. The fourth slot can fill while the current window is in use.
module openeye_stage2_strip_reader(
    input wire clk, reset, start, stage1, stage3, stage4, stride2, two_quartets, read_ready, issue_ready,
    input wire [1:0] final_rank,
    input wire [31:0] read_data,
    output wire read_valid,
    output wire [11:0] read_pixel,
    output wire [8:0] read_channel,
    output wire issue_valid, done,
    output wire [11:0] output_pixel,
    output wire [3:0] tap, quartet,
    output wire [1:0] rank_id,
    output wire [2:0] group_id, output wire [1:0] half_filters, output wire right_single,
    output wire [127:0] samples, odd_samples
);
    reg active, producer_done;
    reg [4:0] write_pass, read_pass;
    reg [3:0] occupied;
    reg [1:0] writer, center;
    reg [5:0] py, y;
    reg [3:0] tile_in, tile_out;
    reg [2:0] column;
    reg [3:0] load_q, use_q;
    reg [1:0] dx, dy, rank_next;
    reg outstanding, last_response;
    reg [1:0] response_writer;
    reg [2:0] response_column;
    reg [3:0] response_q;
    wire [4:0] last_pass=stage4 ? 5'd31 : stage3 ? (stride2 ? 5'd3 : 5'd7) : (stage1 || stride2 ? 0 : 1);
    wire [3:0] last_tile=stage4 ? 4'd3 : stage3 ? 4'd6 : 4'd13;
    wire [5:0] side=stage4 ? 7 : stage1 ? 56 : stage3 ? 14 : 28;
    wire [5:0] width=stride2 ? side<<1 : side;
    wire [5:0] x0=stage1 || stride2 ? {tile_in,2'b00} : {1'b0,tile_in,1'b0};
    wire [5:0] ix=x0+column-1'b1;
    wire space=active && !producer_done && !occupied[writer] &&
               !(outstanding && last_response && response_writer==writer);
    wire [2:0] last_column=stage1 ? 5 : stride2 ? 4 : 3;
    wire [11:0] read_row=12'd14*py, output_row=12'd14*y;
    assign read_valid=space && ix<width;
    assign read_pixel=(stage4 ? read_row >> 1 : width==56 ? read_row << 2 : width==28 ? read_row << 1 : read_row)+ix;
    wire [2:0] write_group=stage4 ? write_pass[4:2] : {1'b0,stage3 ? write_pass[2:1] : write_pass[1:0]};
    assign read_channel={write_group,load_q,2'b00};
    wire accepted=read_valid && read_ready;
    wire advance=space && (!read_valid || read_ready);
    wire end_strip=column==last_column && (ix>=width || load_q==15);
    wire [1:0] reader=center+dy-2'd1;
    wire [31:0] column_samples[6], odd_column[6];
    // 4 rows x 8 quartets per parity use 32 distributed-memory entries.
    for(genvar c=0;c<6;c++) begin: window_column
        (* ram_style="distributed" *) reg [31:0] even_data[0:31], odd_data[0:31];
        always @(posedge clk)
            if(!reset && !start && outstanding && response_column==3'(c)) begin
                if(response_q[0]) odd_data[{response_writer,response_q[3:1]}] <= read_data;
                else even_data[{response_writer,response_q[3:1]}] <= read_data;
            end
        assign odd_column[c]=odd_data[{reader,use_q[3:1]}];
        assign column_samples[c] = !two_quartets && use_q[0] ?
            odd_column[c] : even_data[{reader,use_q[3:1]}];
    end
    wire last_y=y==side-1;
    wire padded_row=(dy==0 && y==0) || (dy==2 && last_y && !stride2);
    wire last_rank=rank_next==final_rank;
    wire last_q=use_q==(two_quartets ? 14 : 15);
    wire end_tap=dx==2 && last_q && last_rank;
    wire retire=last_y || dy==0 || (stride2 && dy==1);
    assign issue_valid=active && !padded_row && occupied[reader];
    assign output_pixel=(stage4 ? output_row >> 1 : stage1 ? output_row << 2 : stage3 ? output_row : output_row << 1)+
                        (stage1 ? {tile_out,2'b00} : {1'b0,tile_out,1'b0});
    assign group_id=stage4 ? read_pass[4:2] : {1'b0,stage3 ? read_pass[2:1] : read_pass[1:0]};
    assign half_filters=stage4 ? read_pass[1:0] : {1'b0,stage3 && read_pass[0]};
    assign right_single=stage4 && tile_out==last_tile;
    assign tap=3*dy+dx;
    assign quartet=use_q;
    assign rank_id=rank_next;
    wire [5:0] cols=tile_out==0 ? 6'b111110 :
        (tile_out!=last_tile || stride2) ? 6'b111111 : stage1 ? 6'b011111 : stage4 ? 6'b000011 : 6'b000111;
    for(genvar i=0;i<4;i++) begin: pixel
        // The last two lanes are unused and replicated later for 128 filters.
        wire [2:0] c=dx+(stage1 ? i : stride2 ? 2*(i%2) : i%2);
        assign samples[32*i+:32]=cols[c] ? column_samples[c] : 0;
        assign odd_samples[32*i+:32]=cols[c] ? odd_column[c] : 0;
    end
    assign done=!active && producer_done;
    always @(posedge clk) begin
        if(reset || start) begin
            active<=!reset;producer_done<=0;writer<=0;center<=0;occupied<=0;
            py<=0;y<=0;tile_in<=0;tile_out<=0;dy<=0;
            write_pass<=0;read_pass<=0;column<=0;load_q<=0;
            use_q<=0;rank_next<=0;dx<=0;outstanding<=0;
        end else begin
            outstanding<=accepted;
            if(accepted) begin
                response_writer<=writer;response_column<=column;response_q<=load_q;
                last_response<=end_strip;
            end
            if(outstanding && last_response) occupied[response_writer]<=1;
            if(advance) begin
                if(end_strip) begin
                    if(!accepted) occupied[writer]<=1;
                    writer<=writer+1'b1;column<=0;load_q<=0;
                    if(py==width-1) begin
                        py<=0;
                        if(tile_in==last_tile) begin
                            tile_in<=0;write_pass<=write_pass+1'b1;
                            if(write_pass==last_pass) producer_done<=1;
                        end else tile_in<=tile_in+1'b1;
                    end else py<=py+1'b1;
                end else if(!read_valid || load_q==15) begin column<=column+1'b1;load_q<=0;end
                else load_q<=load_q+1'b1;
            end
            if(active && (padded_row || (issue_valid && issue_ready))) begin
                if(padded_row || end_tap) begin
                    if(!padded_row && retire) occupied[reader]<=0;
                    use_q<=0;rank_next<=0;dx<=0;
                    if(dy==2) begin
                        dy<=0;center<=center+(stride2 ? 2'd2 : 2'd1);
                        if(last_y) begin
                            y<=0;
                            if(tile_out==last_tile) begin
                                tile_out<=0;read_pass<=read_pass+1'b1;
                                if(read_pass==last_pass) active<=0;
                            end else tile_out<=tile_out+1'b1;
                        end else y<=y+1'b1;
                    end else dy<=dy+1'b1;
                end else if(last_rank) begin
                    rank_next<=0;use_q<=use_q+(two_quartets ? 4'd2 : 4'd1);
                    if(last_q) dx<=dx+1'b1;
                end else rank_next<=rank_next+1'b1;
            end
        end
    end
endmodule
