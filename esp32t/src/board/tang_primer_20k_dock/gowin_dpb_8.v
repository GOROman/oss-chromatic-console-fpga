// Tang Primer 20K (GW2A-18) byte-wide true dual-port block RAM.
//
// One GW2A DPB stores 2048 x 8 bits. Larger memories are split into
// independently-enabled DPBs and the registered read result is selected using
// the bank that was active on the preceding clock edge. The port behaviour
// intentionally matches dpramV: reads are synchronous and writes leave q
// unchanged.
module gowin_dpb_8 #(
    parameter integer ADDR_WIDTH = 13
) (
    input  wire                  clock_a,
    input  wire                  ce_a,
    input  wire [ADDR_WIDTH-1:0] address_a,
    input  wire [7:0]            data_a,
    input  wire                  wren_a,
    output wire [7:0]            q_a,

    input  wire                  clock_b,
    input  wire [ADDR_WIDTH-1:0] address_b,
    input  wire [7:0]            data_b,
    input  wire                  wren_b,
    output wire [7:0]            q_b
);
    localparam integer BANK_BITS = ADDR_WIDTH - 11;
    localparam integer BANKS = 1 << BANK_BITS;

    wire [BANKS*16-1:0] doa;
    wire [BANKS*16-1:0] dob;
    reg  [BANK_BITS-1:0] read_bank_a;
    reg  [BANK_BITS-1:0] read_bank_b;

    // dpramV gives port A priority if both ports write on the same edge.
    wire wren_b_effective = wren_b & ~wren_a;

    always @(posedge clock_a) begin
        if (ce_a && !wren_a)
            read_bank_a <= address_a[ADDR_WIDTH-1:11];
    end

    always @(posedge clock_b) begin
        if (!wren_b_effective)
            read_bank_b <= address_b[ADDR_WIDTH-1:11];
    end

    assign q_a = doa[read_bank_a*16 +: 8];
    assign q_b = dob[read_bank_b*16 +: 8];

    genvar bank;
    generate
        for (bank = 0; bank < BANKS; bank = bank + 1) begin : g_dpb
            wire select_a = address_a[ADDR_WIDTH-1:11] == bank[BANK_BITS-1:0];
            wire select_b = address_b[ADDR_WIDTH-1:11] == bank[BANK_BITS-1:0];

            DPB #(
                .READ_MODE0(1'b0),
                .READ_MODE1(1'b0),
                .WRITE_MODE0(2'b00),
                .WRITE_MODE1(2'b00),
                .BIT_WIDTH_0(8),
                .BIT_WIDTH_1(8),
                .BLK_SEL_0(3'b000),
                .BLK_SEL_1(3'b000),
                .RESET_MODE("SYNC")
            ) u_dpb (
                .DOA(doa[bank*16 +: 16]),
                .DOB(dob[bank*16 +: 16]),
                .DIA({8'd0, data_a}),
                .DIB({8'd0, data_b}),
                .BLKSELA(3'b000),
                .BLKSELB(3'b000),
                .ADA({address_a[10:0], 3'b000}),
                .ADB({address_b[10:0], 3'b000}),
                .WREA(wren_a),
                .WREB(wren_b_effective),
                .CLKA(clock_a),
                .CLKB(clock_b),
                .CEA(ce_a & select_a),
                .CEB(select_b),
                .OCEA(1'b0),
                .OCEB(1'b0),
                .RESETA(1'b0),
                .RESETB(1'b0)
            );
        end
    endgenerate
endmodule
