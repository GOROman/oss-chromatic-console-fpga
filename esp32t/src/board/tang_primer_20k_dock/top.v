// Tang Primer 20K Dock bring-up target.
//
// This is the hardware boundary for the Chromatic RTL port.  The first stage
// deliberately contains only clocks, a 640x480 DVI/HDMI test image, and LEDs.
// Game Boy core, ROM loading, audio and DDR3 are added behind this boundary.

module tang_primer_20k_dock_top (
    input  wire       clk_27mhz,
    input  wire       key_n,
    output wire [3:0] led_n,
    output wire       tmds_clk_p,
    output wire [2:0] tmds_data_p
);
    wire serial_clk;
    wire pixel_clk;
    wire pll_lock;
    wire video_reset = ~key_n | ~pll_lock;

    rPLL u_video_pll (
        .CLKOUT(serial_clk),
        .LOCK(pll_lock),
        .RESET(1'b0),
        .RESET_P(1'b0),
        .CLKIN(clk_27mhz),
        .CLKFB(1'b0),
        .FBDSEL(6'b0),
        .IDSEL(6'b0),
        .ODSEL(6'b0),
        .PSDA(4'b0),
        .DUTYDA(4'b0),
        .FDLY(4'b0)
    );
    defparam u_video_pll.FCLKIN = "27";
    defparam u_video_pll.DYN_IDIV_SEL = "false";
    defparam u_video_pll.IDIV_SEL = 2;
    defparam u_video_pll.DYN_FBDIV_SEL = "false";
    defparam u_video_pll.FBDIV_SEL = 13;
    defparam u_video_pll.DYN_ODIV_SEL = "false";
    defparam u_video_pll.ODIV_SEL = 8;
    defparam u_video_pll.PSDA_SEL = "0000";
    defparam u_video_pll.DYN_DA_EN = "true";
    defparam u_video_pll.DUTYDA_SEL = "1000";
    defparam u_video_pll.CLKFB_SEL = "internal";
    defparam u_video_pll.CLKOUT_BYPASS = "false";
    defparam u_video_pll.CLKOUTD_BYPASS = "false";
    defparam u_video_pll.DEVICE = "GW2A-18C";

    CLKDIV u_pixel_div (
        .RESETN(~video_reset),
        .HCLKIN(serial_clk),
        .CLKOUT(pixel_clk),
        .CALIB(1'b1)
    );
    defparam u_pixel_div.DIV_MODE = "5";
    defparam u_pixel_div.GSREN = "false";

    reg [9:0] h_count;
    reg [9:0] v_count;
    always @(posedge pixel_clk or posedge video_reset) begin
        if (video_reset) begin
            h_count <= 10'd0;
            v_count <= 10'd0;
        end else if (h_count == 10'd799) begin
            h_count <= 10'd0;
            v_count <= (v_count == 10'd524) ? 10'd0 : v_count + 1'b1;
        end else begin
            h_count <= h_count + 1'b1;
        end
    end

    wire active_video = (h_count < 10'd640) && (v_count < 10'd480);
    wire hsync = ~((h_count >= 10'd656) && (h_count < 10'd752));
    wire vsync = ~((v_count >= 10'd490) && (v_count < 10'd492));

    reg [7:0] red;
    reg [7:0] green;
    reg [7:0] blue;
    always @* begin
        red   = 8'h00;
        green = 8'h00;
        blue  = 8'h00;
        if (active_video) begin
            case (h_count[9:7])
                3'd0: begin red = 8'hff; green = 8'hff; blue = 8'hff; end
                3'd1: begin red = 8'hff; green = 8'hff; blue = 8'h00; end
                3'd2: begin red = 8'h00; green = 8'hff; blue = 8'hff; end
                3'd3: begin red = 8'h00; green = 8'hff; blue = 8'h00; end
                3'd4: begin red = 8'hff; green = 8'h00; blue = 8'hff; end
                3'd5: begin red = 8'hff; green = 8'h00; blue = 8'h00; end
                3'd6: begin red = 8'h00; green = 8'h00; blue = 8'hff; end
                default: begin red = 8'h00; green = 8'h00; blue = 8'h00; end
            endcase
        end
    end

    wire [9:0] tmds_blue;
    wire [9:0] tmds_green;
    wire [9:0] tmds_red;
    tmds_encoder u_enc_b (
        .clk(pixel_clk), .reset(video_reset), .de(active_video),
        .control({vsync, hsync}), .data(blue), .symbol(tmds_blue)
    );
    tmds_encoder u_enc_g (
        .clk(pixel_clk), .reset(video_reset), .de(active_video),
        .control(2'b00), .data(green), .symbol(tmds_green)
    );
    tmds_encoder u_enc_r (
        .clk(pixel_clk), .reset(video_reset), .de(active_video),
        .control(2'b00), .data(red), .symbol(tmds_red)
    );

    reg [23:0] heartbeat;
    always @(posedge clk_27mhz or negedge key_n) begin
        if (!key_n)
            heartbeat <= 24'd0;
        else
            heartbeat <= heartbeat + 1'b1;
    end
    assign led_n = ~{pll_lock, active_video, v_count[8], heartbeat[23]};

    tmds_serializer u_ser_b (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_blue), .serial_out(tmds_data_p[0])
    );
    tmds_serializer u_ser_g (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_green), .serial_out(tmds_data_p[1])
    );
    tmds_serializer u_ser_r (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_red), .serial_out(tmds_data_p[2])
    );
    tmds_serializer u_ser_clk (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(10'b0000011111), .serial_out(tmds_clk_p)
    );
endmodule

module tmds_serializer (
    input  wire       pixel_clk,
    input  wire       serial_clk,
    input  wire       reset,
    input  wire [9:0] symbol,
    output wire       serial_out
);
    reg [9:0] symbol_latched;
    always @(posedge pixel_clk)
        symbol_latched <= symbol;

    OSER10 u_oser10 (
        .RESET(reset),
        .PCLK(pixel_clk),
        .FCLK(serial_clk),
        .D0(symbol_latched[0]), .D1(symbol_latched[1]),
        .D2(symbol_latched[2]), .D3(symbol_latched[3]),
        .D4(symbol_latched[4]), .D5(symbol_latched[5]),
        .D6(symbol_latched[6]), .D7(symbol_latched[7]),
        .D8(symbol_latched[8]), .D9(symbol_latched[9]),
        .Q(serial_out)
    );
    defparam u_oser10.GSREN = "false";
    defparam u_oser10.LSREN = "true";
endmodule

module tmds_encoder (
    input  wire       clk,
    input  wire       reset,
    input  wire       de,
    input  wire [1:0] control,
    input  wire [7:0] data,
    output reg  [9:0] symbol
);
    integer i;
    integer data_ones;
    integer qm_ones;
    integer balance;
    integer disparity;
    reg [8:0] qm;

    always @* begin
        data_ones = 0;
        for (i = 0; i < 8; i = i + 1)
            data_ones = data_ones + data[i];

        qm[0] = data[0];
        if ((data_ones > 4) || ((data_ones == 4) && !data[0])) begin
            for (i = 1; i < 8; i = i + 1)
                qm[i] = ~(qm[i-1] ^ data[i]);
            qm[8] = 1'b0;
        end else begin
            for (i = 1; i < 8; i = i + 1)
                qm[i] = qm[i-1] ^ data[i];
            qm[8] = 1'b1;
        end

        qm_ones = 0;
        for (i = 0; i < 8; i = i + 1)
            qm_ones = qm_ones + qm[i];
        balance = (qm_ones * 2) - 8;
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            disparity <= 0;
            symbol <= 10'b1101010100;
        end else if (!de) begin
            disparity <= 0;
            case (control)
                2'b00: symbol <= 10'b1101010100;
                2'b01: symbol <= 10'b0010101011;
                2'b10: symbol <= 10'b0101010100;
                default: symbol <= 10'b1010101011;
            endcase
        end else if ((disparity == 0) || (balance == 0)) begin
            symbol[9] <= ~qm[8];
            symbol[8] <= qm[8];
            symbol[7:0] <= qm[8] ? qm[7:0] : ~qm[7:0];
            disparity <= disparity + (qm[8] ? balance : -balance);
        end else if (((disparity > 0) && (balance > 0)) ||
                     ((disparity < 0) && (balance < 0))) begin
            symbol[9] <= 1'b1;
            symbol[8] <= qm[8];
            symbol[7:0] <= ~qm[7:0];
            disparity <= disparity - balance + (qm[8] ? 2 : 0);
        end else begin
            symbol[9] <= 1'b0;
            symbol[8] <= qm[8];
            symbol[7:0] <= qm[7:0];
            disparity <= disparity + balance - (qm[8] ? 0 : 2);
        end
    end
endmodule
