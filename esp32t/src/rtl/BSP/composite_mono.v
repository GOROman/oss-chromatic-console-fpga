// Native 256x240 NTSC color composite generator fed from the verified UVC
// stream. Two line buffers decouple UVC burst timing from composite timing.
// Pin 5 emits a high-rate delta-sigma stream through a 240-ohm resistor.
module composite_mono (
    input              clk,
    input              reset_n,
    input              uvc_valid,
    input      [17:0]  uvc_data,
    input              uvc_line_valid,
    input              uvc_frame_valid,
    output reg         level_black,
    output reg         level_white
);

    localparam integer H_TOTAL      = 1066;
    localparam integer H_SYNC_END   = 79;
    localparam integer H_ACTIVE_BEG = 160;
    localparam integer H_ACTIVE_END = H_ACTIVE_BEG + 768;
    localparam integer V_TOTAL      = 262;
    localparam integer V_SYNC_BEG   = 241;
    localparam integer V_SYNC_END   = 244;

    reg [8:0] line0 [0:255];
    reg [8:0] line1 [0:255];
    reg       capture_bank;
    reg       ready_bank;
    reg       display_bank;
    reg [7:0] capture_x;
    reg [7:0] capture_y;
    reg [7:0] ready_y;
    reg [1:0] capture_phase;
    reg       line_valid_d;
    reg       frame_valid_d;

    wire [5:0] capture_r = uvc_data[17:12];
    wire [5:0] capture_g = uvc_data[11:6];
    wire [5:0] capture_b = uvc_data[5:0];
    wire [8:0] capture_rgb333 = {
        capture_r[5:3], capture_g[5:3], capture_b[5:3]
    };

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            capture_bank  <= 1'b0;
            ready_bank    <= 1'b0;
            capture_x     <= 8'd0;
            capture_y     <= 8'd0;
            ready_y       <= 8'hff;
            capture_phase <= 2'd0;
            line_valid_d  <= 1'b0;
            frame_valid_d <= 1'b0;
        end else begin
            line_valid_d  <= uvc_line_valid;
            frame_valid_d <= uvc_frame_valid;

            if (uvc_frame_valid && !frame_valid_d) begin
                capture_bank  <= 1'b0;
                capture_x     <= 8'd0;
                capture_y     <= 8'd0;
                ready_y       <= 8'hff;
                capture_phase <= 2'd0;
            end

            if (uvc_line_valid && !line_valid_d) begin
                capture_x     <= 8'd0;
                capture_phase <= 2'd0;
            end

            if (uvc_valid && uvc_line_valid) begin
                if (capture_phase == 2'd0) begin
                    if (capture_bank)
                        line1[capture_x] <= capture_rgb333;
                    else
                        line0[capture_x] <= capture_rgb333;
                end

                if (capture_phase == 2'd2) begin
                    capture_phase <= 2'd0;
                    if (capture_x != 8'hff)
                        capture_x <= capture_x + 1'b1;
                end else begin
                    capture_phase <= capture_phase + 1'b1;
                end
            end

            if (!uvc_line_valid && line_valid_d) begin
                ready_bank   <= capture_bank;
                ready_y      <= capture_y;
                capture_bank <= ~capture_bank;
                if (capture_y != 8'd239)
                    capture_y <= capture_y + 1'b1;
            end
        end
    end

    reg [10:0] h_count;
    reg [8:0]  v_count;
    reg [8:0]  read_rgb;
    reg [8:0]  sigma_acc;
    reg [31:0] color_phase;

    wire in_hsync = h_count < H_SYNC_END;
    wire in_vsync = v_count >= V_SYNC_BEG && v_count < V_SYNC_END;
    wire in_active = v_count < 9'd240 &&
                     h_count >= H_ACTIVE_BEG && h_count < H_ACTIVE_END;
    wire [9:0] active_x = h_count - H_ACTIVE_BEG;
    wire [7:0] source_x = active_x / 3;
    wire [8:0] buffered_rgb = display_bank ? line1[source_x] : line0[source_x];

    // 16-step sine is sufficient at 16.777 MHz (4.69 samples/subcarrier).
    function signed [4:0] sin16;
        input [3:0] phase;
        begin
            case (phase)
                4'h0: sin16 =  5'sd0;
                4'h1: sin16 =  5'sd3;
                4'h2: sin16 =  5'sd5;
                4'h3: sin16 =  5'sd7;
                4'h4: sin16 =  5'sd7;
                4'h5: sin16 =  5'sd7;
                4'h6: sin16 =  5'sd5;
                4'h7: sin16 =  5'sd3;
                4'h8: sin16 =  5'sd0;
                4'h9: sin16 = -5'sd3;
                4'ha: sin16 = -5'sd5;
                4'hb: sin16 = -5'sd7;
                4'hc: sin16 = -5'sd7;
                4'hd: sin16 = -5'sd7;
                4'he: sin16 = -5'sd5;
                default: sin16 = -5'sd3;
            endcase
        end
    endfunction

    wire signed [4:0] sub_sin = sin16(color_phase[31:28]);
    wire signed [4:0] sub_cos = sin16(color_phase[31:28] + 4'd4);
    wire [2:0] active_r = read_rgb[8:6];
    wire [2:0] active_g = read_rgb[5:3];
    wire [2:0] active_b = read_rgb[2:0];
    wire [6:0] active_y_raw =
        (active_r * 4'd5) + (active_g * 4'd9) + (active_b * 3'd2);
    wire signed [7:0] active_i_raw =
        ($signed({1'b0, active_r}) * 8'sd10) -
        ($signed({1'b0, active_g}) * 8'sd5) -
        ($signed({1'b0, active_b}) * 8'sd5);
    wire signed [7:0] active_q_raw =
        ($signed({1'b0, active_r}) * 8'sd3) -
        ($signed({1'b0, active_g}) * 8'sd8) +
        ($signed({1'b0, active_b}) * 8'sd5);
    wire signed [14:0] chroma_mix =
        (active_i_raw * sub_cos) + (active_q_raw * sub_sin);
    // Full-saturation chroma is about 1.5x the burst peak, matching the
    // nominal NTSC relationship while retaining headroom for luma.
    wire signed [9:0] chroma_level = chroma_mix >>> 4;
    wire signed [10:0] active_sum =
        11'sd64 + $signed({4'b0000, active_y_raw}) +
        $signed({6'b000000, active_y_raw[6:2]}) + chroma_level;
    wire [7:0] active_target =
        active_sum < 11'sd16 ? 8'd16 :
        active_sum > 11'sd240 ? 8'd240 : active_sum[7:0];

    wire in_burst = !in_vsync && h_count >= 11'd96 && h_count < 11'd138;
    // SMPTE 170M defines burst as the 180-degree inversion of the
    // reference subcarrier used by the I/Q modulation equations.
    wire signed [8:0] burst_sum = 9'sd64 - (sub_cos * 4'sd4);
    wire [7:0] burst_target = burst_sum[7:0];
    wire [7:0] video_target =
        in_active ? active_target : (in_burst ? burst_target : 8'd64);
    wire [8:0] sigma_sum = {1'b0, sigma_acc[7:0]} +
                           {1'b0, video_target};

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            h_count      <= 11'd0;
            v_count      <= 9'd0;
            display_bank <= 1'b0;
            read_rgb     <= 9'd0;
            sigma_acc    <= 9'd0;
            color_phase  <= 32'd0;
            level_black  <= 1'b0;
            level_white  <= 1'b0;
        end else begin
            // Start the composite frame one line before active video. The UVC
            // preamble plus first-line burst completes during this lead line.
            if (uvc_frame_valid && !frame_valid_d) begin
                h_count <= 11'd0;
                v_count <= V_TOTAL - 1;
            end else if (h_count == H_TOTAL - 1) begin
                h_count <= 11'd0;
                if (v_count == V_TOTAL - 1)
                    v_count <= 9'd0;
                else
                    v_count <= v_count + 1'b1;
            end else begin
                h_count <= h_count + 1'b1;
            end

            if (h_count == 11'd0 && ready_y == v_count[7:0])
                display_bank <= ready_bank;

            // 3.579545 MHz / 16.777160 MHz * 2^32. Re-anchor the
            // subcarrier to alternating 0/180-degree line phases, matching
            // NTSC's 227.5 color cycles per scanline despite integer clocks.
            if (uvc_frame_valid && !frame_valid_d)
                color_phase <= 32'd0;
            else if (h_count == H_TOTAL - 1)
                color_phase <= v_count[0] ? 32'd0 : 32'h80000000;
            else
                color_phase <= color_phase + 32'h369ea4f3;

            if (in_active)
                read_rgb <= buffered_rgb;
            else
                read_rgb <= 9'd0;

            level_black <= 1'b0;
            if (in_hsync || in_vsync) begin
                sigma_acc   <= 9'd0;
                level_white <= 1'b0;
            end else begin
                sigma_acc   <= sigma_sum;
                level_white <= sigma_sum[8];
            end
        end
    end
endmodule
