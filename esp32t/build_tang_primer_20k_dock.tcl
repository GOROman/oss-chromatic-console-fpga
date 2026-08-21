set_device -name GW2A-18C GW2A-LV18PG256C8/I7
set_option -top_module tang_primer_20k_dock_top
set_option -verilog_std sysv2017
set_option -use_sspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -output_base_name tang_primer_20k_dock

add_file -type verilog "src/board/tang_primer_20k_dock/top.v"
add_file -type cst "src/board/tang_primer_20k_dock/tang_primer_20k_dock.cst"
add_file -type sdc "src/board/tang_primer_20k_dock/tang_primer_20k_dock.sdc"

run all
