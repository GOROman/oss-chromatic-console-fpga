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
    input  wire [22:0] display_frequency_hz,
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
    wire [7:0] lcd_x = xcounter[11:2];
    wire [3:0] digit_index = lcd_x / 8'd12;
    wire [3:0] digit_column = (lcd_x % 8'd12) >> 1;
    wire [2:0] digit_row = ycounter[3:1];
    reg [3:0] display_digit;
    reg [4:0] digit_bits;

    always @(*) begin
        case (digit_index)
            4'd0: display_digit = (display_frequency_hz / 23'd1000000) % 10;
            4'd1: display_digit = (display_frequency_hz / 23'd100000) % 10;
            4'd2: display_digit = (display_frequency_hz / 23'd10000) % 10;
            4'd3: display_digit = (display_frequency_hz / 23'd1000) % 10;
            4'd4: display_digit = (display_frequency_hz / 23'd100) % 10;
            4'd5: display_digit = (display_frequency_hz / 23'd10) % 10;
            default: display_digit = display_frequency_hz % 10;
        endcase
        case ({display_digit, digit_row})
            7'h00: digit_bits = 5'b01110; 7'h01: digit_bits = 5'b10001;
            7'h02: digit_bits = 5'b10011; 7'h03: digit_bits = 5'b10101;
            7'h04: digit_bits = 5'b11001; 7'h05: digit_bits = 5'b10001;
            7'h06: digit_bits = 5'b01110;
            7'h08: digit_bits = 5'b00100; 7'h09: digit_bits = 5'b01100;
            7'h0a: digit_bits = 5'b00100; 7'h0b: digit_bits = 5'b00100;
            7'h0c: digit_bits = 5'b00100; 7'h0d: digit_bits = 5'b00100;
            7'h0e: digit_bits = 5'b01110;
            7'h10: digit_bits = 5'b01110; 7'h11: digit_bits = 5'b10001;
            7'h12: digit_bits = 5'b00001; 7'h13: digit_bits = 5'b00010;
            7'h14: digit_bits = 5'b00100; 7'h15: digit_bits = 5'b01000;
            7'h16: digit_bits = 5'b11111;
            7'h18: digit_bits = 5'b11110; 7'h19: digit_bits = 5'b00001;
            7'h1a: digit_bits = 5'b00001; 7'h1b: digit_bits = 5'b01110;
            7'h1c: digit_bits = 5'b00001; 7'h1d: digit_bits = 5'b00001;
            7'h1e: digit_bits = 5'b11110;
            7'h20: digit_bits = 5'b00010; 7'h21: digit_bits = 5'b00110;
            7'h22: digit_bits = 5'b01010; 7'h23: digit_bits = 5'b10010;
            7'h24: digit_bits = 5'b11111; 7'h25: digit_bits = 5'b00010;
            7'h26: digit_bits = 5'b00010;
            7'h28: digit_bits = 5'b11111; 7'h29: digit_bits = 5'b10000;
            7'h2a: digit_bits = 5'b11110; 7'h2b: digit_bits = 5'b00001;
            7'h2c: digit_bits = 5'b00001; 7'h2d: digit_bits = 5'b10001;
            7'h2e: digit_bits = 5'b01110;
            7'h30: digit_bits = 5'b00110; 7'h31: digit_bits = 5'b01000;
            7'h32: digit_bits = 5'b10000; 7'h33: digit_bits = 5'b11110;
            7'h34: digit_bits = 5'b10001; 7'h35: digit_bits = 5'b10001;
            7'h36: digit_bits = 5'b01110;
            7'h38: digit_bits = 5'b11111; 7'h39: digit_bits = 5'b00001;
            7'h3a: digit_bits = 5'b00010; 7'h3b: digit_bits = 5'b00100;
            7'h3c: digit_bits = 5'b01000; 7'h3d: digit_bits = 5'b01000;
            7'h3e: digit_bits = 5'b01000;
            7'h40: digit_bits = 5'b01110; 7'h41: digit_bits = 5'b10001;
            7'h42: digit_bits = 5'b10001; 7'h43: digit_bits = 5'b01110;
            7'h44: digit_bits = 5'b10001; 7'h45: digit_bits = 5'b10001;
            7'h46: digit_bits = 5'b01110;
            7'h48: digit_bits = 5'b01110; 7'h49: digit_bits = 5'b10001;
            7'h4a: digit_bits = 5'b10001; 7'h4b: digit_bits = 5'b01111;
            7'h4c: digit_bits = 5'b00001; 7'h4d: digit_bits = 5'b00010;
            7'h4e: digit_bits = 5'b11100;
            default: digit_bits = 5'b00000;
        endcase
    end
    wire frequency_overlay = ycounter < 8'd16 && lcd_x < 8'd84;
    wire frequency_pixel = frequency_overlay && ycounter < 8'd14 &&
                           digit_index < 4'd7 && digit_column < 4'd5 &&
                           digit_bits[4-digit_column];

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
                out_pixel <= frequency_overlay ?
                             (frequency_pixel ? 15'h7fff : 15'h0000) :
                             fifo[rd_ptr];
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
