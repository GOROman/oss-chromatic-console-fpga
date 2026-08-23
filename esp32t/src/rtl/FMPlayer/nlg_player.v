module nlg_player (
    input  wire       clk,
    input  wire       rst,
    input  wire       opm_cen,
    input  wire       opm_cen_p1,
    input  wire       sequence_paused,
    input  wire       advance_a,
    input  wire       ym_busy,
    input  wire       stream_valid,
    input  wire [7:0] stream_data,
    output wire       stream_ready,
    output reg        cs_n,
    output reg        wr_n,
    output reg        a0,
    output reg [7:0]  din,
    output reg        playing,
    output wire [31:0] sequence_frame
);
    localparam S_CMD      = 4'd0;
    localparam S_ADDR     = 4'd1;
    localparam S_DATA     = 4'd2;
    localparam S_ADDR_WR  = 4'd3;
    localparam S_ADDR_GAP = 4'd4;
    localparam S_DATA_WR  = 4'd5;
    localparam S_BUSY     = 4'd6;
    localparam S_WAIT     = 4'd7;
    localparam S_CTC0     = 4'd8;
    localparam S_CTC3     = 4'd9;
    localparam S_SKIP1    = 4'd10;
    localparam S_SKIP2    = 4'd11;
    localparam S_BASS_WAIT= 4'd12;
    localparam S_BASS_HELD= 4'd13;

    reg [3:0] state;
    reg [7:0] reg_addr;
    reg [7:0] reg_data;
    reg [7:0] ctc0;
    reg [7:0] ctc3;
    reg [23:0] tick_period;
    reg [31:0] seq_time;
    reg [31:0] deadline;
    reg bass_keyon_write;
    assign sequence_frame = seq_time >> 6;
    assign stream_ready = !sequence_paused &&
                          (state == S_CMD || state == S_ADDR ||
                           state == S_DATA || state == S_CTC0 ||
                           state == S_CTC3 || state == S_SKIP1 ||
                           state == S_SKIP2);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= S_CMD;
            cs_n <= 1'b1;
            wr_n <= 1'b1;
            a0 <= 1'b0;
            din <= 8'd0;
            ctc0 <= 8'd0;
            ctc3 <= 8'd0;
            tick_period <= 24'd0;
            seq_time <= 32'd0;
            deadline <= 32'd0;
            bass_keyon_write <= 1'b0;
            playing <= 1'b1;
        end else begin
            cs_n <= 1'b1;
            wr_n <= 1'b1;
            if (!sequence_paused) begin
                if (opm_cen && state != S_BASS_WAIT &&
                    state != S_BASS_HELD)
                    seq_time <= seq_time + 1'b1;

                case (state)
                S_CMD: if (stream_valid) begin
                    case (stream_data)
                        8'h01: state <= S_ADDR;
                        8'h80: begin
                            deadline <= deadline + tick_period;
                            state <= S_WAIT;
                        end
                        8'h81: state <= S_CTC0;
                        8'h82: state <= S_CTC3;
                        8'h00, 8'h02: state <= S_SKIP1;
                        default: state <= S_CMD;
                    endcase
                end
                S_ADDR: if (stream_valid) begin
                    reg_addr <= stream_data;
                    state <= S_DATA;
                end
                S_DATA: if (stream_valid) begin
                    reg_data <= stream_data;
                    // YM2151 channel 0 carries the bass part in BOS15.
                    // Stop before each operator key-on and require a fresh A
                    // press before writing that key-on to JT51.
                    if (reg_addr == 8'h08 && stream_data[2:0] == 3'd0 &&
                        stream_data[6:3] != 4'd0) begin
                        bass_keyon_write <= 1'b1;
                        state <= S_BASS_WAIT;
                    end else begin
                        bass_keyon_write <= 1'b0;
                        state <= S_ADDR_WR;
                    end
                end
                S_BASS_WAIT: if (advance_a)
                    state <= S_ADDR_WR;
                S_BASS_HELD: if (!advance_a)
                    state <= S_CMD;
                S_ADDR_WR: begin
                    cs_n <= 1'b0;
                    wr_n <= 1'b0;
                    a0 <= 1'b0;
                    din <= reg_addr;
                    // Keep /WR asserted until JT51's P1 enable samples it.
                    if (opm_cen_p1 && !wr_n)
                        state <= S_ADDR_GAP;
                end
                S_ADDR_GAP: state <= S_DATA_WR;
                S_DATA_WR: begin
                    cs_n <= 1'b0;
                    wr_n <= 1'b0;
                    a0 <= 1'b1;
                    din <= reg_data;
                    // The data write starts JT51's internal 32-P1-cycle busy
                    // interval. Hold the strobe until that P1 edge occurs.
                    if (opm_cen_p1 && !wr_n)
                        state <= S_BUSY;
                end
                S_BUSY: if (!ym_busy) begin
                    if (bass_keyon_write) begin
                        bass_keyon_write <= 1'b0;
                        state <= S_BASS_HELD;
                    end else begin
                        state <= S_CMD;
                    end
                end
                S_WAIT: if ($signed(seq_time - deadline) >= 0)
                    state <= S_CMD;
                S_CTC0: if (stream_valid) begin
                    ctc0 <= stream_data;
                    // Keep the intermediate products wide enough for the
                    // complete CTC0 * 256 * CTC3 period.
                    tick_period <= {16'd0, stream_data} * 24'd256 * {16'd0, ctc3};
                    state <= S_CMD;
                end
                S_CTC3: if (stream_valid) begin
                    ctc3 <= stream_data;
                    tick_period <= {16'd0, ctc0} * 24'd256 * {16'd0, stream_data};
                    state <= S_CMD;
                end
                S_SKIP1: if (stream_valid) state <= S_SKIP2;
                S_SKIP2: if (stream_valid) state <= S_CMD;
                    default: state <= S_CMD;
                endcase
            end
        end
    end
endmodule
