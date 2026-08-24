// Chromatic-specific YM2151 extension mapped at Game Boy I/O $FF28-$FF2F.
// Game Boy writes are serialized into the address/data sequence JT51 expects.
// FF28/FF29 are pure OPM address/data ports.  FF2A is status when read and
// the MSM6258 FIFO data port when written.  FF2B[3] controls playback by
// edge (0->1 start, 1->0 stop), [7:4] volume and [2] audio enable.
module chromatic_fm_io #(
    parameter integer CLK_HZ = 16_777_160,
    parameter integer YM_HZ  = 3_579_545
) (
    input  wire               clk,
    input  wire               reset,
    input  wire [2:0]         mmio_addr,
    input  wire [7:0]         mmio_wdata,
    input  wire               mmio_wr,
    output reg  [7:0]         mmio_rdata,
    output wire               gb_audio_enable,
    output wire               ym_audio_enable,
    output reg signed [15:0]  pcm_left,
    output reg signed [15:0]  pcm_right,
    output wire signed [15:0]  adpcm_pcm,
    output wire               adpcm_busy,
    output wire               adpcm_ready,
    output wire               adpcm_audio_enable
);
    localparam [2:0] S_IDLE    = 3'd0;
    localparam [2:0] S_ADDR_WR = 3'd1;
    localparam [2:0] S_GAP     = 3'd2;
    localparam [2:0] S_DATA_WR = 3'd3;
    localparam [2:0] S_BUSY    = 3'd4;

    reg [2:0] state;
    reg [7:0] ym_addr_latch;
    reg [7:0] ym_data_latch;
    reg [7:0] audio_control;
    reg [7:0] volume_left;
    reg [7:0] volume_right;
    reg adpcm_start, adpcm_stop, adpcm_data_wr;
    reg [7:0] adpcm_data;
    reg [3:0] adpcm_volume;

    assign ym_audio_enable = audio_control[0];
    assign gb_audio_enable = audio_control[1];
    assign adpcm_audio_enable = audio_control[2];

    // This JT51 revision clocks all synthesis stages from cen_p1.  Drive it
    // directly at the YM2151 master rate; dividing it by two makes the whole
    // core run at 1.7897725 MHz.
    reg [24:0] ym_acc;
    reg ym_cen;
    reg ym_cen_p1;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            ym_acc <= 25'd0;
            ym_cen <= 1'b0;
            ym_cen_p1 <= 1'b0;
        end else begin
            ym_cen <= 1'b0;
            ym_cen_p1 <= 1'b0;
            if (ym_acc + YM_HZ >= CLK_HZ) begin
                ym_acc <= ym_acc + YM_HZ - CLK_HZ;
                ym_cen <= 1'b1;
                ym_cen_p1 <= 1'b1;
            end else begin
                ym_acc <= ym_acc + YM_HZ;
            end
        end
    end

    reg jt_cs_n;
    reg jt_wr_n;
    reg jt_a0;
    reg [7:0] jt_din;
    wire [7:0] jt_dout;
    wire jt_sample;
    wire signed [15:0] jt_xleft;
    wire signed [15:0] jt_xright;

    jt51 #(.KANTAN_LITE(1), .KANTAN_NOISE(1)) u_jt51 (
        .rst(reset), .clk(clk), .cen(ym_cen), .cen_p1(ym_cen_p1),
        .cs_n(jt_cs_n), .wr_n(jt_wr_n), .a0(jt_a0), .din(jt_din),
        .dout(jt_dout), .ct1(), .ct2(), .irq_n(), .sample(jt_sample),
        .left(), .right(), .xleft(jt_xleft), .xright(jt_xright)
    );

    wire bridge_busy = (state != S_IDLE);
    wire [7:0] ym_status = {bridge_busy | jt_dout[7], 7'd0};
    wire adpcm_fifo_ready;
    assign adpcm_ready = adpcm_fifo_ready;

    always @* begin
        case (mmio_addr)
            3'd0: mmio_rdata = ym_addr_latch;  // $FF28
            3'd1: mmio_rdata = 8'hFF;          // $FF29 write-only
            3'd2: mmio_rdata = {ym_status[7], adpcm_ready, adpcm_busy, 5'd0}; // $FF2A
            3'd3: mmio_rdata = audio_control;  // $FF2B
            3'd4: mmio_rdata = volume_left;    // $FF2C
            3'd5: mmio_rdata = volume_right;   // $FF2D
            3'd6: mmio_rdata = 8'h51;          // $FF2E expansion ID
            3'd7: mmio_rdata = 8'h04;          // $FF2F dedicated ADPCM port
            default: mmio_rdata = 8'hFF;
        endcase
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= S_IDLE;
            ym_addr_latch <= 8'd0;
            ym_data_latch <= 8'd0;
            // Keep the new ADPCM path muted until software explicitly opts in.
            // This prevents a DAC transient at reset from becoming a click.
            audio_control <= 8'h03; // bit0 YM, bit1 GB APU, bit2 MSM6258
            volume_left <= 8'h80;
            volume_right <= 8'h80;
            adpcm_start <= 1'b0;
            adpcm_stop <= 1'b0;
            adpcm_data_wr <= 1'b0;
            adpcm_data <= 8'd0;
            adpcm_volume <= 4'h8;
            jt_cs_n <= 1'b1;
            jt_wr_n <= 1'b1;
            adpcm_start <= 1'b0;
            adpcm_stop <= 1'b0;
            adpcm_data_wr <= 1'b0;
            jt_a0 <= 1'b0;
            jt_din <= 8'd0;
        end else begin
            jt_cs_n <= 1'b1;
            jt_wr_n <= 1'b1;
            // MMIO actions are one-clock pulses.  Without these defaults,
            // the boot-time STOP remains asserted forever and wins over
            // every later START in the ADPCM decoder.
            adpcm_start <= 1'b0;
            adpcm_stop <= 1'b0;
            adpcm_data_wr <= 1'b0;

            if (mmio_wr) begin
                case (mmio_addr)
                    3'd0: ym_addr_latch <= mmio_wdata;
                    3'd1: begin
                        if (state == S_IDLE) begin
                            ym_data_latch <= mmio_wdata;
                            state <= S_ADDR_WR;
                        end
                    end
                    3'd2: begin
                        if (adpcm_fifo_ready) begin
                            adpcm_data <= mmio_wdata;
                            adpcm_data_wr <= 1'b1;
                        end
                    end
                    3'd3: begin
                        if (!audio_control[3] && mmio_wdata[3])
                            adpcm_start <= 1'b1;
                        else if (audio_control[3] && !mmio_wdata[3])
                            adpcm_stop <= 1'b1;
                        audio_control <= mmio_wdata;
                        adpcm_volume <= mmio_wdata[7:4];
                    end
                    3'd4: volume_left <= mmio_wdata;
                    3'd5: volume_right <= mmio_wdata;
                    default: ;
                endcase
            end

            case (state)
                S_IDLE: ;
                S_ADDR_WR: begin
                    jt_cs_n <= 1'b0;
                    jt_wr_n <= 1'b0;
                    jt_a0 <= 1'b0;
                    jt_din <= ym_addr_latch;
                    if (ym_cen_p1 && !jt_wr_n)
                        state <= S_GAP;
                end
                S_GAP: state <= S_DATA_WR;
                S_DATA_WR: begin
                    jt_cs_n <= 1'b0;
                    jt_wr_n <= 1'b0;
                    jt_a0 <= 1'b1;
                    jt_din <= ym_data_latch;
                    if (ym_cen_p1 && !jt_wr_n)
                        state <= S_BUSY;
                end
                S_BUSY: if (!jt_dout[7])
                    state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end

    msm6258_adpcm u_adpcm (
        .clk(clk), .reset(reset), .data_wr(adpcm_data_wr), .data_in(adpcm_data),
        .start(adpcm_start), .stop(adpcm_stop), .volume(adpcm_volume),
        .pcm(adpcm_pcm), .busy(adpcm_busy), .data_ready(adpcm_fifo_ready)
    );

    // $80 gives the validated JT51 / 8 level; $00 mutes each channel.
    wire signed [24:0] left_product =
        $signed(jt_xleft) * $signed({1'b0, volume_left});
    wire signed [24:0] right_product =
        $signed(jt_xright) * $signed({1'b0, volume_right});
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            pcm_left <= 16'sd0;
            pcm_right <= 16'sd0;
        end else if (!ym_audio_enable) begin
            pcm_left <= 16'sd0;
            pcm_right <= 16'sd0;
        end else if (jt_sample) begin
            pcm_left <= left_product >>> 10;
            pcm_right <= right_product >>> 10;
        end
    end
endmodule
