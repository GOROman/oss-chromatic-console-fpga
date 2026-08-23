module adpcm_event_rom (
    input  wire        clk,
    input  wire [9:0]  addr,
    output reg  [39:0] data
);
    reg [39:0] mem [0:723];
    initial begin
        data = 40'd0;
        $readmemh("music/bos_adpcm_events.hex", mem);
    end
    always @(posedge clk)
        data <= mem[addr];
endmodule
