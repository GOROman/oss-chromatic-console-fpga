// Small one-channel MSM6258/OKI 4-bit ADPCM decoder.
// Data is supplied a byte at a time by the Game Boy MMIO bridge.
module msm6258_adpcm #(
    parameter integer CLK_HZ = 16_777_160,
    parameter integer SAMPLE_HZ = 15_625
) (
    input wire clk, input wire reset,
    input wire data_wr, input wire [7:0] data_in,
    input wire start, input wire stop, input wire [3:0] volume,
    output reg signed [15:0] pcm,
    output wire busy, output wire data_ready
);
    // The Game Boy software services this FIFO once per video frame.  At
    // 15.625 kHz, one 59.7 Hz frame consumes about 131 bytes, so the former
    // 16-byte FIFO repeatedly underruns and sounds like severe clipping.
    reg [7:0] fifo [0:255];
    reg [7:0] wr_ptr, rd_ptr;
    reg [8:0] fifo_count;
    reg nibble_hi, active;
    reg signed [12:0] signal;
    reg [5:0] step_index;
    reg [24:0] rate_acc;
    assign busy = active;
    assign data_ready = (fifo_count < 9'd256);

    function [11:0] step_size;
        input [5:0] i;
        begin
            case (i)
                 0:step_size=16;   1:step_size=17;   2:step_size=19;   3:step_size=21;
                 4:step_size=23;   5:step_size=25;   6:step_size=28;   7:step_size=31;
                 8:step_size=34;   9:step_size=37;  10:step_size=41;  11:step_size=45;
                12:step_size=50;  13:step_size=55;  14:step_size=60;  15:step_size=66;
                16:step_size=73;  17:step_size=80;  18:step_size=88;  19:step_size=97;
                20:step_size=107; 21:step_size=118; 22:step_size=130; 23:step_size=143;
                24:step_size=157; 25:step_size=173; 26:step_size=190; 27:step_size=209;
                28:step_size=230; 29:step_size=253; 30:step_size=279; 31:step_size=307;
                32:step_size=337; 33:step_size=371; 34:step_size=408; 35:step_size=449;
                36:step_size=494; 37:step_size=544; 38:step_size=598; 39:step_size=658;
                40:step_size=724; 41:step_size=796; 42:step_size=876; 43:step_size=963;
                44:step_size=1060;45:step_size=1166;46:step_size=1282;47:step_size=1411;
                48:step_size=1552;
                default:step_size=1552;
            endcase
        end
    endfunction

    function [13:0] volume_gain;
        input [3:0] value;
        begin
            case (value)
                 0:volume_gain=267;   1:volume_gain=410;
                 2:volume_gain=492;   3:volume_gain=656;
                 4:volume_gain=799;   5:volume_gain=1045;
                 6:volume_gain=1270;  7:volume_gain=1536;
                 8:volume_gain=2048;  9:volume_gain=2479;
                10:volume_gain=2991; 11:volume_gain=3994;
                12:volume_gain=5325; 13:volume_gain=6431;
                14:volume_gain=8561; default:volume_gain=10363;
            endcase
        end
    endfunction

    wire [3:0] code = nibble_hi ? fifo[rd_ptr][7:4] : fifo[rd_ptr][3:0];
    wire [11:0] step = step_size(step_index);
    wire [12:0] delta = (step >> 3) + (code[0] ? step >> 2 : 0) +
                        (code[1] ? step >> 1 : 0) + (code[2] ? step : 0);
    wire signed [13:0] next_sum = code[3] ?
        $signed({signal[12],signal}) - $signed({1'b0,delta}) :
        $signed({signal[12],signal}) + $signed({1'b0,delta});
    wire signed [12:0] next_signal = next_sum > 14'sd2047 ? 13'sd2047 :
                                      next_sum < -14'sd2048 ? -13'sd2048 : next_sum[12:0];
    wire signed [6:0] next_index_sum = $signed({1'b0,step_index}) +
        (code[2:0] < 4 ? -7'sd1 : code[2:0] == 4 ? 7'sd2 :
         code[2:0] == 5 ? 7'sd4 : code[2:0] == 6 ? 7'sd6 : 7'sd8);
    wire [5:0] next_index = next_index_sum < 0 ? 0 :
                            next_index_sum > 48 ? 48 : next_index_sum[5:0];
    wire signed [27:0] volume_product =
        $signed(next_signal) * $signed({1'b0, volume_gain(volume)});
    wire signed [17:0] volume_scaled = volume_product >>> 10;
    wire signed [15:0] scaled = volume_scaled > 18'sd32767 ? 16'sd32767 :
                                volume_scaled < -18'sd32768 ? -16'sd32768 :
                                volume_scaled[15:0];

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            wr_ptr <= 0; rd_ptr <= 0; fifo_count <= 0;
            nibble_hi <= 0; active <= 0;
            signal <= 0; step_index <= 0; rate_acc <= 0; pcm <= 0;
        end else begin
            if (data_wr && fifo_count < 9'd256) begin
                fifo[wr_ptr] <= data_in;
                wr_ptr <= wr_ptr + 1'b1;
                fifo_count <= fifo_count + 1'b1;
            end
            if (start) begin active <= 1'b1; signal <= 0; step_index <= 0; rate_acc <= 0; pcm <= 0; end
            if (stop) begin
                active <= 1'b0; pcm <= 0;
                wr_ptr <= 0; rd_ptr <= 0; fifo_count <= 0; nibble_hi <= 1'b0;
            end
            if (active && rate_acc >= (CLK_HZ - SAMPLE_HZ)) begin
                rate_acc <= rate_acc - (CLK_HZ - SAMPLE_HZ);
                if (fifo_count != 0) begin
                    signal <= next_signal; step_index <= next_index; pcm <= scaled;
                    if (!nibble_hi) nibble_hi <= 1'b1;
                    else begin
                        nibble_hi <= 1'b0;
                        rd_ptr <= rd_ptr + 1'b1;
                        if (!(data_wr && fifo_count < 9'd256))
                            fifo_count <= fifo_count - 1'b1;
                    end
                end else pcm <= 0;
            end else rate_acc <= rate_acc + SAMPLE_HZ;
        end
    end
endmodule
