// YS II FM playback core for ModRetro Chromatic.
// The pre-generated YM2151 register stream is stored in FPGA block RAM.
module chromatic_fm_player #(
    parameter integer CLK_HZ = 8_388_608
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               restart,
    input  wire               sequence_paused,
    input  wire               trigger_a,
    input  wire               trigger_b,
    input  wire               trigger_cymbal,
    input  wire               trigger_hihat,
    input  wire               trigger_snare,
    input  wire               trigger_kick,
    output wire signed [15:0] pcm_left,
    output wire signed [15:0] pcm_right,
    output wire               playing,
    output wire               stream_done,
    output wire [15:0]        adpcm_read_address,
    output wire               adpcm_read_request_toggle,
    input  wire [7:0]         adpcm_read_data,
    input  wire               adpcm_read_done_toggle,
    output wire [31:0]        adpcm_debug_data,
    output wire               adpcm_debug_active,
    output wire               adpcm_debug_manual,
    output reg                ym_reg_write,
    output reg  [7:0]         ym_reg_addr,
    output reg  [7:0]         ym_reg_data
);
    localparam integer OPM_HZ = 4_000_000;
    localparam integer START_DELAY = CLK_HZ / 2;

    reg restart_d;
    reg [22:0] start_count;
    reg run;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            restart_d <= 1'b0;
            start_count <= 23'd0;
            run <= 1'b0;
        end else begin
            restart_d <= restart;
            if (restart && !restart_d) begin
                start_count <= 23'd0;
                run <= 1'b0;
            end else if (!run) begin
                if (start_count == START_DELAY - 1)
                    run <= 1'b1;
                else
                    start_count <= start_count + 1'b1;
            end
        end
    end
    wire core_rst = !rst_n || !run;

    reg [23:0] opm_acc;
    reg opm_cen;
    reg opm_phase;
    reg opm_cen_p1;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            opm_acc <= 24'd0;
            opm_cen <= 1'b0;
            opm_phase <= 1'b0;
            opm_cen_p1 <= 1'b0;
        end else begin
            opm_cen <= 1'b0;
            opm_cen_p1 <= 1'b0;
            if (opm_acc + OPM_HZ >= CLK_HZ) begin
                opm_acc <= opm_acc + OPM_HZ - CLK_HZ;
                opm_cen <= 1'b1;
                opm_phase <= ~opm_phase;
                if (!opm_phase)
                    opm_cen_p1 <= 1'b1;
            end else begin
                opm_acc <= opm_acc + OPM_HZ;
            end
        end
    end

    wire [16:0] rom_addr;
    wire rom_req_toggle;
    wire rom_done_toggle;
    wire [7:0] rom_data;
    fm_song_rom u_song_rom(
        .clk(clk), .addr(rom_addr), .req_toggle(rom_req_toggle),
        .data(rom_data), .done_toggle(rom_done_toggle)
    );

    wire stream_valid;
    wire [7:0] stream_data;
    wire stream_ready;
    lzss_stream u_stream(
        .clk(clk), .rst(core_rst), .out_ready(stream_ready),
        .out_valid(stream_valid), .out_data(stream_data), .done(stream_done),
        .rom_addr(rom_addr), .rom_req_toggle(rom_req_toggle),
        .rom_done_toggle(rom_done_toggle), .rom_data(rom_data)
    );

    wire jt_cs_n;
    wire jt_wr_n;
    wire jt_a0;
    wire [7:0] jt_din;
    wire [7:0] jt_dout;
    wire [31:0] sequence_frame;
    wire rhythm_hold;
    wire sequence_hold = sequence_paused | rhythm_hold;
    nlg_player u_nlg_player(
        .clk(clk), .rst(core_rst), .opm_cen(opm_cen),
        .opm_cen_p1(opm_cen_p1), .sequence_paused(sequence_hold),
        .ym_busy(jt_dout[7]),
        .stream_valid(stream_valid), .stream_data(stream_data),
        .stream_ready(stream_ready), .cs_n(jt_cs_n), .wr_n(jt_wr_n),
        .a0(jt_a0), .din(jt_din), .playing(playing),
        .sequence_frame(sequence_frame)
    );

    wire jt_sample;
    wire signed [15:0] jt_left;
    wire signed [15:0] jt_right;
    wire signed [15:0] jt_xleft;
    wire signed [15:0] jt_xright;
    jt51 u_jt51(
        .rst(core_rst), .clk(clk), .cen(opm_cen), .cen_p1(opm_cen_p1),
        .cs_n(jt_cs_n), .wr_n(jt_wr_n), .a0(jt_a0), .din(jt_din),
        .dout(jt_dout), .ct1(), .ct2(), .irq_n(), .sample(jt_sample),
        .left(jt_left), .right(jt_right),
        .xleft(jt_xleft), .xright(jt_xright)
    );

    wire signed [15:0] adpcm_left;
    wire signed [15:0] adpcm_right;
    reg [5:0] adpcm_frame_div;
    reg adpcm_frame_tick;
    always @(posedge clk or posedge core_rst) begin
        if (core_rst) begin
            adpcm_frame_div <= 6'd0;
            adpcm_frame_tick <= 1'b0;
        end else begin
            adpcm_frame_tick <= 1'b0;
            if (opm_cen) begin
                if (adpcm_frame_div == 6'd63) begin
                    adpcm_frame_div <= 6'd0;
                    adpcm_frame_tick <= 1'b1;
                end else begin
                    adpcm_frame_div <= adpcm_frame_div + 1'b1;
                end
            end
        end
    end

    msm6258_player u_msm6258(
        .clk(clk), .rst_n(!core_rst), .enable(run),
        .frame_tick(adpcm_frame_tick), .sequence_frame(sequence_frame),
        .sequence_paused(sequence_paused),
        .trigger_a(trigger_a), .trigger_b(trigger_b),
        .trigger_cymbal(trigger_cymbal),
        .trigger_hihat(trigger_hihat),
        .trigger_snare(trigger_snare),
        .trigger_kick(trigger_kick),
        .read_data(adpcm_read_data),
        .read_done_toggle(adpcm_read_done_toggle),
        .read_address(adpcm_read_address),
        .read_request_toggle(adpcm_read_request_toggle),
        .debug_data(adpcm_debug_data),
        .debug_active(adpcm_debug_active),
        .debug_manual(adpcm_debug_manual),
        .rhythm_hold(rhythm_hold),
        .pcm_left(adpcm_left), .pcm_right(adpcm_right)
    );

    reg [7:0] ym_addr_latch;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ym_addr_latch <= 8'd0;
            ym_reg_write <= 1'b0;
            ym_reg_addr <= 8'd0;
            ym_reg_data <= 8'd0;
        end else begin
            ym_reg_write <= 1'b0;
            if (!jt_cs_n && !jt_wr_n) begin
                if (!jt_a0) begin
                    ym_addr_latch <= jt_din;
                end else if (opm_cen_p1) begin
                    ym_reg_addr <= ym_addr_latch;
                    ym_reg_data <= jt_din;
                    ym_reg_write <= 1'b1;
                end
            end
        end
    end

    reg signed [15:0] fm_left;
    reg signed [15:0] fm_right;
    always @(posedge clk or posedge core_rst) begin
        if (core_rst) begin
            fm_left <= 16'sd0;
            fm_right <= 16'sd0;
        end else if (stream_done) begin
            fm_left <= 16'sd0;
            fm_right <= 16'sd0;
        end else if (jt_sample) begin
            fm_left <= jt_xleft >>> 3;
            fm_right <= jt_xright >>> 3;
        end
    end

    // Raise the complete player by 6 dB while retaining the FM/ADPCM balance.
    // The saturating mixer below protects the signed 16-bit output.
    wire signed [15:0] adpcm_mix_left = adpcm_left >>> 2;
    wire signed [15:0] adpcm_mix_right = adpcm_right >>> 2;
    wire signed [16:0] mixed_left =
        $signed({fm_left[15], fm_left}) +
        $signed({adpcm_mix_left[15], adpcm_mix_left});
    wire signed [16:0] mixed_right =
        $signed({fm_right[15], fm_right}) +
        $signed({adpcm_mix_right[15], adpcm_mix_right});
    wire signed [15:0] clipped_left = mixed_left > 17'sd32767 ? 16'sd32767 :
                                      mixed_left < -17'sd32768 ? -16'sd32768 :
                                      mixed_left[15:0];
    wire signed [15:0] clipped_right = mixed_right > 17'sd32767 ? 16'sd32767 :
                                       mixed_right < -17'sd32768 ? -16'sd32768 :
                                       mixed_right[15:0];
    assign pcm_left = run ? clipped_left : 16'sd0;
    assign pcm_right = run ? clipped_right : 16'sd0;
endmodule
