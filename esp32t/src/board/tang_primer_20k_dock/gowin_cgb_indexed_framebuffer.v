// 160x144 two-bit indexed framebuffer plus 144x4 RGB555 line palettes.
// Uses exactly four GW2A BSRAMs: three packed 4096x4 pixel memories and one
// 1024x16 palette memory.
module gowin_cgb_indexed_framebuffer (
    input  wire        write_clk,
    input  wire        pixel_write,
    input  wire [14:0] pixel_write_addr,
    input  wire [1:0]  pixel_write_data,
    input  wire        palette_write,
    input  wire [9:0]  palette_write_addr,
    input  wire [14:0] palette_write_data,

    input  wire        read_clk,
    input  wire [14:0] pixel_read_addr,
    input  wire [7:0]  palette_read_line,
    output wire [14:0] rgb555
);
    reg [1:0] first_pixel;
    always @(posedge write_clk) begin
        if (pixel_write && !pixel_write_addr[0])
            first_pixel <= pixel_write_data;
    end

    wire [13:0] packed_write_addr = pixel_write_addr[14:1];
    wire [13:0] packed_read_addr = pixel_read_addr[14:1];
    wire packed_write = pixel_write && pixel_write_addr[0];
    wire [3:0] packed_write_data = {pixel_write_data, first_pixel};
    wire [47:0] pixel_do;
    reg [1:0] pixel_read_bank;
    reg pixel_read_half;

    always @(posedge read_clk) begin
        pixel_read_bank <= packed_read_addr[13:12];
        pixel_read_half <= pixel_read_addr[0];
    end

    wire [3:0] packed_read_data = pixel_do[pixel_read_bank*16 +: 4];
    wire [1:0] pixel_index = pixel_read_half
        ? packed_read_data[3:2] : packed_read_data[1:0];
    reg [7:0] palette_read_line_q;
    always @(posedge read_clk)
        palette_read_line_q <= palette_read_line;
    wire [9:0] palette_read_addr = {palette_read_line_q, pixel_index};

    genvar bank;
    generate
        for (bank = 0; bank < 3; bank = bank + 1) begin : g_pixel_dpb
            wire write_select = packed_write_addr[13:12] == bank[1:0];
            wire read_select = packed_read_addr[13:12] == bank[1:0];
            wire [15:0] unused_dob;

            DPB #(
                .READ_MODE0(1'b0), .READ_MODE1(1'b0),
                .WRITE_MODE0(2'b00), .WRITE_MODE1(2'b00),
                .BIT_WIDTH_0(4), .BIT_WIDTH_1(4),
                .BLK_SEL_0(3'b000), .BLK_SEL_1(3'b000),
                .RESET_MODE("SYNC")
            ) u_pixel_dpb (
                .DOA(), .DOB(pixel_do[bank*16 +: 16]),
                .DIA({12'd0, packed_write_data}), .DIB(16'd0),
                .BLKSELA(3'b000), .BLKSELB(3'b000),
                .ADA({packed_write_addr[11:0], 2'b00}),
                .ADB({packed_read_addr[11:0], 2'b00}),
                .WREA(packed_write), .WREB(1'b0),
                .CLKA(write_clk), .CLKB(read_clk),
                .CEA(packed_write & write_select), .CEB(read_select),
                .OCEA(1'b0), .OCEB(1'b0),
                .RESETA(1'b0), .RESETB(1'b0)
            );
        end
    endgenerate

    wire [15:0] palette_do;
    DPB #(
        .READ_MODE0(1'b0), .READ_MODE1(1'b0),
        .WRITE_MODE0(2'b00), .WRITE_MODE1(2'b00),
        .BIT_WIDTH_0(16), .BIT_WIDTH_1(16),
        .BLK_SEL_0(3'b000), .BLK_SEL_1(3'b000),
        .RESET_MODE("SYNC")
    ) u_palette_dpb (
        .DOA(), .DOB(palette_do),
        .DIA({1'b0, palette_write_data}), .DIB(16'd0),
        .BLKSELA(3'b000), .BLKSELB(3'b000),
        // In x16 mode ADA[1:0] are byte write enables.
        .ADA({palette_write_addr, 2'b00, 2'b11}),
        .ADB({palette_read_addr, 4'b0000}),
        .WREA(palette_write), .WREB(1'b0),
        .CLKA(write_clk), .CLKB(read_clk),
        .CEA(palette_write), .CEB(1'b1),
        .OCEA(1'b0), .OCEB(1'b0),
        .RESETA(1'b0), .RESETB(1'b0)
    );

    assign rgb555 = palette_do[14:0];
endmodule
