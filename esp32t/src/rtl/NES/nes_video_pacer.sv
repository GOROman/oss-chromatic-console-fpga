// Buffers the cropped 160x144 NES stream and emits it with the timing used by
// Chromatic's original Game Boy video path.  Each output frame is re-armed by
// the NES vblank edge so producer/consumer phase cannot drift over time.
module nes_video_pacer (
    input  wire        clk,
    input  wire        reset,
    input  wire        in_valid,
    input  wire [14:0] in_pixel,
    input  wire        in_vsync,
    input  wire        lcd_on_in,
    output reg         out_valid,
    output reg  [14:0] out_pixel,
    output wire [1:0]  out_mode,
    output wire        out_vsync,
    output wire        out_lcd_on
);
    localparam FIFO_BITS = 12;
    localparam FIFO_DEPTH = 1 << FIFO_BITS;

    reg [14:0] fifo [0:FIFO_DEPTH-1];
    reg [FIFO_BITS-1:0] wr_ptr;
    reg [FIFO_BITS-1:0] rd_ptr;
    reg [FIFO_BITS:0] fill;
    reg [11:0] xcounter;
    reg [7:0]  ycounter;
    reg [1:0]  state;
    reg        armed;
    reg        in_vsync_r;
    localparam WAIT_FRAME = 2'd0;
    localparam SEND_VSYNC = 2'd1;
    localparam SEND_LINES = 2'd2;

    wire pixel_slot = state == SEND_LINES &&
                      xcounter >= 12'd1 && xcounter <= 12'd640 &&
                      xcounter[1:0] == 2'b11;
    wire fifo_write = in_valid && fill < FIFO_DEPTH;
    wire fifo_read = pixel_slot && fill != 0;
    wire input_frame_start = in_vsync_r && !in_vsync;

    always @(posedge clk) begin
        if (reset) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
            fill <= 0;
            xcounter <= 0;
            ycounter <= 0;
            state <= WAIT_FRAME;
            armed <= 0;
            in_vsync_r <= 0;
            out_valid <= 0;
            out_pixel <= 0;
        end else begin
            in_vsync_r <= in_vsync;
            out_valid <= fifo_read;
            if (input_frame_start) begin
                // Discard the previous frame's residue and establish an exact
                // producer-frame boundary before collecting the next frame.
                wr_ptr <= 0;
                rd_ptr <= 0;
                fill <= 0;
                armed <= 1;
            end else if (fifo_write) begin
                fifo[wr_ptr] <= in_pixel;
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (!input_frame_start && fifo_read) begin
                out_pixel <= fifo[rd_ptr];
                rd_ptr <= rd_ptr + 1'b1;
            end
            if (!input_frame_start)
                case ({fifo_write, fifo_read})
                    2'b10: fill <= fill + 1'b1;
                    2'b01: fill <= fill - 1'b1;
                    default: fill <= fill;
                endcase

            if (state == WAIT_FRAME) begin
                out_valid <= 0;
                if (xcounter == 12'd1823)
                    xcounter <= 0;
                else
                    xcounter <= xcounter + 1'b1;
                if (armed && fill >= 13'd320) begin
                    state <= SEND_VSYNC;
                    armed <= 0;
                    xcounter <= 0;
                    ycounter <= 0;
                end
            end else if (state == SEND_VSYNC) begin
                if (xcounter == 12'd1823) begin
                    state <= SEND_LINES;
                    xcounter <= 0;
                    ycounter <= 0;
                end else begin
                    xcounter <= xcounter + 1'b1;
                end
            end else begin
                if (xcounter == 12'd1823) begin
                    xcounter <= 0;
                    if (ycounter == 8'd143) begin
                        state <= WAIT_FRAME;
                        ycounter <= 0;
                    end else begin
                        ycounter <= ycounter + 1'b1;
                    end
                end else begin
                    xcounter <= xcounter + 1'b1;
                end
            end
        end
    end

    assign out_mode = {xcounter < 12'd1006, 1'b0};
    assign out_vsync = state == SEND_VSYNC;
    assign out_lcd_on = lcd_on_in;
endmodule
