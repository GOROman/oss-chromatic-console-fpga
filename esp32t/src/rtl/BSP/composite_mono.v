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
    input              carrier_test,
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

    // The native UVC stream follows usbuvcuart_top's BGR666 convention.
    wire [5:0] capture_b = uvc_data[17:12];
    wire [5:0] capture_g = uvc_data[11:6];
    wire [5:0] capture_r = uvc_data[5:0];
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
    reg [31:0] fast_color_phase;
    reg [31:0] color_increment;
    reg        freq_down_d;
    reg        freq_up_d;
    reg        freq_coarse_down_d;
    reg        freq_coarse_up_d;
    reg [22:0] freq_repeat_count;
    reg        freq_repeat_active;
    reg        line_phase_toggle;
    reg        frame_phase_toggle;
    reg        line_phase_anchor;

    // Empirically color-locking subcarrier frequency on the target display.
    localparam [31:0] COLOR_INCREMENT_DEFAULT = 32'h369fd76a;
    localparam [31:0] COLOR_INCREMENT_STEP    = 32'h00000a00;
    localparam [31:0] COLOR_INCREMENT_COARSE  = 32'h0003e800;
    localparam [22:0] COLOR_FREQUENCY_DEFAULT = 23'd3579863;
    localparam [22:0] COLOR_FREQUENCY_STEP    = 23'd10;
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

    // Composite-only color bars, reversed to match the mirrored display path.
    // UVC and the built-in LCD remain connected to the normal game stream.
    function [8:0] color_bar;
        input [2:0] bar;
        begin
            case (bar)
                3'd0: color_bar = 9'b000_000_000; // black
                3'd1: color_bar = 9'b000_000_111; // blue
                3'd2: color_bar = 9'b111_000_000; // red
                3'd3: color_bar = 9'b111_000_111; // magenta
                3'd4: color_bar = 9'b000_111_000; // green
                3'd5: color_bar = 9'b000_111_111; // cyan
                3'd6: color_bar = 9'b111_111_000; // yellow
                default: color_bar = 9'b111_111_111; // white
            endcase
        end
    endfunction

    // Gamma-shaped luma: preserve black/white endpoints while lifting midtones.
    function [7:0] gamma_y;
        input [6:0] y;
        begin
            case (y)
                7'd0: gamma_y = 8'd0;
                7'd1: gamma_y = 8'd6;
                7'd2: gamma_y = 8'd10;
                7'd3: gamma_y = 8'd13;
                7'd4: gamma_y = 8'd16;
                7'd5: gamma_y = 8'd19;
                7'd6: gamma_y = 8'd22;
                7'd7: gamma_y = 8'd24;
                7'd8: gamma_y = 8'd27;
                7'd9: gamma_y = 8'd29;
                7'd10: gamma_y = 8'd32;
                7'd11: gamma_y = 8'd34;
                7'd12: gamma_y = 8'd37;
                7'd13: gamma_y = 8'd39;
                7'd14: gamma_y = 8'd41;
                7'd15: gamma_y = 8'd43;
                7'd16: gamma_y = 8'd45;
                7'd17: gamma_y = 8'd47;
                7'd18: gamma_y = 8'd49;
                7'd19: gamma_y = 8'd52;
                7'd20: gamma_y = 8'd54;
                7'd21: gamma_y = 8'd56;
                7'd22: gamma_y = 8'd58;
                7'd23: gamma_y = 8'd59;
                7'd24: gamma_y = 8'd61;
                7'd25: gamma_y = 8'd63;
                7'd26: gamma_y = 8'd65;
                7'd27: gamma_y = 8'd67;
                7'd28: gamma_y = 8'd69;
                7'd29: gamma_y = 8'd71;
                7'd30: gamma_y = 8'd73;
                7'd31: gamma_y = 8'd74;
                7'd32: gamma_y = 8'd76;
                7'd33: gamma_y = 8'd78;
                7'd34: gamma_y = 8'd80;
                7'd35: gamma_y = 8'd82;
                7'd36: gamma_y = 8'd83;
                7'd37: gamma_y = 8'd85;
                7'd38: gamma_y = 8'd87;
                7'd39: gamma_y = 8'd88;
                7'd40: gamma_y = 8'd90;
                7'd41: gamma_y = 8'd92;
                7'd42: gamma_y = 8'd93;
                7'd43: gamma_y = 8'd95;
                7'd44: gamma_y = 8'd97;
                7'd45: gamma_y = 8'd98;
                7'd46: gamma_y = 8'd100;
                7'd47: gamma_y = 8'd102;
                7'd48: gamma_y = 8'd103;
                7'd49: gamma_y = 8'd105;
                7'd50: gamma_y = 8'd106;
                7'd51: gamma_y = 8'd108;
                7'd52: gamma_y = 8'd110;
                7'd53: gamma_y = 8'd111;
                7'd54: gamma_y = 8'd113;
                7'd55: gamma_y = 8'd114;
                7'd56: gamma_y = 8'd116;
                7'd57: gamma_y = 8'd117;
                7'd58: gamma_y = 8'd119;
                7'd59: gamma_y = 8'd121;
                7'd60: gamma_y = 8'd122;
                7'd61: gamma_y = 8'd124;
                7'd62: gamma_y = 8'd125;
                7'd63: gamma_y = 8'd127;
                7'd64: gamma_y = 8'd128;
                7'd65: gamma_y = 8'd130;
                7'd66: gamma_y = 8'd131;
                7'd67: gamma_y = 8'd133;
                7'd68: gamma_y = 8'd134;
                7'd69: gamma_y = 8'd136;
                7'd70: gamma_y = 8'd137;
                7'd71: gamma_y = 8'd139;
                7'd72: gamma_y = 8'd140;
                7'd73: gamma_y = 8'd141;
                7'd74: gamma_y = 8'd143;
                7'd75: gamma_y = 8'd144;
                7'd76: gamma_y = 8'd146;
                7'd77: gamma_y = 8'd147;
                7'd78: gamma_y = 8'd149;
                7'd79: gamma_y = 8'd150;
                7'd80: gamma_y = 8'd152;
                7'd81: gamma_y = 8'd153;
                7'd82: gamma_y = 8'd154;
                7'd83: gamma_y = 8'd156;
                7'd84: gamma_y = 8'd157;
                7'd85: gamma_y = 8'd159;
                7'd86: gamma_y = 8'd160;
                7'd87: gamma_y = 8'd161;
                7'd88: gamma_y = 8'd163;
                7'd89: gamma_y = 8'd164;
                7'd90: gamma_y = 8'd166;
                7'd91: gamma_y = 8'd167;
                7'd92: gamma_y = 8'd168;
                7'd93: gamma_y = 8'd170;
                7'd94: gamma_y = 8'd171;
                7'd95: gamma_y = 8'd172;
                7'd96: gamma_y = 8'd174;
                7'd97: gamma_y = 8'd175;
                7'd98: gamma_y = 8'd176;
                7'd99: gamma_y = 8'd178;
                7'd100: gamma_y = 8'd179;
                7'd101: gamma_y = 8'd180;
                7'd102: gamma_y = 8'd182;
                7'd103: gamma_y = 8'd183;
                7'd104: gamma_y = 8'd184;
                7'd105: gamma_y = 8'd186;
                7'd106: gamma_y = 8'd187;
                7'd107: gamma_y = 8'd188;
                7'd108: gamma_y = 8'd190;
                7'd109: gamma_y = 8'd191;
                7'd110: gamma_y = 8'd192;
                7'd111: gamma_y = 8'd194;
                7'd112: gamma_y = 8'd195;
                default: gamma_y = 8'd195;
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
    wire in_burst = !in_vsync && h_count >= 11'd96 && h_count < 11'd138;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            h_count      <= 11'd0;
            v_count      <= 9'd0;
            display_bank <= 1'b0;
            read_rgb     <= 9'd0;
            color_increment <= COLOR_INCREMENT_DEFAULT;
            frequency_hz <= COLOR_FREQUENCY_DEFAULT;
            freq_down_d  <= 1'b0;
            freq_up_d    <= 1'b0;
            freq_coarse_down_d <= 1'b0;
            freq_coarse_up_d   <= 1'b0;
            freq_repeat_count  <= 23'd0;
            freq_repeat_active <= 1'b0;
            line_phase_toggle  <= 1'b0;
            frame_phase_toggle <= 1'b0;
            line_phase_anchor  <= 1'b0;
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
                frame_phase_toggle <= ~frame_phase_toggle;
            end else if (h_count == H_TOTAL - 1) begin
                h_count <= 11'd0;
                line_phase_toggle <= ~line_phase_toggle;
                line_phase_anchor <= v_count[0];
                if (v_count == V_TOTAL - 1)
                    v_count <= 9'd0;
                else
                    v_count <= v_count + 1'b1;
            end else begin
                h_count <= h_count + 1'b1;
            end

            if (h_count == 11'd0 && ready_y == v_count[7:0])
                display_bank <= ready_bank;

            if (in_active)
                read_rgb <= buffered_rgb;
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
        11'sd60 + $signed({3'b000, gamma_y(active_y_raw)}) +
        fast_chroma_level;
    wire signed [7:0] fast_sub_cos_ext =
        {{3{fast_sub_cos[4]}}, fast_sub_cos};
    wire signed [9:0] fast_burst_sum =
        10'sd60 + ($signed(fast_sub_cos_ext) <<< 1) +
        ($signed(fast_sub_cos_ext) >>> 1);
    wire [7:0] fast_burst_target =
        fast_burst_sum < 10'sd0 ? 8'd0 :
        fast_burst_sum > 10'sd255 ? 8'd255 : fast_burst_sum[7:0];
    wire [7:0] fast_active_target =
        fast_active_sum < 11'sd16 ? 8'd16 :
        fast_active_sum > 11'sd255 ? 8'd255 : fast_active_sum[7:0];
    wire [7:0] fast_dac_target =
        (in_hsync || in_vsync) ? 8'd0 :
        (in_burst ? fast_burst_target :
        (in_active ? fast_active_target : 8'd60));
    wire [8:0] fast_sigma_sum = {1'b0, sigma_acc[7:0]} +
                                {1'b0, fast_dac_target};
    wire [31:0] fast_color_increment = color_increment >> 3;
    // Toggle synchronizers cross the line/frame phase markers from clk to
    // dac_clk without dropping an edge, then an edge is detected locally.
    reg line_phase_sync_1;
    reg line_phase_sync_2;
    reg line_phase_sync_d;
    reg frame_phase_sync_1;
    reg frame_phase_sync_2;
    reg frame_phase_sync_d;
    reg line_anchor_sync_1;
    reg line_anchor_sync_2;
    always @(posedge dac_clk or negedge reset_n) begin
        if (!reset_n) begin
            sigma_acc   <= 9'd0;
            fast_color_phase <= 32'd0;
            line_phase_sync_1 <= 1'b0;
            line_phase_sync_2 <= 1'b0;
            line_phase_sync_d <= 1'b0;
            frame_phase_sync_1 <= 1'b0;
            frame_phase_sync_2 <= 1'b0;
            frame_phase_sync_d <= 1'b0;
            line_anchor_sync_1 <= 1'b0;
            line_anchor_sync_2 <= 1'b0;
            level_black <= 1'b0;
            level_white <= 1'b0;
        end else begin
            line_phase_sync_1 <= line_phase_toggle;
            line_phase_sync_2 <= line_phase_sync_1;
            line_phase_sync_d <= line_phase_sync_2;
            frame_phase_sync_1 <= frame_phase_toggle;
            frame_phase_sync_2 <= frame_phase_sync_1;
            frame_phase_sync_d <= frame_phase_sync_2;
            line_anchor_sync_1 <= line_phase_anchor;
            line_anchor_sync_2 <= line_anchor_sync_1;

            // Re-anchor to the line/frame boundary so accumulated phase
            // error can never drift across a frame; free-run only while
            // measuring the carrier directly.
            if (carrier_test)
                fast_color_phase <= fast_color_phase + fast_color_increment;
            else if (frame_phase_sync_2 != frame_phase_sync_d)
                fast_color_phase <= 32'd0;
            else if (line_phase_sync_2 != line_phase_sync_d)
                fast_color_phase <= line_anchor_sync_2 ?
                                    32'd0 : 32'h80000000;
            else
                fast_color_phase <= fast_color_phase + fast_color_increment;
            sigma_acc   <= fast_sigma_sum;
            level_black <= 1'b0;
            // Hold A to expose a continuous carrier for precise measurement.
            // Direction keys adjust frequency without hiding the picture.
            level_white <= carrier_test ? ~fast_sub_cos[4] : fast_sigma_sum[8];
        end
    end
endmodule
