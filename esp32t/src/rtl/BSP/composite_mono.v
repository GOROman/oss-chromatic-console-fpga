// Native 256x240 monochrome composite generator fed from the verified UVC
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

    reg [1:0] line0 [0:255];
    reg [1:0] line1 [0:255];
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
    wire [9:0] capture_y_weighted =
        (capture_r * 4'd5) + (capture_g * 4'd9) + (capture_b * 3'd2);
    wire [5:0] capture_luma = capture_y_weighted >> 4;
    wire [1:0] capture_level =
        capture_luma < 6'd16 ? 2'd0 :
        capture_luma < 6'd32 ? 2'd1 :
        capture_luma < 6'd48 ? 2'd2 : 2'd3;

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
                        line1[capture_x] <= capture_level;
                    else
                        line0[capture_x] <= capture_level;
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
    reg [1:0]  read_luma;
    reg [8:0]  sigma_acc;

    wire in_hsync = h_count < H_SYNC_END;
    wire in_vsync = v_count >= V_SYNC_BEG && v_count < V_SYNC_END;
    wire in_active = v_count < 9'd240 &&
                     h_count >= H_ACTIVE_BEG && h_count < H_ACTIVE_END;
    wire [9:0] active_x = h_count - H_ACTIVE_BEG;
    wire [7:0] source_x = active_x / 3;
    wire [1:0] buffered_luma = display_bank ? line1[source_x] : line0[source_x];
    wire [7:0] active_target = 8'd64 + ({6'd0, read_luma} * 8'd48);
    wire [7:0] video_target = in_active ? active_target : 8'd64;
    wire [8:0] sigma_sum = {1'b0, sigma_acc[7:0]} +
                           {1'b0, video_target};

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            h_count      <= 11'd0;
            v_count      <= 9'd0;
            display_bank <= 1'b0;
            read_luma    <= 2'd0;
            sigma_acc    <= 9'd0;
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

            if (in_active)
                read_luma <= buffered_luma;
            else
                read_luma <= 2'd0;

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
