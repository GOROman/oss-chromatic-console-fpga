// One-channel X68000 MSM6258-compatible ADPCM decoder.  Sample bytes live
// in Chromatic PSRAM and are fetched on demand through a toggle handshake.
module msm6258_player (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               enable,
    input  wire               frame_tick,
    input  wire [31:0]        sequence_frame,
    input  wire               sequence_paused,
    input  wire               trigger_a,
    input  wire               trigger_b,
    input  wire               trigger_cymbal,
    input  wire               trigger_hihat,
    input  wire               trigger_snare,
    input  wire               trigger_kick,
    input  wire [7:0]         read_data,
    input  wire               read_done_toggle,
    output reg  [15:0]        read_address,
    output reg                read_request_toggle,
    output wire [31:0]        debug_data,
    output wire               debug_active,
    output wire               debug_manual,
    output wire               rhythm_hold,
    output wire signed [15:0] pcm_left,
    output wire signed [15:0] pcm_right
);
    `include "bos_adpcm_meta.vh"

    reg [9:0] event_index;
    wire [39:0] event_word;
    reg event_ready;
    adpcm_event_rom u_event_rom(.clk(clk), .addr(event_index), .data(event_word));
    wire [31:0] event_frame = event_word[39:8];
    wire [1:0] event_kind = event_word[7:6];
    wire [5:0] event_value = event_word[5:0];
    wire event_due = !sequence_paused && event_ready &&
                     event_index < ADPCM_EVENT_COUNT &&
                     sequence_frame >= event_frame;

    function [31:0] sample_info;
        input [5:0] index;
        begin
            case (index)
                6'd0:  sample_info = {ADPCM_OFS_0,  ADPCM_LEN_0};
                6'd1:  sample_info = {ADPCM_OFS_1,  ADPCM_LEN_1};
                6'd3:  sample_info = {ADPCM_OFS_3,  ADPCM_LEN_3};
                6'd4:  sample_info = {ADPCM_OFS_4,  ADPCM_LEN_4};
                6'd9:  sample_info = {ADPCM_OFS_9,  ADPCM_LEN_9};
                6'd15: sample_info = {ADPCM_OFS_15, ADPCM_LEN_15};
                6'd16: sample_info = {ADPCM_OFS_16, ADPCM_LEN_16};
                6'd17: sample_info = {ADPCM_OFS_17, ADPCM_LEN_17};
                6'd24: sample_info = {ADPCM_OFS_24, ADPCM_LEN_24};
                6'd63: sample_info = {ADPCM_OFS_63, ADPCM_LEN_63};
                default: sample_info = 32'd0;
            endcase
        end
    endfunction

    function [11:0] step_size;
        input [5:0] index;
        begin
            case (index)
                0:step_size=16; 1:step_size=17; 2:step_size=19;
                3:step_size=21; 4:step_size=23; 5:step_size=25;
                6:step_size=28; 7:step_size=31; 8:step_size=34;
                9:step_size=37; 10:step_size=41; 11:step_size=45;
                12:step_size=50; 13:step_size=55; 14:step_size=60;
                15:step_size=66; 16:step_size=73; 17:step_size=80;
                18:step_size=88; 19:step_size=97; 20:step_size=107;
                21:step_size=118; 22:step_size=130; 23:step_size=143;
                24:step_size=157; 25:step_size=173; 26:step_size=190;
                27:step_size=209; 28:step_size=230; 29:step_size=253;
                30:step_size=279; 31:step_size=307; 32:step_size=337;
                33:step_size=371; 34:step_size=408; 35:step_size=449;
                36:step_size=494; 37:step_size=544; 38:step_size=598;
                39:step_size=658; 40:step_size=724; 41:step_size=796;
                42:step_size=876; 43:step_size=963; 44:step_size=1060;
                45:step_size=1166; 46:step_size=1282; 47:step_size=1411;
                default:step_size=1552;
            endcase
        end
    endfunction

    reg active;
    reg manual_active;
    reg trigger_a_d;
    reg trigger_b_d;
    reg trigger_cymbal_d;
    reg trigger_hihat_d;
    reg trigger_snare_d;
    reg trigger_kick_d;
    reg wait_snare;
    reg wait_kick;
    reg [5:0] trigger_a_sample;
    reg [5:0] trigger_b_sample;
    reg [5:0] current_sample;
    reg [16:0] nibbles_left;
    reg high_nibble;
    reg [1:0] sample_div;
    reg [7:0] sample_byte;
    reg sample_byte_valid;
    reg read_done_seen;
    reg signed [12:0] predictor;
    reg [5:0] step_index;
    reg signed [12:0] interp_prev;
    reg signed [12:0] interp_target;
    reg [1:0] interp_phase;

    wire [3:0] code = high_nibble ? sample_byte[7:4] : sample_byte[3:0];
    wire [11:0] step_value = step_size(step_index);
    wire [12:0] delta_mag = (step_value >> 3) +
                            (code[0] ? (step_value >> 2) : 0) +
                            (code[1] ? (step_value >> 1) : 0) +
                            (code[2] ? step_value : 0);
    wire signed [13:0] predictor_sum = code[3] ?
        $signed({predictor[12], predictor}) - $signed({1'b0, delta_mag}) :
        $signed({predictor[12], predictor}) + $signed({1'b0, delta_mag});
    wire signed [12:0] predictor_next = predictor_sum > 14'sd2047 ? 13'sd2047 :
                                        predictor_sum < -14'sd2048 ? -13'sd2048 :
                                        predictor_sum[12:0];
    wire signed [6:0] index_sum = $signed({1'b0, step_index}) +
        (code[2:0] < 4 ? -7'sd1 : code[2:0] == 4 ? 7'sd2 :
         code[2:0] == 5 ? 7'sd4 : code[2:0] == 6 ? 7'sd6 : 7'sd8);
    wire [5:0] index_next = index_sum < 0 ? 0 :
                            index_sum > 48 ? 48 : index_sum[5:0];

    wire signed [13:0] interp_delta =
        $signed({interp_target[12], interp_target}) -
        $signed({interp_prev[12], interp_prev});
    wire signed [15:0] interp_product =
        interp_delta * $signed({1'b0, interp_phase});
    wire signed [15:0] interpolated =
        $signed({{3{interp_prev[12]}}, interp_prev}) + (interp_product >>> 2);
    wire signed [19:0] expanded = interpolated <<< 3;
    wire signed [15:0] adpcm_pcm = expanded > 20'sd32767 ? 16'sd32767 :
                                   expanded < -20'sd32768 ? -16'sd32768 :
                                   expanded[15:0];
    assign pcm_left = active ? adpcm_pcm : 16'sd0;
    assign pcm_right = active ? adpcm_pcm : 16'sd0;

    wire [31:0] selected_info = sample_info(event_value);
    wire [31:0] trigger_a_info = sample_info(trigger_a_sample);
    wire [31:0] trigger_b_info = sample_info(trigger_b_sample);
    assign debug_data = {event_index[7:0], 2'b0, current_sample,
                         2'b0, trigger_a_sample, 2'b0, trigger_b_sample};
    assign debug_active = active;
    assign debug_manual = manual_active;
    assign rhythm_hold = wait_snare | wait_kick;

    wire trigger_a_rise = trigger_a && !trigger_a_d;
    wire trigger_b_rise = trigger_b && !trigger_b_d;

    task start_sample;
        input [5:0] index;
        input [31:0] info;
        input manual;
        begin
            current_sample <= index;
            read_address <= info[31:16];
            read_request_toggle <= ~read_request_toggle;
            sample_byte_valid <= 1'b0;
            nibbles_left <= {info[15:0], 1'b0};
            high_nibble <= 1'b0;
            sample_div <= 2'd0;
            predictor <= 13'sd0;
            step_index <= 6'd0;
            interp_prev <= 13'sd0;
            interp_target <= 13'sd0;
            interp_phase <= 2'd0;
            active <= info[15:0] != 0;
            manual_active <= manual;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || !enable) begin
            event_index <= 10'd0;
            event_ready <= 1'b0;
            active <= 1'b0;
            manual_active <= 1'b0;
            trigger_a_d <= 1'b0;
            trigger_b_d <= 1'b0;
            trigger_cymbal_d <= 1'b0;
            trigger_hihat_d <= 1'b0;
            trigger_snare_d <= 1'b0;
            trigger_kick_d <= 1'b0;
            wait_snare <= 1'b0;
            wait_kick <= 1'b0;
            trigger_a_sample <= 6'd0;
            trigger_b_sample <= 6'd63;
            current_sample <= 6'd0;
            nibbles_left <= 17'd0;
            high_nibble <= 1'b0;
            sample_div <= 2'd0;
            sample_byte <= 8'd0;
            sample_byte_valid <= 1'b0;
            read_address <= 16'd0;
            read_request_toggle <= 1'b0;
            read_done_seen <= 1'b0;
            predictor <= 13'sd0;
            step_index <= 6'd0;
            interp_prev <= 13'sd0;
            interp_target <= 13'sd0;
            interp_phase <= 2'd0;
        end else begin
            trigger_a_d <= trigger_a;
            trigger_b_d <= trigger_b;
            trigger_cymbal_d <= trigger_cymbal;
            trigger_hihat_d <= trigger_hihat;
            trigger_snare_d <= trigger_snare;
            trigger_kick_d <= trigger_kick;
            if (!event_ready)
                event_ready <= 1'b1;

            if (read_done_toggle != read_done_seen) begin
                read_done_seen <= read_done_toggle;
                sample_byte <= read_data;
                sample_byte_valid <= 1'b1;
            end

            if (trigger_cymbal && !trigger_cymbal_d) begin
                start_sample(6'd4, sample_info(6'd4), 1'b1);
            end else if (trigger_hihat && !trigger_hihat_d) begin
                start_sample(6'd3, sample_info(6'd3), 1'b1);
            end else if (trigger_snare && !trigger_snare_d) begin
                start_sample(6'd63, sample_info(6'd63), 1'b1);
            end else if (trigger_kick && !trigger_kick_d) begin
                start_sample(6'd0, sample_info(6'd0), 1'b1);
            end else if (wait_kick && trigger_a_rise) begin
                start_sample(6'd0, trigger_a_info, 1'b1);
                wait_kick <= 1'b0;
                event_index <= event_index + 1'b1;
                event_ready <= 1'b0;
            end else if (wait_snare && trigger_b_rise) begin
                start_sample(6'd63, trigger_b_info, 1'b1);
                wait_snare <= 1'b0;
                event_index <= event_index + 1'b1;
                event_ready <= 1'b0;
            end else if (!rhythm_hold && event_due) begin
                case (event_kind)
                    2'd0: begin
                        if (event_value == 6'd63) begin
                            if (trigger_b_rise) begin
                                start_sample(6'd63, trigger_b_info, 1'b1);
                                event_index <= event_index + 1'b1;
                                event_ready <= 1'b0;
                            end else begin
                                wait_snare <= 1'b1;
                            end
                        end else if (event_value == 6'd0) begin
                            if (trigger_a_rise) begin
                                start_sample(6'd0, trigger_a_info, 1'b1);
                                event_index <= event_index + 1'b1;
                                event_ready <= 1'b0;
                            end else begin
                                wait_kick <= 1'b1;
                            end
                        end else begin
                            start_sample(event_value, selected_info, 1'b0);
                            event_index <= event_index + 1'b1;
                            event_ready <= 1'b0;
                        end
                    end
                    2'd1: begin
                        event_index <= event_index + 1'b1;
                        event_ready <= 1'b0;
                        if (!manual_active) begin
                            active <= 1'b0;
                            interp_prev <= interp_target;
                            interp_target <= 13'sd0;
                            interp_phase <= 2'd0;
                        end
                    end
                    default: begin
                        event_index <= event_index + 1'b1;
                        event_ready <= 1'b0;
                    end
                endcase
            end else if (frame_tick) begin
                if (interp_phase != 3)
                    interp_phase <= interp_phase + 1'b1;
                if (active && sample_byte_valid) begin
                    sample_div <= sample_div + 1'b1;
                    if (sample_div == 0) begin
                        predictor <= predictor_next;
                        step_index <= index_next;
                        interp_prev <= interp_target;
                        interp_target <= predictor_next;
                        interp_phase <= 2'd0;
                        nibbles_left <= nibbles_left - 1'b1;
                        if (high_nibble) begin
                            high_nibble <= 1'b0;
                            read_address <= read_address + 1'b1;
                            read_request_toggle <= ~read_request_toggle;
                            sample_byte_valid <= 1'b0;
                        end else begin
                            high_nibble <= 1'b1;
                        end
                        if (nibbles_left == 1) begin
                            active <= 1'b0;
                            manual_active <= 1'b0;
                            interp_prev <= 13'sd0;
                            interp_target <= 13'sd0;
                            interp_phase <= 2'd0;
                        end
                    end
                end
            end
        end
    end
endmodule
