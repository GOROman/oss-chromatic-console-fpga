// Chromatic adapter for Ludvig Strigeus' FPGA NES core.
// NTSC iNES Mapper 0 (NROM) and Mapper 3 (CNROM).

module chromatic_nes_top (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        lcd_ready,
    input  wire        btn_a,
    input  wire        btn_b,
    input  wire        btn_select,
    input  wire        btn_start,
    input  wire        btn_up,
    input  wire        btn_down,
    input  wire        btn_left,
    input  wire        btn_right,
    output wire [15:0] audio_left,
    output wire [15:0] audio_right,
    output wire        pixel_valid,
    output wire [14:0] pixel_data,
    output wire [1:0]  lcd_mode,
    output wire        lcd_on,
    output wire        lcd_vsync,
    output wire        uvc_valid,
    output wire [17:0] uvc_data,
    output wire        uvc_line_valid,
    output wire        uvc_frame_valid,
    input  wire [22:0] display_frequency_hz
);
    localparam integer CLK_HZ = 16_777_160;
    localparam integer PPU_HZ = 5_369_318;

    reg [24:0] ce_accum;
    reg        nes_ce;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ce_accum <= 0;
            nes_ce   <= 1'b0;
        end else if (ce_accum >= CLK_HZ - PPU_HZ) begin
            ce_accum <= ce_accum - (CLK_HZ - PPU_HZ);
            nes_ce   <= 1'b1;
        end else begin
            ce_accum <= ce_accum + PPU_HZ;
            nes_ce   <= 1'b0;
        end
    end

    reg [11:0] ram_clear_addr;
    wire ram_ready = ram_clear_addr[11];
    wire nes_reset = ~reset_n | ~lcd_ready | ~ram_ready;
    wire [15:0] sample;
    wire [5:0]  color;
    wire        joypad_strobe;
    wire [1:0]  joypad_clock;
    reg  [7:0]  joypad_shift;
    reg  [1:0]  last_joypad_clock;

    // NES serial order: A, B, Select, Start, Up, Down, Left, Right.
    always @(posedge clk) begin
        last_joypad_clock <= joypad_clock;
        if (joypad_strobe)
            joypad_shift <= {btn_right, btn_left, btn_down, btn_up,
                             btn_start, btn_select, btn_b, btn_a};
        else if (last_joypad_clock[0] && !joypad_clock[0])
            joypad_shift <= {1'b1, joypad_shift[7:1]};
    end

    wire [21:0] memory_addr;
    wire        memory_read_cpu;
    wire        memory_read_ppu;
    wire        memory_write;
    wire [7:0]  memory_dout;
    reg  [7:0]  memory_din_cpu;
    reg  [7:0]  memory_din_ppu;
    wire [8:0]  cycle;
    wire [8:0]  scanline;

    reg [7:0] prg_rom [0:32767];
    reg [7:0] chr_mem [0:16383];
    reg [7:0] cpu_ram [0:2047];
    reg [7:0] ciram   [0:2047];
    reg [31:0] mapper_cfg [0:0];
    initial begin
        $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/prg.hex", prg_rom);
        $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/chr.hex", chr_mem);
        $readmemh("/Users/goroman/work/github.com/ModRetro/oss-chromatic-console-fpga/esp32t/src/rtl/NES/rom/flags.hex", mapper_cfg);
    end

    always @(posedge clk) begin
        if (!reset_n) begin
            ram_clear_addr <= 0;
        end else if (!ram_ready) begin
            cpu_ram[ram_clear_addr[10:0]] <= 8'h00;
            ciram[ram_clear_addr[10:0]] <= 8'h00;
            ram_clear_addr <= ram_clear_addr + 1'b1;
        end else begin
          if (memory_read_cpu) begin
            if (memory_addr[21:20] == 2'b00)
              memory_din_cpu <= prg_rom[memory_addr[14:0]];
            else if (memory_addr[21:11] == 11'h700)
              memory_din_cpu <= cpu_ram[memory_addr[10:0]];
            else
              memory_din_cpu <= 8'hff;
          end
          if (memory_read_ppu) begin
            if (memory_addr[21:20] == 2'b10)
              memory_din_ppu <= chr_mem[memory_addr[13:0]];
            else if (memory_addr[21:11] == 11'h600)
              memory_din_ppu <= ciram[memory_addr[10:0]];
            else
              memory_din_ppu <= 8'hff;
          end
          if (memory_write) begin
            if (memory_addr[21:11] == 11'h700)
                cpu_ram[memory_addr[10:0]] <= memory_dout;
            else if (memory_addr[21:11] == 11'h600)
                ciram[memory_addr[10:0]] <= memory_dout;
          end
        end
    end

    NES u_nes (
        .clk(clk), .reset(nes_reset), .ce(nes_ce),
        .mapper_flags(mapper_cfg[0]),
        .sample(sample), .color(color),
        .joypad_strobe(joypad_strobe), .joypad_clock(joypad_clock),
        // Controller 2 is absent; NES serial data uses 1 for a pressed button.
        .joypad_data({1'b0, joypad_shift[0]}),
        .audio_channels(5'b11111),
        .memory_addr(memory_addr),
        .memory_read_cpu(memory_read_cpu), .memory_din_cpu(memory_din_cpu),
        .memory_read_ppu(memory_read_ppu), .memory_din_ppu(memory_din_ppu),
        .memory_write(memory_write), .memory_dout(memory_dout),
        .cycle(cycle), .scanline(scanline), .dbgadr(), .dbgctr()
    );

    // The APU mixer is unipolar (0..65534), not offset-binary.  Halve and
    // centre it before feeding Chromatic's signed PCM path.  Merely flipping
    // the MSB creates a full-scale discontinuity whenever DPCM crosses 32768.
    wire signed [16:0] centred_sample =
        $signed({1'b0, sample}) - 17'sd32768;
    wire [15:0] signed_sample = centred_sample >>> 1;
    assign audio_left  = signed_sample;
    assign audio_right = signed_sample;

    wire raw_pixel_valid;
    wire [14:0] raw_pixel_data;
    wire [1:0] raw_lcd_mode;
    wire raw_lcd_vsync;
    nes_video_adapter u_video (
        .clk(clk), .reset(nes_reset), .ppu_ce(nes_ce),
        .cycle(cycle), .scanline(scanline), .color(color),
        .pixel_valid(raw_pixel_valid), .pixel_data(raw_pixel_data),
        .lcd_mode(raw_lcd_mode), .lcd_vsync(raw_lcd_vsync)
    );
    nes_video_pacer u_video_pacer (
        .clk(clk), .reset(nes_reset),
        .in_valid(raw_pixel_valid), .in_pixel(raw_pixel_data),
        .in_vsync(raw_lcd_vsync),
        .lcd_on_in(~nes_reset),
        .display_frequency_hz(display_frequency_hz),
        .out_valid(pixel_valid), .out_pixel(pixel_data),
        .out_mode(lcd_mode), .out_vsync(lcd_vsync),
        .out_lcd_on(lcd_on)
    );
    nes_uvc_native u_uvc_native (
        .clk(clk), .reset(nes_reset), .ppu_ce(nes_ce),
        .cycle(cycle), .scanline(scanline), .color(color),
        .valid(uvc_valid), .data(uvc_data),
        .line_valid(uvc_line_valid), .frame_valid(uvc_frame_valid)
    );
endmodule
