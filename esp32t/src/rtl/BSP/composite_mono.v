// Native 256x240 NTSC color composite generator fed from the verified UVC
// stream. Two line buffers decouple UVC burst timing from composite timing.
// Pin 5 emits a high-rate delta-sigma stream through a 240-ohm resistor.
module composite_mono (
    input              clk,
    input              dac_clk,
    input              reset_n,
    input              uvc_valid,
    input      [17:0]  uvc_data,
    input              uvc_line_valid,
    input              uvc_frame_valid,
    input              freq_down,
    input              freq_up,
    input              freq_coarse_down,
    input              freq_coarse_up,
    input              freq_reset,
    output reg [22:0]  frequency_hz,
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
    reg [31:0] fast_color_phase;
    reg [31:0] color_increment;
    reg        freq_down_d;
    reg        freq_up_d;
    reg        freq_coarse_down_d;
    reg        freq_coarse_up_d;
    reg [22:0] freq_repeat_count;
    reg        freq_repeat_active;

    localparam [31:0] COLOR_INCREMENT_DEFAULT = 32'h37252e33;
    localparam [31:0] COLOR_INCREMENT_STEP    = 32'h00004000;
    localparam [31:0] COLOR_INCREMENT_COARSE  = 32'h0003e800;
    localparam [22:0] COLOR_FREQUENCY_DEFAULT = 23'd3579545;
    localparam [22:0] COLOR_FREQUENCY_STEP    = 23'd64;
    localparam [22:0] COLOR_FREQUENCY_COARSE  = 23'd1000;
    localparam [22:0] REPEAT_DELAY_TICKS      = 23'd5032199;
    localparam [22:0] REPEAT_RATE_TICKS       = 23'd838699;
    wire [2:0] freq_key_count = {2'b00, freq_down} +
                                {2'b00, freq_up} +
                                {2'b00, freq_coarse_down} +
                                {2'b00, freq_coarse_up};

    wire in_hsync = h_count < H_SYNC_END;
    wire in_vsync = v_count >= V_SYNC_BEG && v_count < V_SYNC_END;
    wire in_active = v_count < 9'd240 &&
                     h_count >= H_ACTIVE_BEG && h_count < H_ACTIVE_END;
    wire [9:0] active_x = h_count - H_ACTIVE_BEG;
    wire [7:0] source_x = active_x / 3;
    wire [8:0] buffered_rgb = display_bank ? line1[source_x] : line0[source_x];

    // Composite-only SMPTE-style bars for physical color decoder bring-up.
    // UVC and the built-in LCD remain connected to the normal game stream.
    function [8:0] color_bar;
        input [2:0] bar;
        begin
            case (bar)
                3'd0: color_bar = 9'b111_111_111; // white
                3'd1: color_bar = 9'b111_111_000; // yellow
                3'd2: color_bar = 9'b000_111_111; // cyan
                3'd3: color_bar = 9'b000_111_000; // green
                3'd4: color_bar = 9'b111_000_111; // magenta
                3'd5: color_bar = 9'b111_000_000; // red
                3'd6: color_bar = 9'b000_000_111; // blue
                default: color_bar = 9'b000_000_000; // black
            endcase
        end
    endfunction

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
    // Deliberately strong during color-lock bring-up; reduce after the
    // receiver reliably exits its monochrome color-killer mode.
    wire signed [8:0] burst_sum = 9'sd64 - (sub_cos * 5'sd8);
    wire [7:0] burst_target = burst_sum[7:0];
    wire [7:0] video_target =
        in_active ? active_target : (in_burst ? burst_target : 8'd64);
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            h_count      <= 11'd0;
            v_count      <= 9'd0;
            display_bank <= 1'b0;
            read_rgb     <= 9'd0;
            color_phase  <= 32'd0;
            color_increment <= COLOR_INCREMENT_DEFAULT;
            frequency_hz <= COLOR_FREQUENCY_DEFAULT;
            freq_down_d  <= 1'b0;
            freq_up_d    <= 1'b0;
            freq_coarse_down_d <= 1'b0;
            freq_coarse_up_d   <= 1'b0;
            freq_repeat_count  <= 23'd0;
            freq_repeat_active <= 1'b0;
        end else begin
            freq_down_d <= freq_down;
            freq_up_d   <= freq_up;
            freq_coarse_down_d <= freq_coarse_down;
            freq_coarse_up_d   <= freq_coarse_up;
            if (freq_reset) begin
                color_increment <= COLOR_INCREMENT_DEFAULT;
                frequency_hz <= COLOR_FREQUENCY_DEFAULT;
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end else if (freq_down && !freq_down_d) begin
                color_increment <= color_increment - COLOR_INCREMENT_STEP;
                frequency_hz <= frequency_hz - COLOR_FREQUENCY_STEP;
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end else if (freq_up && !freq_up_d) begin
                color_increment <= color_increment + COLOR_INCREMENT_STEP;
                frequency_hz <= frequency_hz + COLOR_FREQUENCY_STEP;
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end else if (freq_coarse_down && !freq_coarse_down_d) begin
                color_increment <= color_increment - COLOR_INCREMENT_COARSE;
                frequency_hz <= frequency_hz - COLOR_FREQUENCY_COARSE;
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end else if (freq_coarse_up && !freq_coarse_up_d) begin
                color_increment <= color_increment + COLOR_INCREMENT_COARSE;
                frequency_hz <= frequency_hz + COLOR_FREQUENCY_COARSE;
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end else if (freq_key_count == 3'd1) begin
                if ((!freq_repeat_active &&
                     freq_repeat_count == REPEAT_DELAY_TICKS) ||
                    (freq_repeat_active &&
                     freq_repeat_count == REPEAT_RATE_TICKS)) begin
                    freq_repeat_count <= 23'd0;
                    freq_repeat_active <= 1'b1;
                    if (freq_down) begin
                        color_increment <= color_increment - COLOR_INCREMENT_STEP;
                        frequency_hz <= frequency_hz - COLOR_FREQUENCY_STEP;
                    end else if (freq_up) begin
                        color_increment <= color_increment + COLOR_INCREMENT_STEP;
                        frequency_hz <= frequency_hz + COLOR_FREQUENCY_STEP;
                    end else if (freq_coarse_down) begin
                        color_increment <= color_increment - COLOR_INCREMENT_COARSE;
                        frequency_hz <= frequency_hz - COLOR_FREQUENCY_COARSE;
                    end else begin
                        color_increment <= color_increment + COLOR_INCREMENT_COARSE;
                        frequency_hz <= frequency_hz + COLOR_FREQUENCY_COARSE;
                    end
                end else begin
                    freq_repeat_count <= freq_repeat_count + 1'b1;
                end
            end else begin
                freq_repeat_count <= 23'd0;
                freq_repeat_active <= 1'b0;
            end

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

            // 3.579545 MHz / 16.774000 MHz * 2^32, using the measured hClk.
            // Re-anchor the
            // subcarrier to alternating 0/180-degree line phases, matching
            // NTSC's 227.5 color cycles per scanline despite integer clocks.
            if (uvc_frame_valid && !frame_valid_d)
                color_phase <= 32'd0;
            else if (h_count == H_TOTAL - 1)
                color_phase <= v_count[0] ? 32'd0 : 32'h80000000;
            else
                color_phase <= color_phase + color_increment;

            if (in_active)
                read_rgb <= color_bar(source_x[7:5]);
            else
                read_rgb <= 9'd0;

        end
    end

    // Generate chroma as well as the one-bit DAC at 8x the video clock. This
    // raises subcarrier resolution from 4.7 to about 37.5 samples per cycle.
    wire signed [4:0] fast_sub_sin = sin16(fast_color_phase[31:28]);
    wire signed [4:0] fast_sub_cos =
        sin16(fast_color_phase[31:28] + 4'd4);
    wire signed [14:0] fast_chroma_mix =
        (active_i_raw * fast_sub_cos) + (active_q_raw * fast_sub_sin);
    wire signed [9:0] fast_chroma_level = fast_chroma_mix >>> 4;
    wire signed [10:0] fast_active_sum =
        11'sd64 + $signed({4'b0000, active_y_raw}) +
        $signed({6'b000000, active_y_raw[6:2]}) + fast_chroma_level;
    wire [7:0] fast_active_target =
        fast_active_sum < 11'sd16 ? 8'd16 :
        fast_active_sum > 11'sd240 ? 8'd240 : fast_active_sum[7:0];
    wire [7:0] fast_dac_target =
        (in_hsync || in_vsync) ? 8'd0 :
        (in_active ? fast_active_target : 8'd64);
    wire [8:0] fast_sigma_sum = {1'b0, sigma_acc[7:0]} +
                                {1'b0, fast_dac_target};
    wire [31:0] fast_color_increment = color_increment >> 3;
    wire frequency_adjusting = freq_down || freq_up ||
                               freq_coarse_down || freq_coarse_up;
    always @(posedge dac_clk or negedge reset_n) begin
        if (!reset_n) begin
            sigma_acc   <= 9'd0;
            fast_color_phase <= 32'd0;
            level_black <= 1'b0;
            level_white <= 1'b0;
        end else begin
            fast_color_phase <= fast_color_phase + fast_color_increment;
            sigma_acc   <= fast_sigma_sum;
            level_black <= 1'b0;
            // While tuning, expose a continuous carrier so a frequency
            // counter can resolve fine steps; release restores composite.
            level_white <= frequency_adjusting ? ~fast_sub_cos[4] :
                           (in_burst ? ~fast_sub_cos[4] : fast_sigma_sum[8]);
        end
    end
endmodule
