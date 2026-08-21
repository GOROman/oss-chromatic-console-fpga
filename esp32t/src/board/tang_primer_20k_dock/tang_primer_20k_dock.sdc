create_clock -name clk_27mhz -period 37.037 [get_ports {clk_27mhz}]
create_generated_clock -name tmds_serial -source [get_ports {clk_27mhz}] -multiply_by 14 -divide_by 3 [get_pins {u_video_pll/CLKOUT}]
create_generated_clock -name pixel_clk -source [get_pins {u_video_pll/CLKOUT}] -divide_by 5 [get_pins {u_pixel_div/CLKOUT}]
