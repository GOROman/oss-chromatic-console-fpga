// Tang Primer 20K Game Boy core synthesis and activity smoke test.
//
// The cartridge bus returns open-bus data in this stage.  LEDs expose enough
// state to prove that reset released and that the core is requesting ROM data
// and producing LCD timing before DDR3 and HDMI are connected.

module tang_primer_20k_dock_core_smoke_top (
    input  wire       clk_27mhz,
    input  wire       key_n,
    input  wire       key_s1_n,
    input  wire       key_s2_n,
    input  wire       key_s3_n,
    input  wire       key_s4_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire       pa_en,
    output wire       hp_din,
    output wire       hp_ws,
    output wire       hp_bck,
    output wire [3:0] led_n,
    output wire       tmds_clk_p,
    output wire [2:0] tmds_data_p
);
    localparam [31:0] CE_2X_INCREMENT = 32'd2668799779;

    wire core_clk;
    CLKDIV u_core_div (
        .RESETN(key_n),
        .HCLKIN(clk_27mhz),
        .CLKOUT(core_clk),
        .CALIB(1'b1)
    );
    defparam u_core_div.DIV_MODE = "2";
    defparam u_core_div.GSREN = "false";

    reg [15:0] reset_delay = 16'd0;
    always @(posedge core_clk or negedge key_n) begin
        if (!key_n)
            reset_delay <= 16'd0;
        else if (reset_delay != 16'hffff)
            reset_delay <= reset_delay + 1'b1;
    end
    wire loader_ready;
    wire loader_error;
    wire loader_activity;
    wire loader_reset;
    reg [1:0] loader_ready_sync = 2'b00;
    always @(posedge core_clk) begin
        if (loader_reset)
            loader_ready_sync <= 2'b00;
        else
            loader_ready_sync <= {loader_ready_sync[0], loader_ready};
    end
    wire core_reset = (reset_delay != 16'hffff) || !loader_ready_sync[1];

    reg [31:0] ce_accumulator = 32'd0;
    reg        ce_phase = 1'b0;
    wire [32:0] ce_sum = {1'b0, ce_accumulator} + CE_2X_INCREMENT;
    wire ce_2x = ce_sum[32] && !core_reset;
    wire ce = ce_2x && ce_phase;

    always @(posedge core_clk) begin
        if (core_reset) begin
            ce_accumulator <= 32'd0;
            ce_phase <= 1'b0;
        end else begin
            ce_accumulator <= ce_sum[31:0];
            if (ce_2x)
                ce_phase <= ~ce_phase;
        end
    end

    wire [14:0] cart_addr;
    wire        cart_a15;
    wire        cart_rd;
    wire        cart_wr;
    wire [7:0]  cart_write_data;
    wire        cart_oe = cart_rd;
    wire [7:0]  rom_read_data;
    reg  [1:0]  mbc1_rom_bank = 2'd1;
    wire [15:0] rom_read_addr = cart_addr[14]
        ? {mbc1_rom_bank, cart_addr[13:0]}
        : {2'b00, cart_addr[13:0]};

    always @(posedge core_clk) begin
        if (core_reset)
            mbc1_rom_bank <= 2'd1;
        else if (cart_wr && !cart_a15 && (cart_addr[14:13] == 2'b01))
            mbc1_rom_bank <= (cart_write_data[1:0] == 2'd0)
                ? 2'd1 : cart_write_data[1:0];
    end

    wire        lcd_clkena;
    wire [14:0] lcd_data;
    wire [1:0]  lcd_data_gb;
    wire [1:0]  lcd_mode;
    wire        lcd_on;
    wire        lcd_vsync;
    wire        boot_rom_enabled;
    wire [15:0] audio_l;
    wire [15:0] audio_r;
    wire [15:0] debug_cpu_pc;
    wire [15:0] debug_cpu_sp;
    wire [15:0] debug_cpu_af;
    wire [15:0] debug_cpu_bus_addr;
    wire [7:0]  debug_cpu_bus_data;
    wire [103:0] debug_apu_regs;
    wire [1:0] joy_p54;
    reg  [3:0] joy_din = 4'hf;

    // Core-board keys are active-low. Synchronize them into the Game Boy
    // clock domain before forming the P14/P15 joypad matrix response.
    (* async_reg = "true" *) reg [3:0] keys_meta = 4'hf;
    (* async_reg = "true" *) reg [3:0] keys_sync = 4'hf;
    always @(posedge core_clk) begin
        keys_meta <= {key_s1_n, key_s2_n, key_s3_n, key_s4_n};
        keys_sync <= keys_meta;
        case (joy_p54)
            // Both rows selected: combine direction and button contacts.
            2'b00: joy_din <= {2'b11, keys_sync[2], keys_sync[1]} &
                              {keys_sync[3], 2'b11, keys_sync[0]};
            // P15 button row: START, SELECT, B, A.
            2'b01: joy_din <= {keys_sync[3], 2'b11, keys_sync[0]};
            // P14 direction row: DOWN, UP, LEFT, RIGHT.
            2'b10: joy_din <= {2'b11, keys_sync[2], keys_sync[1]};
            default: joy_din <= 4'hf;
        endcase
    end

    gb #(
        .SKIP_BOOT(1'b0),
        .USE_GOWIN_BSRAM(1'b1)
    ) u_gameboy (
        .reset(core_reset),
        .clk_sys(core_clk),
        .ce(ce),
        .ce_2x(ce_2x),

        .isGBC(1'b1),
        .real_cgb_boot(1'b0),
        .paletteOff(1'b0),
        .customPaletteEna(1'b0),
        .paletteBGIn(64'd0),
        .paletteOBJ0In(64'd0),
        .paletteOBJ1In(64'd0),
        .gbc_mode(),
        .gpd(),

        .ext_bus_addr(cart_addr),
        .ext_bus_a15(cart_a15),
        .cart_rd(cart_rd),
        .cart_wr(cart_wr),
        .cart_do(rom_read_data),
        .cart_di(cart_write_data),
        .cart_oe(cart_oe),
        .TSTATEo(),
        .TSTATE1(),
        .TSTATE2(),
        .TSTATE3(),
        .TSTATE4(),

        .IR_RX(1'b1),
        .IR_LED(),
        .nCS(),

        .cgb_boot_download(1'b0),
        .dmg_boot_download(1'b0),
        .ioctl_wr(1'b0),
        .ioctl_addr(25'd0),
        .ioctl_dout(16'd0),
        .boot_gba_en(1'b0),
        .fast_boot_en(1'b1),

        .audio_l(audio_l),
        .audio_r(audio_r),
        .debug_cpu_pc(debug_cpu_pc),
        .debug_cpu_sp(debug_cpu_sp),
        .debug_cpu_af(debug_cpu_af),
        .debug_cpu_bus_addr(debug_cpu_bus_addr),
        .debug_cpu_bus_data(debug_cpu_bus_data),
        .debug_apu_regs(debug_apu_regs),
        .megaduck(1'b0),

        .lcd_clkena(lcd_clkena),
        .lcd_data(lcd_data),
        .lcd_data_gb(lcd_data_gb),
        .lcd_mode(lcd_mode),
        .lcd_on(lcd_on),
        .lcd_vsync(lcd_vsync),

        .joy_p54(joy_p54),
        .joy_din(joy_din),
        .speed(),
        .DMA_on(),
        .hdma_active(),
        .cpu_stop(),
        .cpu_halt(),

        .gg_reset(core_reset),
        .gg_en(1'b0),
        .gg_code(129'd0),
        .gg_available(),

        .sc_int_clock2(),
        .serial_clk_in(1'b1),
        .serial_clk_out(),
        .serial_data_in(1'b1),
        .serial_data_out(),
        .boot_rom_enabled(boot_rom_enabled),

        .increaseSSHeaderCount(1'b0),
        .cart_ram_size(8'd0),
        .save_state(1'b0),
        .load_state(1'b0),
        .savestate_number(2'd0),
        .sleep_savestate(),
        .SaveStateExt_Din(),
        .SaveStateExt_Adr(),
        .SaveStateExt_wren(),
        .SaveStateExt_rst(),
        .SaveStateExt_Dout(64'd0),
        .SaveStateExt_load(),
        .Savestate_CRAMAddr(),
        .Savestate_CRAMRWrEn(),
        .Savestate_CRAMWriteData(),
        .Savestate_CRAMReadData(8'hff),
        .SAVE_out_Din(),
        .SAVE_out_Dout(64'd0),
        .SAVE_out_Adr(),
        .SAVE_out_rnw(),
        .SAVE_out_ena(),
        .SAVE_out_be(),
        .SAVE_out_done(1'b1),
        .lcd_on_int(),
        .lcd_off_overwrite(),
        .rewind_on(1'b0),
        .rewind_active(1'b0)
    );

    wire [15:0] rom_write_addr;
    wire [7:0]  rom_write_data;
    wire        rom_write_enable;
    wire [7:0]  rom_write_readback;

    // Reset the loader once after FPGA configuration, but keep its ROM-ready
    // state across S0. S0 is reserved for resetting only the Game Boy core.
    reg [3:0] loader_reset_count = 4'hf;
    always @(posedge clk_27mhz) begin
        if (loader_reset_count != 4'd0)
            loader_reset_count <= loader_reset_count - 1'b1;
    end
    assign loader_reset = (loader_reset_count != 4'd0);

    uart_rom_loader #(
        .CLOCK_HZ(27000000),
        .BAUD(115200),
        .ROM_BYTES(65536)
    ) u_rom_loader (
        .clk(clk_27mhz),
        .reset(loader_reset),
        .uart_rx(uart_rx),
        .uart_tx(uart_tx),
        .rom_write_addr(rom_write_addr),
        .rom_write_data(rom_write_data),
        .rom_write_enable(rom_write_enable),
        .rom_ready(loader_ready),
        .crc_error(loader_error),
        .activity(loader_activity)
    );

    // The GW2A-18 has 46 BSRAMs. A 32 KiB ROM leaves exactly enough room
    // for the full 16 KiB CGB VRAM and 32 KiB CGB WRAM. The UART protocol
    // still transfers/pads 64 KiB, but the upper half is deliberately ignored.
    dpramV #(.addr_width(15), .data_width(8)) u_cartridge_rom (
        .clock_a(clk_27mhz), .ce_a(1'b1),
        .address_a(rom_write_addr[14:0]), .data_a(rom_write_data),
        .wren_a(rom_write_enable && !rom_write_addr[15]), .q_a(rom_write_readback),
        .clock_b(core_clk), .address_b(rom_read_addr[14:0]),
        .data_b(8'd0), .wren_b(1'b0), .q_b(rom_read_data)
    );

    wire signed [15:0] audio_l_signed = audio_l;
    wire signed [15:0] audio_r_signed = audio_r;
    wire [15:0] dac_left = audio_l_signed >>> 2;
    wire [15:0] dac_right = audio_r_signed >>> 2;
    assign pa_en = loader_ready_sync[1] && !core_reset;

    pt8211_stereo u_dock_dac (
        .clk(clk_27mhz),
        .reset(core_reset),
        .left_sample(dac_left),
        .right_sample(dac_right),
        .hp_bck(hp_bck),
        .hp_ws(hp_ws),
        .hp_din(hp_din)
    );

    reg [23:0] heartbeat = 24'd0;
    reg [21:0] cart_reads = 22'd0;
    reg        vsync_seen = 1'b0;
    reg        program_seen = 1'b0;
    reg        lcd_vsync_d = 1'b0;

    always @(posedge core_clk) begin
        if (core_reset) begin
            heartbeat <= 24'd0;
            cart_reads <= 22'd0;
            vsync_seen <= 1'b0;
            program_seen <= 1'b0;
            lcd_vsync_d <= 1'b0;
        end else begin
            heartbeat <= heartbeat + 1'b1;
            lcd_vsync_d <= lcd_vsync;
            if (ce && cart_rd)
                cart_reads <= cart_reads + 1'b1;
            if (ce && cart_rd && (cart_addr >= 15'h0150) &&
                (cart_addr <= 15'h018e))
                program_seen <= 1'b1;
            if (lcd_vsync && !lcd_vsync_d)
                vsync_seen <= ~vsync_seen;
        end
    end

    // Active-low LEDs: heartbeat, loader activity, CRC error, ROM ready.
    assign led_n = ~{loader_ready, loader_error, loader_activity, heartbeat[23]};

    // A small ROM-only DMG program.  It builds a checkerboard tile, enables
    // the background, and continuously scrolls it.  No commercial ROM or
    // Nintendo logo data is included.
    function automatic [7:0] test_rom_data(input [14:0] address);
        begin
            test_rom_data = 8'h00;
            case (address)
                15'h0000: test_rom_data = 8'hc3; // JP $0100
                15'h0001: test_rom_data = 8'h00;
                15'h0002: test_rom_data = 8'h01;
                15'h0100: test_rom_data = 8'hc3; // JP $0150
                15'h0101: test_rom_data = 8'h50;
                15'h0102: test_rom_data = 8'h01;
                15'h0150: test_rom_data = 8'hf3; // DI
                15'h0151: test_rom_data = 8'h31; // LD SP,$fffe
                15'h0152: test_rom_data = 8'hfe;
                15'h0153: test_rom_data = 8'hff;
                15'h0154: test_rom_data = 8'haf; // XOR A
                15'h0155: test_rom_data = 8'he0; // LDH ($40),A
                15'h0156: test_rom_data = 8'h40;
                15'h0157: test_rom_data = 8'h3e; // LD A,$e4
                15'h0158: test_rom_data = 8'he4;
                15'h0159: test_rom_data = 8'he0; // LDH ($47),A
                15'h015a: test_rom_data = 8'h47;
                15'h015b: test_rom_data = 8'h21; // LD HL,$8000
                15'h015c: test_rom_data = 8'h00;
                15'h015d: test_rom_data = 8'h80;
                15'h015e: test_rom_data = 8'h06; // LD B,8
                15'h015f: test_rom_data = 8'h08;
                15'h0160: test_rom_data = 8'h3e; // tile: LD A,$aa
                15'h0161: test_rom_data = 8'haa;
                15'h0162: test_rom_data = 8'h22; // LD (HL+),A
                15'h0163: test_rom_data = 8'h3e; // LD A,$55
                15'h0164: test_rom_data = 8'h55;
                15'h0165: test_rom_data = 8'h22; // LD (HL+),A
                15'h0166: test_rom_data = 8'h05; // DEC B
                15'h0167: test_rom_data = 8'h20; // JR NZ,tile
                15'h0168: test_rom_data = 8'hf7;
                15'h0169: test_rom_data = 8'h21; // LD HL,$9800
                15'h016a: test_rom_data = 8'h00;
                15'h016b: test_rom_data = 8'h98;
                15'h016c: test_rom_data = 8'h01; // LD BC,$0400
                15'h016d: test_rom_data = 8'h00;
                15'h016e: test_rom_data = 8'h04;
                15'h016f: test_rom_data = 8'haf; // XOR A
                15'h0170: test_rom_data = 8'h22; // map: LD (HL+),A
                15'h0171: test_rom_data = 8'h0b; // DEC BC
                15'h0172: test_rom_data = 8'h78; // LD A,B
                15'h0173: test_rom_data = 8'hb1; // OR C
                15'h0174: test_rom_data = 8'h20; // JR NZ,map
                15'h0175: test_rom_data = 8'hf9; // Repeat through XOR A at $016f
                15'h0176: test_rom_data = 8'haf; // XOR A
                15'h0177: test_rom_data = 8'he0; // LDH ($42),A
                15'h0178: test_rom_data = 8'h42;
                15'h0179: test_rom_data = 8'he0; // LDH ($43),A
                15'h017a: test_rom_data = 8'h43;
                15'h017b: test_rom_data = 8'h3e; // LD A,$91
                15'h017c: test_rom_data = 8'h91;
                15'h017d: test_rom_data = 8'he0; // LDH ($40),A
                15'h017e: test_rom_data = 8'h40;
                15'h017f: test_rom_data = 8'h06; // LD B,0
                15'h0180: test_rom_data = 8'h00;
                15'h0181: test_rom_data = 8'h78; // scroll: LD A,B
                15'h0182: test_rom_data = 8'he0; // LDH ($43),A
                15'h0183: test_rom_data = 8'h43;
                15'h0184: test_rom_data = 8'h04; // INC B
                15'h0185: test_rom_data = 8'h11; // LD DE,$1fff
                15'h0186: test_rom_data = 8'hff;
                15'h0187: test_rom_data = 8'h1f;
                15'h0188: test_rom_data = 8'h1b; // delay: DEC DE
                15'h0189: test_rom_data = 8'h7a; // LD A,D
                15'h018a: test_rom_data = 8'hb3; // OR E
                15'h018b: test_rom_data = 8'h20; // JR NZ,delay
                15'h018c: test_rom_data = 8'hfb;
                15'h018d: test_rom_data = 8'h18; // JR scroll
                15'h018e: test_rom_data = 8'hf2;
                default:  test_rom_data = 8'h00;
            endcase
        end
    endfunction

    reg [14:0] frame_write_addr = 15'd0;
    wire frame_write = lcd_clkena && (frame_write_addr < 15'd23040);
    reg [7:0] frame_write_x = 8'd0;
    reg [7:0] frame_write_y = 8'd0;

    // BSRAM is fully occupied by the 32 KiB cartridge, CGB VRAM/WRAM and
    // framebuffer. Preserve full 160x144 detail by storing a 2-bit palette
    // index per pixel, and keep four real RGB555 colors for every scanline in
    // distributed RAM. Colors beyond four on one line are mapped to the
    // closest of the four captured colors.
    reg [14:0] line_color0 = 15'd0;
    reg [14:0] line_color1 = 15'd0;
    reg [14:0] line_color2 = 15'd0;
    reg [14:0] line_color3 = 15'd0;
    reg [3:0] line_color_valid = 4'd0;
    reg        line_palette_write = 1'b0;
    reg [9:0]  line_palette_write_addr = 10'd0;
    reg [14:0] line_palette_write_data = 15'd0;

    reg [1:0] frame_color_index;
    always @* begin
        if (frame_write_x == 8'd0 || lcd_data == line_color0)
            frame_color_index = 2'd0;
        else if (line_color_valid[1] && lcd_data == line_color1)
            frame_color_index = 2'd1;
        else if (line_color_valid[2] && lcd_data == line_color2)
            frame_color_index = 2'd2;
        else if (line_color_valid[3] && lcd_data == line_color3)
            frame_color_index = 2'd3;
        else if (!line_color_valid[1])
            frame_color_index = 2'd1;
        else if (!line_color_valid[2])
            frame_color_index = 2'd2;
        else if (!line_color_valid[3])
            frame_color_index = 2'd3;
        else
            // Keep the overflow path tiny enough for the GW2A-18. The first
            // four distinct colors remain exact; additional colors select one
            // of those entries using the blue/green high bits.
            frame_color_index = {lcd_data[14], lcd_data[9]};
    end

    always @(posedge core_clk) begin
        line_palette_write <= 1'b0;
        if (core_reset || (lcd_vsync && !lcd_vsync_d)) begin
            frame_write_addr <= 15'd0;
            frame_write_x <= 8'd0;
            frame_write_y <= 8'd0;
            line_color_valid <= 4'd0;
        end else if (frame_write) begin
            frame_write_addr <= frame_write_addr + 1'b1;
            if (frame_write_x == 8'd0) begin
                line_color0 <= lcd_data;
                line_color_valid <= 4'b0001;
                line_palette_write <= 1'b1;
                line_palette_write_addr <= {frame_write_y, 2'd0};
                line_palette_write_data <= lcd_data;
            end else if (!line_color_valid[1] && lcd_data != line_color0) begin
                line_color1 <= lcd_data;
                line_color_valid[1] <= 1'b1;
                line_palette_write <= 1'b1;
                line_palette_write_addr <= {frame_write_y, 2'd1};
                line_palette_write_data <= lcd_data;
            end else if (!line_color_valid[2] && lcd_data != line_color0 &&
                         lcd_data != line_color1) begin
                line_color2 <= lcd_data;
                line_color_valid[2] <= 1'b1;
                line_palette_write <= 1'b1;
                line_palette_write_addr <= {frame_write_y, 2'd2};
                line_palette_write_data <= lcd_data;
            end else if (!line_color_valid[3] && lcd_data != line_color0 &&
                         lcd_data != line_color1 && lcd_data != line_color2) begin
                line_color3 <= lcd_data;
                line_color_valid[3] <= 1'b1;
                line_palette_write <= 1'b1;
                line_palette_write_addr <= {frame_write_y, 2'd3};
                line_palette_write_data <= lcd_data;
            end

            if (frame_write_x == 8'd159) begin
                frame_write_x <= 8'd0;
                frame_write_y <= frame_write_y + 1'b1;
                line_color_valid <= 4'd0;
            end else begin
                frame_write_x <= frame_write_x + 1'b1;
            end
        end
    end

    wire serial_clk;
    wire pixel_clk;
    wire video_pll_lock;
    // Preserve the HDMI scan position across S0 to avoid a display re-sync.
    wire video_reset = ~video_pll_lock;

    rPLL u_video_pll (
        .CLKOUT(serial_clk), .LOCK(video_pll_lock),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk_27mhz), .CLKFB(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0), .PSDA(4'b0),
        .DUTYDA(4'b0), .FDLY(4'b0)
    );
    defparam u_video_pll.FCLKIN = "27";
    defparam u_video_pll.DYN_IDIV_SEL = "false";
    defparam u_video_pll.IDIV_SEL = 3;
    defparam u_video_pll.DYN_FBDIV_SEL = "false";
    defparam u_video_pll.FBDIV_SEL = 54;
    defparam u_video_pll.DYN_ODIV_SEL = "false";
    defparam u_video_pll.ODIV_SEL = 2;
    defparam u_video_pll.PSDA_SEL = "0000";
    defparam u_video_pll.DYN_DA_EN = "true";
    defparam u_video_pll.DUTYDA_SEL = "1000";
    defparam u_video_pll.CLKFB_SEL = "internal";
    defparam u_video_pll.CLKOUT_BYPASS = "false";
    defparam u_video_pll.CLKOUTD_BYPASS = "false";
    defparam u_video_pll.DEVICE = "GW2A-18C";

    CLKDIV u_pixel_div (
        .RESETN(~video_reset), .HCLKIN(serial_clk),
        .CLKOUT(pixel_clk), .CALIB(1'b1)
    );
    defparam u_pixel_div.DIV_MODE = "5";
    defparam u_pixel_div.GSREN = "false";

    // Use the packetizer's own coordinates so RGB generation cannot acquire
    // a persistent horizontal offset when the HDMI PLL leaves reset.
    wire [10:0] h_count;
    wire [9:0]  v_count;

    wire hdmi_active = (h_count < 11'd1280) && (v_count < 10'd720);
    wire hdmi_hsync = (h_count >= 11'd1390) && (h_count < 11'd1430);
    wire hdmi_vsync = (v_count >= 10'd725) && (v_count < 10'd730);
    wire game_region = (h_count >= 11'd320) && (h_count < 11'd960) &&
                       (v_count >= 10'd72) && (v_count < 10'd648);
    wire border_region = hdmi_active &&
                         (((h_count >= 11'd316) && (h_count < 11'd320) &&
                           (v_count >= 10'd68) && (v_count < 10'd652)) ||
                          ((h_count >= 11'd960) && (h_count < 11'd964) &&
                           (v_count >= 10'd68) && (v_count < 10'd652)) ||
                          ((v_count >= 10'd68) && (v_count < 10'd72) &&
                           (h_count >= 11'd316) && (h_count < 11'd964)) ||
                          ((v_count >= 10'd648) && (v_count < 10'd652) &&
                           (h_count >= 11'd316) && (h_count < 11'd964)));

    wire [9:0] scaled_x = (h_count - 11'd320) >> 2;
    wire [8:0] scaled_y = (v_count - 10'd72) >> 2;
    wire [14:0] frame_read_addr = ({6'd0, scaled_y} << 7) +
                                  ({6'd0, scaled_y} << 5) + scaled_x;
    wire [14:0] frame_rgb555;
    gowin_cgb_indexed_framebuffer u_framebuffer (
        .write_clk(core_clk),
        .pixel_write(frame_write),
        .pixel_write_addr(frame_write_addr),
        .pixel_write_data(frame_color_index),
        .palette_write(line_palette_write),
        .palette_write_addr(line_palette_write_addr),
        .palette_write_data(line_palette_write_data),
        .read_clk(pixel_clk),
        .pixel_read_addr(frame_read_addr),
        .palette_read_line(scaled_y[7:0]),
        .rgb555(frame_rgb555)
    );

    // Capture a coherent debug snapshot once per Game Boy frame, then move
    // it into the HDMI pixel clock domain after the data has settled.
    reg [175:0] debug_snapshot_core = 176'd0;
    reg         debug_snapshot_toggle = 1'b0;
    always @(posedge core_clk) begin
        if (core_reset) begin
            debug_snapshot_core <= 176'd0;
            debug_snapshot_toggle <= 1'b0;
        end else if (lcd_vsync && !lcd_vsync_d) begin
            debug_snapshot_core <= {debug_apu_regs, debug_cpu_bus_data,
                                    debug_cpu_bus_addr, debug_cpu_af,
                                    debug_cpu_sp, debug_cpu_pc};
            debug_snapshot_toggle <= ~debug_snapshot_toggle;
        end
    end

    (* async_reg = "true" *) reg [1:0] debug_toggle_sync = 2'b00;
    reg debug_toggle_seen = 1'b0;
    reg [175:0] debug_snapshot_pixel = 176'd0;
    always @(posedge pixel_clk or posedge video_reset) begin
        if (video_reset) begin
            debug_toggle_sync <= 2'b00;
            debug_toggle_seen <= 1'b0;
            debug_snapshot_pixel <= 176'd0;
        end else begin
            debug_toggle_sync <= {debug_toggle_sync[0], debug_snapshot_toggle};
            if (debug_toggle_sync[1] != debug_toggle_seen) begin
                debug_snapshot_pixel <= debug_snapshot_core;
                debug_toggle_seen <= debug_toggle_sync[1];
            end
        end
    end

    wire [15:0] debug_pc_pixel = debug_snapshot_pixel[15:0];
    wire [15:0] debug_sp_pixel = debug_snapshot_pixel[31:16];
    wire [15:0] debug_af_pixel = debug_snapshot_pixel[47:32];
    wire [15:0] debug_bus_addr_pixel = debug_snapshot_pixel[63:48];
    wire [7:0]  debug_bus_data_pixel = debug_snapshot_pixel[71:64];
    wire [103:0] debug_apu_pixel = debug_snapshot_pixel[175:72];

    function automatic [7:0] hex_char(input [3:0] value);
        begin
            hex_char = (value < 4'd10) ? (8'h30 + value) : (8'h41 + value - 4'd10);
        end
    endfunction

    function automatic [4:0] font5x7(input [7:0] character, input [2:0] row);
        begin
            font5x7 = 5'b00000;
            case (character)
                "0": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b10011;3:font5x7=5'b10101;4:font5x7=5'b11001;5:font5x7=5'b10001;6:font5x7=5'b01110;default:;endcase
                "1": case(row) 0:font5x7=5'b00100;1:font5x7=5'b01100;2:font5x7=5'b00100;3:font5x7=5'b00100;4:font5x7=5'b00100;5:font5x7=5'b00100;6:font5x7=5'b01110;default:;endcase
                "2": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b00001;3:font5x7=5'b00010;4:font5x7=5'b00100;5:font5x7=5'b01000;6:font5x7=5'b11111;default:;endcase
                "3": case(row) 0:font5x7=5'b11110;1:font5x7=5'b00001;2:font5x7=5'b00001;3:font5x7=5'b01110;4:font5x7=5'b00001;5:font5x7=5'b00001;6:font5x7=5'b11110;default:;endcase
                "4": case(row) 0:font5x7=5'b00010;1:font5x7=5'b00110;2:font5x7=5'b01010;3:font5x7=5'b10010;4:font5x7=5'b11111;5:font5x7=5'b00010;6:font5x7=5'b00010;default:;endcase
                "5": case(row) 0:font5x7=5'b11111;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b11110;4:font5x7=5'b00001;5:font5x7=5'b00001;6:font5x7=5'b11110;default:;endcase
                "6": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b11110;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b01110;default:;endcase
                "7": case(row) 0:font5x7=5'b11111;1:font5x7=5'b00001;2:font5x7=5'b00010;3:font5x7=5'b00100;4:font5x7=5'b01000;5:font5x7=5'b01000;6:font5x7=5'b01000;default:;endcase
                "8": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b01110;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b01110;default:;endcase
                "9": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b01111;4:font5x7=5'b00001;5:font5x7=5'b00001;6:font5x7=5'b01110;default:;endcase
                "A": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b11111;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b10001;default:;endcase
                "B": case(row) 0:font5x7=5'b11110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b11110;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b11110;default:;endcase
                "C": case(row) 0:font5x7=5'b01111;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b10000;4:font5x7=5'b10000;5:font5x7=5'b10000;6:font5x7=5'b01111;default:;endcase
                "D": case(row) 0:font5x7=5'b11110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b10001;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b11110;default:;endcase
                "E": case(row) 0:font5x7=5'b11111;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b11110;4:font5x7=5'b10000;5:font5x7=5'b10000;6:font5x7=5'b11111;default:;endcase
                "F": case(row) 0:font5x7=5'b11111;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b11110;4:font5x7=5'b10000;5:font5x7=5'b10000;6:font5x7=5'b10000;default:;endcase
                "O": case(row) 0:font5x7=5'b01110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b10001;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b01110;default:;endcase
                "P": case(row) 0:font5x7=5'b11110;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b11110;4:font5x7=5'b10000;5:font5x7=5'b10000;6:font5x7=5'b10000;default:;endcase
                "S": case(row) 0:font5x7=5'b01111;1:font5x7=5'b10000;2:font5x7=5'b10000;3:font5x7=5'b01110;4:font5x7=5'b00001;5:font5x7=5'b00001;6:font5x7=5'b11110;default:;endcase
                "U": case(row) 0:font5x7=5'b10001;1:font5x7=5'b10001;2:font5x7=5'b10001;3:font5x7=5'b10001;4:font5x7=5'b10001;5:font5x7=5'b10001;6:font5x7=5'b01110;default:;endcase
                default: font5x7 = 5'b00000;
            endcase
        end
    endfunction

    // A 16x16 cell makes all coordinate selection power-of-two based, keeping
    // this overlay fast enough for the 74.25 MHz 720p pixel clock.
    wire debug_text_area = (h_count >= 11'd16) && (h_count < 11'd208) &&
                           (v_count >= 10'd64) && (v_count < 10'd384);
    wire [10:0] debug_text_x = h_count - 11'd16;
    wire [9:0]  debug_text_y = v_count - 10'd64;
    wire [4:0] debug_line = debug_text_y[8:4];
    wire [3:0] debug_column = debug_text_x[7:4];
    wire [2:0] debug_font_x = debug_text_x[3:1];
    wire [3:0] debug_font_y_wide = {1'b0, debug_text_y[3:1]};
    wire [2:0] debug_font_y = debug_font_y_wide[2:0];
    reg [7:0] debug_character;
    reg [7:0] debug_apu_address;
    reg [7:0] debug_apu_value;
    reg       debug_is_apu_line;
    always @* begin
        debug_character = 8'h20;
        debug_apu_address = 8'd0;
        debug_apu_value = 8'd0;
        debug_is_apu_line = 1'b0;
        case (debug_line)
            5'd0: case(debug_column) 0:debug_character="C";1:debug_character="P";2:debug_character="U";default:;endcase
            5'd1: case(debug_column) 0:debug_character="P";1:debug_character="C";3:debug_character=hex_char(debug_pc_pixel[15:12]);4:debug_character=hex_char(debug_pc_pixel[11:8]);5:debug_character=hex_char(debug_pc_pixel[7:4]);6:debug_character=hex_char(debug_pc_pixel[3:0]);default:;endcase
            5'd2: case(debug_column) 0:debug_character="S";1:debug_character="P";3:debug_character=hex_char(debug_sp_pixel[15:12]);4:debug_character=hex_char(debug_sp_pixel[11:8]);5:debug_character=hex_char(debug_sp_pixel[7:4]);6:debug_character=hex_char(debug_sp_pixel[3:0]);default:;endcase
            5'd3: case(debug_column) 0:debug_character="A";1:debug_character="F";3:debug_character=hex_char(debug_af_pixel[15:12]);4:debug_character=hex_char(debug_af_pixel[11:8]);5:debug_character=hex_char(debug_af_pixel[7:4]);6:debug_character=hex_char(debug_af_pixel[3:0]);default:;endcase
            5'd4: case(debug_column) 0:debug_character="B";1:debug_character="A";3:debug_character=hex_char(debug_bus_addr_pixel[15:12]);4:debug_character=hex_char(debug_bus_addr_pixel[11:8]);5:debug_character=hex_char(debug_bus_addr_pixel[7:4]);6:debug_character=hex_char(debug_bus_addr_pixel[3:0]);default:;endcase
            5'd5: case(debug_column) 0:debug_character="D";1:debug_character="O";3:debug_character=hex_char(debug_bus_data_pixel[7:4]);4:debug_character=hex_char(debug_bus_data_pixel[3:0]);default:;endcase
            5'd6: case(debug_column) 0:debug_character="A";1:debug_character="P";2:debug_character="U";default:;endcase
            5'd7:  begin debug_is_apu_line=1'b1; debug_apu_address=8'h10; debug_apu_value=debug_apu_pixel[7:0]; end
            5'd8:  begin debug_is_apu_line=1'b1; debug_apu_address=8'h12; debug_apu_value=debug_apu_pixel[15:8]; end
            5'd9:  begin debug_is_apu_line=1'b1; debug_apu_address=8'h14; debug_apu_value=debug_apu_pixel[23:16]; end
            5'd10: begin debug_is_apu_line=1'b1; debug_apu_address=8'h17; debug_apu_value=debug_apu_pixel[31:24]; end
            5'd11: begin debug_is_apu_line=1'b1; debug_apu_address=8'h19; debug_apu_value=debug_apu_pixel[39:32]; end
            5'd12: begin debug_is_apu_line=1'b1; debug_apu_address=8'h1a; debug_apu_value=debug_apu_pixel[47:40]; end
            5'd13: begin debug_is_apu_line=1'b1; debug_apu_address=8'h1c; debug_apu_value=debug_apu_pixel[55:48]; end
            5'd14: begin debug_is_apu_line=1'b1; debug_apu_address=8'h1e; debug_apu_value=debug_apu_pixel[63:56]; end
            5'd15: begin debug_is_apu_line=1'b1; debug_apu_address=8'h21; debug_apu_value=debug_apu_pixel[71:64]; end
            5'd16: begin debug_is_apu_line=1'b1; debug_apu_address=8'h22; debug_apu_value=debug_apu_pixel[79:72]; end
            5'd17: begin debug_is_apu_line=1'b1; debug_apu_address=8'h24; debug_apu_value=debug_apu_pixel[87:80]; end
            5'd18: begin debug_is_apu_line=1'b1; debug_apu_address=8'h25; debug_apu_value=debug_apu_pixel[95:88]; end
            5'd19: begin debug_is_apu_line=1'b1; debug_apu_address=8'h26; debug_apu_value=debug_apu_pixel[103:96]; end
            default: ;
        endcase
        if (debug_is_apu_line) begin
            case (debug_column)
                0: debug_character = hex_char(debug_apu_address[7:4]);
                1: debug_character = hex_char(debug_apu_address[3:0]);
                3: debug_character = hex_char(debug_apu_value[7:4]);
                4: debug_character = hex_char(debug_apu_value[3:0]);
                default: debug_character = 8'h20;
            endcase
        end
    end
    reg [7:0] debug_character_d = 8'h20;
    reg [2:0] debug_font_x_d = 3'd0;
    reg [2:0] debug_font_y_d = 3'd0;
    reg debug_text_cell_d = 1'b0;
    reg debug_is_apu_line_pre_d = 1'b0;
    wire [4:0] debug_glyph_d = font5x7(debug_character_d, debug_font_y_d);
    wire debug_text_pixel = debug_text_cell_d &&
                            debug_glyph_d[4 - debug_font_x_d];
    reg debug_text_pixel_d = 1'b0;
    reg debug_is_apu_line_d = 1'b0;
    always @(posedge pixel_clk) begin
        debug_character_d <= debug_character;
        debug_font_x_d <= debug_font_x;
        debug_font_y_d <= debug_font_y;
        debug_text_cell_d <= debug_text_area && (debug_font_x < 3'd5) &&
                             (debug_font_y_wide < 4'd7);
        debug_is_apu_line_pre_d <= debug_is_apu_line;
        debug_text_pixel_d <= debug_text_pixel;
        debug_is_apu_line_d <= debug_is_apu_line_pre_d;
    end

    reg game_region_d = 1'b0;
    reg game_region_d2 = 1'b0;
    reg border_region_d = 1'b0;
    reg border_region_d2 = 1'b0;
    reg status_heartbeat_d = 1'b0;
    reg status_cart_d = 1'b0;
    reg status_vsync_d = 1'b0;
    reg status_program_d = 1'b0;
    reg status_lcd_d = 1'b0;
    (* async_reg = "true" *) reg [1:0] heartbeat_sync = 2'b00;
    (* async_reg = "true" *) reg [1:0] cart_sync = 2'b00;
    (* async_reg = "true" *) reg [1:0] vsync_sync = 2'b00;
    (* async_reg = "true" *) reg [1:0] program_sync = 2'b00;
    (* async_reg = "true" *) reg [1:0] lcd_on_sync = 2'b00;
    always @(posedge pixel_clk) begin
        heartbeat_sync <= {heartbeat_sync[0], heartbeat[23]};
        cart_sync <= {cart_sync[0], cart_reads[18]};
        vsync_sync <= {vsync_sync[0], vsync_seen};
        program_sync <= {program_sync[0], program_seen};
        lcd_on_sync <= {lcd_on_sync[0], lcd_on};
        game_region_d <= game_region;
        game_region_d2 <= game_region_d;
        border_region_d <= border_region;
        border_region_d2 <= border_region_d;
        status_heartbeat_d <= (h_count < 10'd16) && (v_count < 10'd8);
        status_cart_d <= (h_count >= 10'd20) && (h_count < 10'd36) &&
                         (v_count < 10'd8);
        status_vsync_d <= (h_count >= 10'd40) && (h_count < 10'd56) &&
                          (v_count < 10'd8);
        status_program_d <= (h_count >= 10'd60) && (h_count < 10'd76) &&
                            (v_count < 10'd8);
        status_lcd_d <= (h_count >= 10'd80) && (h_count < 10'd96) &&
                        (v_count < 10'd8);
    end

    reg [7:0] hdmi_red;
    reg [7:0] hdmi_green;
    reg [7:0] hdmi_blue;
    always @* begin
        hdmi_red = 8'h08;
        hdmi_green = 8'h0c;
        hdmi_blue = 8'h18;
        if (game_region_d2) begin
            hdmi_red = {frame_rgb555[4:0], frame_rgb555[4:2]};
            hdmi_green = {frame_rgb555[9:5], frame_rgb555[9:7]};
            hdmi_blue = {frame_rgb555[14:10], frame_rgb555[14:12]};
        end else if (border_region_d2) begin
            hdmi_red = 8'h20;
            hdmi_green = 8'hd0;
            hdmi_blue = 8'hff;
        end
        if (debug_text_pixel_d) begin
            hdmi_red = debug_is_apu_line_d ? 8'hff : 8'h60;
            hdmi_green = 8'hff;
            hdmi_blue = debug_is_apu_line_d ? 8'h40 : 8'hff;
        end
        if (status_heartbeat_d) begin
            hdmi_red = heartbeat_sync[1] ? 8'h00 : 8'h18;
            hdmi_green = heartbeat_sync[1] ? 8'hff : 8'h18;
            hdmi_blue = 8'h00;
        end else if (status_cart_d) begin
            hdmi_red = 8'hff;
            hdmi_green = cart_sync[1] ? 8'hc0 : 8'h20;
            hdmi_blue = 8'h00;
        end else if (status_vsync_d) begin
            hdmi_red = 8'h00;
            hdmi_green = 8'h80;
            hdmi_blue = vsync_sync[1] ? 8'hff : 8'h30;
        end else if (status_program_d) begin
            hdmi_red = program_sync[1] ? 8'h00 : 8'hff;
            hdmi_green = program_sync[1] ? 8'hff : 8'h00;
            hdmi_blue = 8'h00;
        end else if (status_lcd_d) begin
            hdmi_red = lcd_on_sync[1] ? 8'h00 : 8'hff;
            hdmi_green = lcd_on_sync[1] ? 8'hff : 8'h00;
            hdmi_blue = lcd_on_sync[1] ? 8'hff : 8'h00;
        end
    end

    // Fractional divider: 74.25 MHz pixel clock to exactly 48 kHz average.
    // The HDMI packet picker samples the latest synchronized APU value on
    // each one-pixel-wide pulse.
    reg [26:0] hdmi_audio_phase = 27'd0;
    reg        hdmi_audio_tick = 1'b0;
    reg [15:0] hdmi_audio_l_meta = 16'd0;
    reg [15:0] hdmi_audio_l_sync = 16'd0;
    reg [15:0] hdmi_audio_r_meta = 16'd0;
    reg [15:0] hdmi_audio_r_sync = 16'd0;
    always @(posedge pixel_clk or posedge video_reset) begin
        if (video_reset) begin
            hdmi_audio_phase <= 27'd0;
            hdmi_audio_tick <= 1'b0;
            hdmi_audio_l_meta <= 16'd0;
            hdmi_audio_l_sync <= 16'd0;
            hdmi_audio_r_meta <= 16'd0;
            hdmi_audio_r_sync <= 16'd0;
        end else begin
            if (hdmi_audio_phase >= 27'd74202000) begin
                hdmi_audio_phase <= hdmi_audio_phase + 27'd48000 - 27'd74250000;
                hdmi_audio_tick <= 1'b1;
            end else begin
                hdmi_audio_phase <= hdmi_audio_phase + 27'd48000;
                hdmi_audio_tick <= 1'b0;
            end
            hdmi_audio_l_meta <= dac_left;
            hdmi_audio_l_sync <= hdmi_audio_l_meta;
            hdmi_audio_r_meta <= dac_right;
            hdmi_audio_r_sync <= hdmi_audio_r_meta;
        end
    end

    wire [15:0] hdmi_audio_sample [1:0];
    assign hdmi_audio_sample[0] = hdmi_audio_l_sync;
    assign hdmi_audio_sample[1] = hdmi_audio_r_sync;

    wire [9:0] tmds_blue;
    wire [9:0] tmds_green;
    wire [9:0] tmds_red;
    hdmi_packetizer #(
        .VIDEO_ID_CODE(4),
        .DVI_OUTPUT(1'b0),
        .VIDEO_REFRESH_RATE(60.0),
        .AUDIO_RATE(48000),
        .AUDIO_BIT_WIDTH(16),
        .VENDOR_NAME({"GOROman", 8'd0}),
        .PRODUCT_DESCRIPTION({"Chromatic Tang", 16'd0})
    ) u_hdmi_packetizer (
        .clk_pixel(pixel_clk),
        .clk_audio(hdmi_audio_tick),
        .reset(video_reset),
        .rgb({hdmi_red, hdmi_green, hdmi_blue}),
        .audio_sample_word(hdmi_audio_sample),
        .tmds_symbol_b(tmds_blue),
        .tmds_symbol_g(tmds_green),
        .tmds_symbol_r(tmds_red),
        .cx(h_count),
        .cy(v_count)
    );
    tmds_serializer u_ser_b (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_blue), .serial_out(tmds_data_p[0])
    );
    tmds_serializer u_ser_g (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_green), .serial_out(tmds_data_p[1])
    );
    tmds_serializer u_ser_r (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(tmds_red), .serial_out(tmds_data_p[2])
    );
    tmds_serializer u_ser_clk (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(video_reset),
        .symbol(10'b0000011111), .serial_out(tmds_clk_p)
    );

    wire unused = &{1'b0, cart_addr, cart_a15, cart_wr, cart_write_data,
                    lcd_clkena, lcd_data, lcd_data_gb, lcd_mode, lcd_on,
                    frame_rgb555};
endmodule

// Dock audio DAC (PT8211-compatible, 16-bit stereo, MSB first).
// Generate a 1.5 MHz bit clock from clk27 without consuming another PLL.
module pt8211_stereo (
    input  wire        clk,
    input  wire        reset,
    input  wire [15:0] left_sample,
    input  wire [15:0] right_sample,
    output reg         hp_din,
    output reg         hp_ws,
    output reg         hp_bck
);
    reg [3:0]  divider = 4'd0;
    reg [4:0]  bit_count = 5'd0;
    reg        sample_request = 1'b0;
    reg        sample_request_d = 1'b0;
    reg [15:0] shift_data = 16'd0;

    always @(posedge clk) begin
        if (reset) begin
            divider <= 4'd0;
            bit_count <= 5'd0;
            sample_request <= 1'b0;
            sample_request_d <= 1'b0;
            shift_data <= 16'd0;
            hp_din <= 1'b0;
            hp_ws <= 1'b0;
            hp_bck <= 1'b0;
        end else if (divider == 4'd8) begin
            divider <= 4'd0;
            hp_bck <= ~hp_bck;

            // Update serial state immediately before each rising BCK edge.
            if (!hp_bck) begin
                bit_count <= bit_count + 1'b1;
                sample_request <= (bit_count == 5'd0) ||
                                  (bit_count == 5'd16);
                sample_request_d <= sample_request;
                shift_data <= sample_request_d
                    ? ((bit_count < 5'd16) ? left_sample : right_sample)
                    : {shift_data[14:0], 1'b0};
                hp_din <= shift_data[15];

                if (bit_count == 5'd3)
                    hp_ws <= 1'b0;
                else if (bit_count == 5'd19)
                    hp_ws <= 1'b1;
            end
        end else begin
            divider <= divider + 1'b1;
        end
    end
endmodule

module uart_rom_loader #(
    parameter integer CLOCK_HZ = 27000000,
    parameter integer BAUD = 115200,
    parameter integer ROM_BYTES = 65536
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        uart_rx,
    output wire        uart_tx,
    output reg  [15:0] rom_write_addr,
    output reg  [7:0]  rom_write_data,
    output reg         rom_write_enable,
    output reg         rom_ready,
    output reg         crc_error,
    output reg         activity
);
    localparam integer CLKS_PER_BIT = CLOCK_HZ / BAUD;
    localparam integer HALF_BIT_CLKS = CLKS_PER_BIT / 2;

    localparam [2:0] RX_IDLE  = 3'd0;
    localparam [2:0] RX_START = 3'd1;
    localparam [2:0] RX_DATA  = 3'd2;
    localparam [2:0] RX_STOP  = 3'd3;

    (* async_reg = "true" *) reg [1:0] rx_sync = 2'b11;
    reg [2:0]  rx_state = RX_IDLE;
    reg [15:0] rx_clock_count = 16'd0;
    reg [2:0]  rx_bit_index = 3'd0;
    reg [7:0]  rx_shift = 8'h00;
    reg [7:0]  rx_byte = 8'h00;
    reg        rx_valid = 1'b0;

    always @(posedge clk) begin
        rx_sync <= {rx_sync[0], uart_rx};
        rx_valid <= 1'b0;
        if (reset) begin
            rx_state <= RX_IDLE;
            rx_clock_count <= 16'd0;
            rx_bit_index <= 3'd0;
            rx_shift <= 8'h00;
            rx_byte <= 8'h00;
            rx_valid <= 1'b0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (!rx_sync[1]) begin
                        rx_clock_count <= HALF_BIT_CLKS - 1;
                        rx_state <= RX_START;
                    end
                end
                RX_START: begin
                    if (rx_clock_count != 0)
                        rx_clock_count <= rx_clock_count - 1'b1;
                    else if (!rx_sync[1]) begin
                        rx_clock_count <= CLKS_PER_BIT - 1;
                        rx_bit_index <= 3'd0;
                        rx_state <= RX_DATA;
                    end else begin
                        rx_state <= RX_IDLE;
                    end
                end
                RX_DATA: begin
                    if (rx_clock_count != 0)
                        rx_clock_count <= rx_clock_count - 1'b1;
                    else begin
                        rx_shift[rx_bit_index] <= rx_sync[1];
                        rx_clock_count <= CLKS_PER_BIT - 1;
                        if (rx_bit_index == 3'd7)
                            rx_state <= RX_STOP;
                        else
                            rx_bit_index <= rx_bit_index + 1'b1;
                    end
                end
                RX_STOP: begin
                    if (rx_clock_count != 0)
                        rx_clock_count <= rx_clock_count - 1'b1;
                    else begin
                        if (rx_sync[1]) begin
                            rx_byte <= rx_shift;
                            rx_valid <= 1'b1;
                        end
                        rx_state <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    function automatic [31:0] crc32_byte(
        input [31:0] crc_in,
        input [7:0] data_in
    );
        integer bit_number;
        reg [31:0] crc_value;
        begin
            crc_value = crc_in ^ {24'd0, data_in};
            for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1)
                crc_value = crc_value[0]
                    ? ((crc_value >> 1) ^ 32'hedb88320)
                    : (crc_value >> 1);
            crc32_byte = crc_value;
        end
    endfunction

    localparam [2:0] LOAD_MAGIC = 3'd0;
    localparam [2:0] LOAD_DATA  = 3'd1;
    localparam [2:0] LOAD_CRC0  = 3'd2;
    localparam [2:0] LOAD_CRC1  = 3'd3;
    localparam [2:0] LOAD_CRC2  = 3'd4;
    localparam [2:0] LOAD_CRC3  = 3'd5;

    reg [2:0] load_state = LOAD_MAGIC;
    reg [1:0] magic_index = 2'd0;
    reg [15:0] byte_count = 16'd0;
    reg [31:0] running_crc = 32'hffffffff;
    reg [31:0] expected_crc = 32'd0;
    reg [7:0] tx_data = 8'h00;
    reg tx_start = 1'b0;

    always @(posedge clk) begin
        rom_write_enable <= 1'b0;
        tx_start <= 1'b0;
        if (reset) begin
            load_state <= LOAD_MAGIC;
            magic_index <= 2'd0;
            byte_count <= 16'd0;
            running_crc <= 32'hffffffff;
            expected_crc <= 32'd0;
            rom_write_addr <= 16'd0;
            rom_write_data <= 8'd0;
            rom_write_enable <= 1'b0;
            rom_ready <= 1'b0;
            crc_error <= 1'b0;
            activity <= 1'b0;
            tx_data <= 8'h00;
            tx_start <= 1'b0;
        end else if (rx_valid) begin
            activity <= ~activity;
            case (load_state)
                LOAD_MAGIC: begin
                    case (magic_index)
                        2'd0: magic_index <= (rx_byte == 8'h47) ? 2'd1 : 2'd0; // G
                        2'd1: magic_index <= (rx_byte == 8'h42) ? 2'd2 :
                                                  ((rx_byte == 8'h47) ? 2'd1 : 2'd0); // B
                        2'd2: magic_index <= (rx_byte == 8'h36) ? 2'd3 :
                                                  ((rx_byte == 8'h47) ? 2'd1 : 2'd0); // 6
                        default: begin
                            if (rx_byte == 8'h34) begin // 4
                                load_state <= LOAD_DATA;
                                magic_index <= 2'd0;
                                byte_count <= 16'd0;
                                running_crc <= 32'hffffffff;
                                rom_ready <= 1'b0;
                                crc_error <= 1'b0;
                            end else begin
                                magic_index <= (rx_byte == 8'h47) ? 2'd1 : 2'd0;
                            end
                        end
                    endcase
                end
                LOAD_DATA: begin
                    rom_write_addr <= byte_count;
                    rom_write_data <= rx_byte;
                    rom_write_enable <= 1'b1;
                    running_crc <= crc32_byte(running_crc, rx_byte);
                    if (byte_count == ROM_BYTES - 1)
                        load_state <= LOAD_CRC0;
                    else
                        byte_count <= byte_count + 1'b1;
                end
                LOAD_CRC0: begin
                    expected_crc[7:0] <= rx_byte;
                    load_state <= LOAD_CRC1;
                end
                LOAD_CRC1: begin
                    expected_crc[15:8] <= rx_byte;
                    load_state <= LOAD_CRC2;
                end
                LOAD_CRC2: begin
                    expected_crc[23:16] <= rx_byte;
                    load_state <= LOAD_CRC3;
                end
                LOAD_CRC3: begin
                    expected_crc[31:24] <= rx_byte;
                    if ({rx_byte, expected_crc[23:0]} == ~running_crc) begin
                        rom_ready <= 1'b1;
                        crc_error <= 1'b0;
                        tx_data <= 8'h4b; // K
                    end else begin
                        rom_ready <= 1'b0;
                        crc_error <= 1'b1;
                        tx_data <= 8'h45; // E
                    end
                    tx_start <= 1'b1;
                    load_state <= LOAD_MAGIC;
                    magic_index <= 2'd0;
                end
                default: load_state <= LOAD_MAGIC;
            endcase
        end
    end

    reg tx_busy = 1'b0;
    reg tx_line = 1'b1;
    reg [9:0] tx_shift = 10'h3ff;
    reg [3:0] tx_bit_index = 4'd0;
    reg [15:0] tx_clock_count = 16'd0;
    assign uart_tx = tx_line;

    always @(posedge clk) begin
        if (reset) begin
            tx_busy <= 1'b0;
            tx_line <= 1'b1;
            tx_shift <= 10'h3ff;
            tx_bit_index <= 4'd0;
            tx_clock_count <= 16'd0;
        end else if (tx_start && !tx_busy) begin
            tx_busy <= 1'b1;
            tx_line <= 1'b0;
            tx_shift <= {1'b1, tx_data, 1'b0};
            tx_bit_index <= 4'd0;
            tx_clock_count <= CLKS_PER_BIT - 1;
        end else if (tx_busy) begin
            if (tx_clock_count != 0)
                tx_clock_count <= tx_clock_count - 1'b1;
            else if (tx_bit_index == 4'd9) begin
                tx_busy <= 1'b0;
                tx_line <= 1'b1;
            end else begin
                tx_shift <= {1'b1, tx_shift[9:1]};
                tx_line <= tx_shift[1];
                tx_bit_index <= tx_bit_index + 1'b1;
                tx_clock_count <= CLKS_PER_BIT - 1;
            end
        end
    end
endmodule
