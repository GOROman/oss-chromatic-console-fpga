// Converts the native 256x240 NES PPU stream into the three-hClk-per-pixel
// cadence expected by usbuvcuart_top's RGB-to-YUY2 input stage.
module nes_uvc_native (
    input  wire        clk,
    input  wire        reset,
    input  wire        ppu_ce,
    input  wire [8:0]  cycle,
    input  wire [8:0]  scanline,
    input  wire [5:0]  color,
    output reg         valid,
    output reg  [17:0] data,
    output wire        line_valid,
    output wire        frame_valid
);
    reg [14:0] palette [0:63];
    initial $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/nes_palette.hex", palette);

    reg [17:0] fifo [0:1023];
    reg [9:0] wr_ptr;
    reg [9:0] rd_ptr;
    reg [10:0] fill;
    reg [1:0] phase;
    reg emitting;

    wire capture = ppu_ce && cycle >= 9'd1 && cycle <= 9'd256 &&
                   scanline < 9'd240 && fill < 11'd1024;
    wire pop = emitting && phase == 2;
    wire [14:0] native_color = palette[color];

    always @(posedge clk) begin
        if (reset) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
            fill <= 0;
            phase <= 0;
            emitting <= 0;
            valid <= 0;
            data <= 0;
        end else begin
            if (capture) begin
                // Expand BGR555 to the BGR666 format consumed by UVC.
                fifo[wr_ptr] <= {native_color[14:10], 1'b0,
                                 native_color[9:5], 1'b0,
                                 native_color[4:0], 1'b0};
                wr_ptr <= wr_ptr + 1'b1;
            end

            if (!emitting && fill != 0) begin
                data <= fifo[rd_ptr];
                phase <= 0;
                emitting <= 1;
                valid <= 0;
            end else if (emitting) begin
                valid <= 1;
                if (phase == 2) begin
                    rd_ptr <= rd_ptr + 1'b1;
                    if (fill > 1) begin
                        data <= fifo[rd_ptr + 1'b1];
                        phase <= 0;
                    end else begin
                        emitting <= 0;
                        valid <= 0;
                    end
                end else begin
                    phase <= phase + 1'b1;
                end
            end else begin
                valid <= 0;
            end

            case ({capture, pop})
                2'b10: fill <= fill + 1'b1;
                2'b01: fill <= fill - 1'b1;
                default: fill <= fill;
            endcase
        end
    end

    assign line_valid = cycle <= 9'd256;
    assign frame_valid = scanline >= 9'd241;
endmodule
