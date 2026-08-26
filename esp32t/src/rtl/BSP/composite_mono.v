// Monochrome composite generator using the verified 80x72 framebuffer path.
// Pin 5 emits a high-rate delta-sigma stream through a 240-ohm resistor.
module composite_mono (
    input               clk,
    input               reset_n,
    input               pixel_valid,
    input       [14:0]  pixel_rgb555,
    input               frame_vsync,
    output reg          level_black,
    output reg          level_white
);

    localparam integer SRC_WIDTH    = 160;
    localparam integer STORE_WIDTH  = 80;
    localparam integer STORE_HEIGHT = 72;
    localparam integer STORE_PIXELS = STORE_WIDTH * STORE_HEIGHT;
    localparam integer H_TOTAL      = 1066;
    localparam integer H_SYNC_END   = 79;
    localparam integer H_ACTIVE_BEG = 160;
    localparam integer H_ACTIVE_END = H_ACTIVE_BEG + (SRC_WIDTH * 5);
    localparam integer V_TOTAL      = 262;
    localparam integer V_SYNC_END   = 3;
    localparam integer V_ACTIVE_BEG = 11;
    localparam integer V_ACTIVE_END = V_ACTIVE_BEG + 240;

    reg [1:0] frame_luma [0:STORE_PIXELS-1]
        /* synthesis syn_ramstyle = "block_ram" */;
    reg [14:0] capture_addr;
    reg [7:0] capture_x;
    reg [7:0] capture_y;
    reg vsync_d;

    wire [4:0] capture_r = pixel_rgb555[14:10];
    wire [4:0] capture_g = pixel_rgb555[9:5];
    wire [4:0] capture_b = pixel_rgb555[4:0];
    wire [8:0] capture_y_weighted =
        (capture_r * 4'd5) + (capture_g * 4'd9) + (capture_b * 3'd2);
    wire [10:0] capture_y_scaled = capture_y_weighted * 2'd3;
    wire [6:0] capture_luma = capture_y_scaled >> 4;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            capture_addr <= 15'd0;
            capture_x <= 8'd0;
            capture_y <= 8'd0;
            vsync_d <= 1'b0;
        end else begin
            vsync_d <= frame_vsync;
            if (frame_vsync && !vsync_d) begin
                capture_addr <= 15'd0;
                capture_x <= 8'd0;
                capture_y <= 8'd0;
            end else if (pixel_valid && capture_addr < STORE_PIXELS) begin
                if (!capture_x[0] && !capture_y[0]) begin
                    if (capture_luma < 7'd24)
                        frame_luma[capture_addr] <= 2'd0;
                    else if (capture_luma < 7'd47)
                        frame_luma[capture_addr] <= 2'd1;
                    else if (capture_luma < 7'd71)
                        frame_luma[capture_addr] <= 2'd2;
                    else
                        frame_luma[capture_addr] <= 2'd3;
                    capture_addr <= capture_addr + 1'd1;
                end
                if (capture_x == SRC_WIDTH - 1) begin
                    capture_x <= 8'd0;
                    capture_y <= capture_y + 1'd1;
                end else begin
                    capture_x <= capture_x + 1'd1;
                end
            end
        end
    end

    reg [10:0] h_count;
    reg [8:0] v_count;
    reg [1:0] read_luma;
    reg [8:0] sigma_acc;

    wire in_vsync = v_count < V_SYNC_END;
    wire in_hsync = h_count < H_SYNC_END;
    wire in_active =
        v_count >= V_ACTIVE_BEG && v_count < V_ACTIVE_END &&
        h_count >= H_ACTIVE_BEG && h_count < H_ACTIVE_END;
    wire [10:0] active_x = h_count - H_ACTIVE_BEG;
    wire [7:0] source_x = active_x / 5;
    wire [8:0] active_y = v_count - V_ACTIVE_BEG;
    wire [7:0] source_y = (active_y * 3) / 5;
    wire [6:0] stored_x = source_x[7:1];
    wire [6:0] stored_y = source_y[7:1];
    wire [14:0] source_addr = (stored_y * STORE_WIDTH) + stored_x;
    wire [7:0] active_target = 8'd64 + ({6'd0, read_luma} * 8'd48);
    wire [7:0] video_target = in_active ? active_target : 8'd64;
    wire [8:0] sigma_sum = {1'b0, sigma_acc[7:0]} +
                           {1'b0, video_target};

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            h_count <= 11'd0;
            v_count <= 9'd0;
            read_luma <= 2'd0;
            sigma_acc <= 9'd0;
            level_black <= 1'b0;
            level_white <= 1'b0;
        end else begin
            if (h_count == H_TOTAL - 1) begin
                h_count <= 11'd0;
                if (v_count == V_TOTAL - 1)
                    v_count <= 9'd0;
                else
                    v_count <= v_count + 1'd1;
            end else begin
                h_count <= h_count + 1'd1;
            end

            if (in_active)
                read_luma <= frame_luma[source_addr];
            else
                read_luma <= 2'd0;

            level_black <= 1'b0;
            if (in_vsync || in_hsync) begin
                sigma_acc <= 9'd0;
                level_white <= 1'b0;
            end else begin
                sigma_acc <= sigma_sum;
                level_white <= sigma_sum[8];
            end
        end
    end
endmodule
