// Stem image and weight setup precede native PSUM traffic. Each memory slice
// stores an RGB lane's seven image bytes and optionally its seven weights.
module openeye_stem_psum_uram #(
    parameter integer WEIGHTS = 0
) (
    input wire clk_i, stem_phase_i,
    input wire pair_image_read_i,
    input wire [11:0] pair_image_address_i,
    output wire [55:0] pair_image_data_o,
    input wire image_read_i,
    input wire [6:0] image_write_i,
    input wire [11:0] image_address_i,
    input wire weight_read_i,
    input wire [6:0] weight_write_i,
    input wire [8:0] weight_address_i,
    input wire [55:0] stem_data_i,
    output wire [55:0] image_data_o, weight_data_o,
    input wire [1:0] psum_read_i, psum_write_i,
    input wire [19:0] psum_address_i,
    input wire [83:0] psum_data_i,
    output reg [83:0] psum_data_o
);
    (* ram_style = "ultra" *) reg [55:0] memory [0:4095];
    reg [55:0] captured_a, captured_b;
    wire use_weights = stem_phase_i && WEIGHTS != 0;
    wire load_weights = use_weights && |weight_write_i;
    wire [11:0] address_a = stem_phase_i ? (load_weights ? {3'b111, weight_address_i} : image_address_i)
                                        : {2'b00, psum_address_i[9:0]};
    // Image rows end at 3583. The 448 weight rows occupy 3584..4031.
    wire [11:0] address_b = stem_phase_i ? (pair_image_read_i ? pair_image_address_i : {3'b111, weight_address_i})
                                                    : {2'b01, psum_address_i[19:10]};
    wire [6:0] write_a = stem_phase_i ? (load_weights ? weight_write_i : image_write_i) : {7{psum_write_i[0]}};
    wire write_b = !stem_phase_i && psum_write_i[1];
    wire read_a = stem_phase_i ? image_read_i : psum_read_i[0];
    wire read_b = stem_phase_i ? pair_image_read_i || (use_weights && weight_read_i && !load_weights) : psum_read_i[1];
    wire [55:0] data_a = stem_phase_i ? stem_data_i : {14'd0, psum_data_i[41:0]};

    assign image_data_o = captured_a;
    assign weight_data_o = captured_b;
    assign pair_image_data_o = captured_b;
    // A port keeps its last read value during byte writes or when disabled.
    // Express enable, byte masks and NO_CHANGE explicitly for RAM inference.
    always @(posedge clk_i)
        if (read_a || |write_a) begin
            for (integer byte_index = 0; byte_index < 7; byte_index++)
                if (write_a[byte_index])
                    memory[address_a][8*byte_index+:8] <= data_a[8*byte_index+:8];
            if (!(|write_a))
                captured_a <= memory[address_a];
        end

    always @(posedge clk_i)
        if (read_b || write_b) begin
            if (write_b)
                memory[address_b] <= {14'd0, psum_data_i[83:42]};
            if (!write_b)
                captured_b <= memory[address_b];
        end
    always @(posedge clk_i)
        psum_data_o <= {captured_b[41:0], captured_a[41:0]};

`ifndef SYNTHESIS
    always @(posedge clk_i) begin
        if (stem_phase_i && (|psum_read_i || |psum_write_i))
            $fatal(1, "Native PSUM attempted to access UltraRAM during stem");
        if (pair_image_read_i && (!stem_phase_i || pair_image_address_i>=3584 ||
                                 (use_weights && (weight_read_i || load_weights))))
            $fatal(1, "Invalid second stem image read on the shared memory port");
        if (!stem_phase_i && (image_read_i || |image_write_i || weight_read_i || |weight_write_i))
            $fatal(1, "Stem attempted to access UltraRAM during native compute");
        if (load_weights && (image_read_i || |image_write_i || weight_read_i))
            $fatal(1, "Stem weights and image require separate setup writes");
        if (stem_phase_i && ((image_read_i || |image_write_i) && image_address_i >= 3584 ||
                            use_weights && (weight_read_i || |weight_write_i) && weight_address_i >= 448))
            $fatal(1, "Stem address outside the admitted memory region");
    end
`endif
endmodule
