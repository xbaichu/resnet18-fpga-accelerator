// AXI4-Lite. Address and data are latched independently.
module zybo_regs #(
    parameter integer P = 32,
    parameter integer DEPTH = 1728
) (
    input wire clk, rst,
    input wire [5:0] s_awaddr, s_araddr,
    input wire s_awvalid, s_wvalid, s_bready, s_arvalid, s_rready,
    input wire [31:0] s_wdata,
    input wire [3:0] s_wstrb,
    output wire s_awready, s_wready, s_arready,
    output reg [1:0] s_bresp, s_rresp,
    output reg s_bvalid, s_rvalid,
    output reg [31:0] s_rdata,
    output reg start, busy, irq,
    input wire finish, failed,
    output wire [31:0] src, weights, coeff, skip, dst,
    output wire [9:0] channels,
    output wire [10:0] filters,
    output wire [7:0] width,
    output wire [2:0] kernel, n,
    output wire [1:0] stride,
    output wire [3:0] flags,
    output wire signed [25:0] a, b,
    output wire invalid
);
    reg [31:0] cfg [1:14];
    reg [5:0] addr;
    reg [31:0] data;
    reg [3:0] strb;
    reg got_a, got_w, error;
    assign s_awready = !got_a && !s_bvalid && !rst;
    assign s_wready = !got_w && !s_bvalid && !rst;
    assign s_arready = !s_rvalid && !rst;
    assign src = cfg[1];
    assign weights = cfg[2];
    assign coeff = cfg[3];
    assign skip = cfg[4];
    assign dst = cfg[5];
    assign channels = cfg[6][9:0];
    assign filters = cfg[7][10:0];
    assign width = cfg[8][7:0];
    assign kernel = cfg[9][2:0];
    assign stride = cfg[10][1:0];
    assign n = cfg[11][2:0];
    assign flags = cfg[12][3:0];
    assign a = cfg[13][25:0];
    assign b = cfg[14][25:0];
    assign invalid = ((src | weights | coeff | skip | dst) & 32'd7) != 0 ||
        cfg[6] == 0 || cfg[6] > 512 || cfg[7] == 0 || cfg[7] > 1024 ||
        cfg[8] == 0 || cfg[8] > 224 ||
        !(cfg[9] == 1 || cfg[9] == 3 || cfg[9] == 7) ||
        !(cfg[10] == 1 || cfg[10] == 2) || cfg[11] == 0 || cfg[11] > 4 ||
        cfg[12] > 15 || (flags[3] && (width != 1 || kernel != 1 ||
        filters[0] || flags[2:0] != 0)) || (flags[2] && flags[1:0] != 1);

    // Read the status at 0 and the hardware configuration at 0x3c.
    always @(posedge clk) begin
        start <= 0;
        if (rst) begin
            got_a <= 0;
            got_w <= 0;
            s_bvalid <= 0;
            s_rvalid <= 0;
            busy <= 0;
            irq <= 0;
            error <= 0;
        end else begin
            if (s_awready && s_awvalid) begin
                got_a <= 1;
                addr <= s_awaddr;
            end
            if (s_wready && s_wvalid) begin
                got_w <= 1;
                data <= s_wdata;
                strb <= s_wstrb;
            end
            if (s_bvalid && s_bready) s_bvalid <= 0;
            if (got_a && got_w) begin
                got_a <= 0;
                got_w <= 0;
                s_bvalid <= 1;
                s_bresp <= 0;
                if (addr[1:0] != 0 || addr[5:2] == 15 || busy) s_bresp <= 2;
                else if (addr == 0) begin
                    if (strb[0] && |data[1:0]) begin
                        irq <= 0;
                        error <= 0;
                        busy <= data[0];
                        start <= data[0];
                    end
                end else begin
                    for (integer i = 1; i <= 14; i = i+1)
                        for (integer j = 0; j < 4; j = j+1)
                            if (addr[5:2] == 4'(i) && strb[j])
                                cfg[i][8*j+:8] <= data[8*j+:8];
                end
            end
            if (finish) begin
                busy <= 0;
                irq <= 1;
                error <= failed;
            end
            if (s_rvalid && s_rready) s_rvalid <= 0;
            if (s_arvalid && s_arready) begin
                s_rvalid <= 1;
                s_rresp <= 0;
                case (s_araddr)
                    0: s_rdata <= {29'd0,error,irq,busy};
                    60: s_rdata <= {16'(DEPTH),16'(P)};
                    default: begin s_rdata <= 0; s_rresp <= 2; end
                endcase
            end
        end
    end
endmodule
