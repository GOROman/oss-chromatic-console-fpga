set_device -name GW2A-18C GW2A-LV18PG256C8/I7
set_option -top_module tang_primer_20k_dock_core_smoke_top
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
set_option -rw_check_on_ram 1
set_option -use_sspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -output_base_name tang_primer_20k_dock_core_smoke

add_file -type verilog "src/board/tang_primer_20k_dock/core_smoke_top.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/top.v"
add_file -type verilog "src/board/tang_primer_20k_dock/gowin_dpb_8.v"
add_file -type verilog "src/board/tang_primer_20k_dock/gowin_cgb_indexed_framebuffer.v"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/audio_clock_regeneration_packet.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/audio_info_frame.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/audio_sample_packet.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/auxiliary_video_information_info_frame.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/hdmi_packetizer.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/packet_assembler.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/packet_picker.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/source_product_description_info_frame.sv"
add_file -type verilog "src/board/tang_primer_20k_dock/hdmi/tmds_channel.sv"
add_file -type verilog "src/rtl/EMU/CORE/cheatcodes.sv"
add_file -type verilog "src/rtl/EMU/CORE/dpramV.v"
add_file -type verilog "src/rtl/EMU/CORE/dpram_difV.v"
add_file -type verilog "src/rtl/EMU/CORE/gb.v"
add_file -type verilog "src/rtl/EMU/CORE/link.v"
add_file -type verilog "src/rtl/EMU/CORE/sprites.v"
add_file -type verilog "src/rtl/EMU/CORE/video.v"
add_file -type verilog "src/rtl/EMU/CORE/videoBypass.v"
add_file -type verilog "src/Gameboy_MiSTer/rtl/hdma.v"
add_file -type verilog "src/Gameboy_MiSTer/rtl/timer.v"

add_file -type vhdl "src/rtl/EMU/CORE/bus_savestates.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/gbc_snd.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/GBse.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/T80.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/T80_MCode.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_ALU.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_Pack.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_Reg.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/gb_savestates.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/gb_statemanager.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/reg_savestates.vhd"

add_file -type cst "src/board/tang_primer_20k_dock/tang_primer_20k_dock_core.cst"
add_file -type sdc "src/board/tang_primer_20k_dock/tang_primer_20k_dock_core.sdc"

run all
