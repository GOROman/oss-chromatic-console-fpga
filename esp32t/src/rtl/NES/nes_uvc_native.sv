// Converts the native 256x240 NES PPU stream into the three-hClk-per-pixel
// cadence expected by usbuvcuart_top's RGB-to-YUY2 input stage. All UVC
// timing is generated on the FIFO output side so sync and pixels stay aligned.
module nes_uvc_native (
    input wire clk, input wire reset, input wire ppu_ce,
    input wire [8:0] cycle, input wire [8:0] scanline,
    input wire [5:0] color,
    output reg valid, output reg [17:0] data,
    output reg line_valid, output reg frame_valid
);
    reg [14:0] palette [0:63];
    initial $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/nes_palette.hex", palette);

    reg [17:0] fifo [0:1023];
    reg [9:0] wr_ptr, rd_ptr;
    reg [10:0] fill;
    wire [14:0] native_color = palette[color];
    wire capture = ppu_ce && cycle >= 9'd1 && cycle <= 9'd256 &&
                   scanline < 9'd240 && fill < 11'd1024;
    wire input_frame_start = ppu_ce && cycle == 9'd1 && scanline == 9'd0;

    localparam WAIT_FRAME = 3'd0, FRAME_SYNC = 3'd1,
               PREAMBLE = 3'd2, WAIT_LINE = 3'd3,
               LOAD_PIXEL = 3'd4, SEND_LINE = 3'd5, LINE_GAP = 3'd6;
    reg [2:0] state;
    reg [3:0] preamble_count;
    reg [1:0] phase;
    reg [7:0] out_x, out_y;
    reg frame_armed;
    wire pop = state == SEND_LINE && phase == 2;

    always @(posedge clk) begin
        if (reset) begin
            wr_ptr <= 0; rd_ptr <= 0; fill <= 0;
            state <= WAIT_FRAME; preamble_count <= 0; phase <= 0;
            out_x <= 0; out_y <= 0; frame_armed <= 0;
            valid <= 0; data <= 0; line_valid <= 0; frame_valid <= 0;
        end else begin
            valid <= 0;
            frame_valid <= 0;

            if (capture) begin
                fifo[wr_ptr] <= {native_color[14:10], 1'b0,
                                 native_color[9:5], 1'b0,
                                 native_color[4:0], 1'b0};
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (input_frame_start)
                frame_armed <= 1;

            case ({capture, pop})
                2'b10: fill <= fill + 1'b1;
                2'b01: fill <= fill - 1'b1;
                default: fill <= fill;
            endcase

            case (state)
                WAIT_FRAME: begin
                    line_valid <= 0;
                    if (frame_armed && fill >= 11'd256) begin
                        frame_armed <= 0;
                        state <= FRAME_SYNC;
                    end
                end
                FRAME_SYNC: begin
                    // Rising edge resets the USB packet FIFO before pixels.
                    frame_valid <= 1;
                    preamble_count <= 0;
                    state <= PREAMBLE;
                end
                PREAMBLE: begin
                    line_valid <= 0;
                    if (preamble_count == 4'd9)
                        state <= WAIT_LINE;
                    else
                        preamble_count <= preamble_count + 1'b1;
                end
                WAIT_LINE: begin
                    line_valid <= 0;
                    if (fill >= 11'd256) begin
                        out_x <= 0;
                        phase <= 0;
                        state <= LOAD_PIXEL;
                    end
                end
                LOAD_PIXEL: begin
                    data <= fifo[rd_ptr];
                    line_valid <= 1;
                    phase <= 0;
                    state <= SEND_LINE;
                end
                SEND_LINE: begin
                    line_valid <= 1;
                    valid <= 1;
                    if (phase == 2) begin
                        rd_ptr <= rd_ptr + 1'b1;
                        phase <= 0;
                        if (out_x == 8'd255) begin
                            state <= LINE_GAP;
                        end else begin
                            out_x <= out_x + 1'b1;
                            data <= fifo[rd_ptr + 1'b1];
                        end
                    end else begin
                        phase <= phase + 1'b1;
                    end
                end
                LINE_GAP: begin
                    line_valid <= 0;
                    if (out_y == 8'd239) begin
                        out_y <= 0;
                        state <= WAIT_FRAME;
                    end else begin
                        out_y <= out_y + 1'b1;
                        state <= WAIT_LINE;
                    end
                end
                default: state <= WAIT_FRAME;
            endcase
        end
    end
endmodule
