module fm_song_rom (
    input  wire        clk,
    input  wire [16:0] addr,
    input  wire        req_toggle,
    output reg  [7:0]  data,
    output reg         done_toggle
);
    `include "song_meta.vh"

    reg [7:0] mem [0:SONG_PACKED_BYTES-1];
    reg req_seen;

    initial begin
        req_seen = 1'b0;
        done_toggle = 1'b0;
        data = 8'd0;
        $readmemh("music/song_lzss.hex", mem);
    end

    always @(posedge clk) begin
        if (req_toggle != req_seen) begin
            req_seen <= req_toggle;
            data <= addr < SONG_PACKED_BYTES ? mem[addr] : 8'd0;
            done_toggle <= req_toggle;
        end
    end
endmodule
