// Crops the NES 256x240 picture to 240x216 and scales it by 2/3 to the
// Chromatic LCD's native 160x144 stream. No framebuffer is required.

module nes_video_adapter (
    input  wire        clk,
    input  wire        reset,
    input  wire        ppu_ce,
    input  wire [8:0]  cycle,
    input  wire [8:0]  scanline,
    input  wire [5:0]  color,
    output reg         pixel_valid,
    output reg  [14:0] pixel_data,
    output wire [1:0]  lcd_mode,
    output wire        lcd_vsync
);
    reg [14:0] palette [0:63];
    initial $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/nes_palette.hex", palette);

    wire visible_x = cycle >= 9'd9 && cycle <= 9'd248;
    wire visible_y = scanline >= 9'd12 && scanline <= 9'd227;
    wire keep_x = ((cycle - 9'd9) % 3) != 2;
    wire keep_y = ((scanline - 9'd12) % 3) != 2;

    always @(posedge clk) begin
        if (reset) begin
            pixel_valid <= 1'b0;
            pixel_data  <= 15'd0;
        end else begin
            pixel_valid <= ppu_ce && visible_x && visible_y && keep_x && keep_y;
            if (ppu_ce && visible_x && visible_y && keep_x && keep_y)
                // Palette data already uses Chromatic's BGR555 ordering:
                // blue[14:10], green[9:5], red[4:0].
                pixel_data <= palette[color];
        end
    end

    // The existing Chromatic video path commits a line on the falling edge of
    // mode bit 1, so keep it high through the last emitted pixel.
    assign lcd_mode  = {(cycle <= 9'd248), 1'b0};
    assign lcd_vsync = (scanline >= 9'd241);
endmodule
