############################
# FIFOs
############################

# Data FIFO for buffered incoming streams
create_ip -name axis_data_fifo -vendor xilinx.com -library ip -version 2.0 -module_name axis_data_fifo_512_dma_cmd
set_property -dict [list CONFIG.FIFO_DEPTH {512} CONFIG.TDATA_NUM_BYTES {64} CONFIG.FIFO_MODE {2} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1} ] [get_ips axis_data_fifo_512_dma_cmd]

# CTRL FIFO for buffered DMA lengths
create_ip -name axis_data_fifo -vendor xilinx.com -library ip -version 2.0 -module_name axis_meta_fifo_32 
set_property -dict [list CONFIG.FIFO_DEPTH {32} CONFIG.TDATA_NUM_BYTES {4} CONFIG.FIFO_MODE {2} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1} ] [get_ips axis_meta_fifo_32]

############################
#  Clocks & resets
############################
if {$cfg(fpga_arch) eq "ultrascale_plus"} {
    create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 -module_name clk_wiz_hn
    set cmd "set_property -dict \[list \
        CONFIG.PRIMITIVE                  {MMCM} \
        CONFIG.PRIM_SOURCE                {Global_Buffer} \
        CONFIG.PRIM_IN_FREQ               {[expr {$cfg(aclk_f)}]} \
        CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {150} \
        CONFIG.CLKOUT1_DRIVES             {Buffer} \
        CONFIG.NUM_OUT_CLKS               {1} \
        CONFIG.USE_LOCKED                 {false} \
        CONFIG.USE_RESET                  {false} \
    ] \[get_ips clk_wiz_hn]"
    eval $cmd
} elseif {$cfg(fpga_arch) eq "versal"} {
    create_ip -name clk_wizard -vendor xilinx.com -library ip -version 1.0 -module_name clk_wiz_hn
    set cmd "set_property -dict \[list \
        CONFIG.CLKOUT_DRIVES                  {BUFG} \
        CONFIG.CLKOUT_PORT                    {clk_out1} \
        CONFIG.CLKOUT_REQUESTED_OUT_FREQUENCY {150} \
        CONFIG.CLKOUT_USED                    {true} \
        CONFIG.PRIM_IN_FREQ                   {[expr {$cfg(aclk_f)}]} \
        CONFIG.PRIM_SOURCE                    {Global_buffer} \
    ] \[get_ips clk_wiz_hn]"
    eval $cmd
} else {
    puts "ERROR: Unsupported FPGA architecture: $cfg(fpga_arch)"
    exit 1
}

############################
# ILA
############################
if {$cfg(fpga_arch) eq "ultrascale_plus"} {
    create_ip -name ila -vendor xilinx.com -library ip -version 6.2 -module_name ila_host_networking
} elseif {$cfg(fpga_arch) eq "versal"} {
    create_ip -name axis_ila -vendor xilinx.com -library ip -module_name ila_host_networking
} else {
    puts "Unsupported FPGA architecture: $cfg(fpga_arch)"
    exit 1
}
set_property -dict [list CONFIG.C_PROBE3_WIDTH {512} CONFIG.C_PROBE4_WIDTH {64} CONFIG.C_PROBE8_WIDTH {512} CONFIG.C_PROBE9_WIDTH {64} CONFIG.C_PROBE13_WIDTH {512} CONFIG.C_PROBE14_WIDTH {64} CONFIG.C_PROBE17_WIDTH {128} CONFIG.C_PROBE18_WIDTH {48} CONFIG.C_PROBE19_WIDTH {48} CONFIG.C_PROBE20_WIDTH {48} CONFIG.C_PROBE21_WIDTH {48} CONFIG.C_PROBE22_WIDTH {48} CONFIG.C_PROBE23_WIDTH {32} CONFIG.C_PROBE24_WIDTH {4} CONFIG.C_PROBE26_WIDTH {32} CONFIG.C_PROBE28_WIDTH {4} CONFIG.C_PROBE29_WIDTH {32} CONFIG.C_PROBE30_WIDTH {64} CONFIG.C_PROBE34_WIDTH {512} CONFIG.C_PROBE35_WIDTH {64} CONFIG.C_PROBE37_WIDTH {32} CONFIG.C_PROBE39_WIDTH {32} CONFIG.C_PROBE40_WIDTH {16} CONFIG.C_PROBE41_WIDTH {32} CONFIG.C_PROBE42_WIDTH {32} CONFIG.C_PROBE46_WIDTH {32} CONFIG.C_PROBE49_WIDTH {32} CONFIG.C_PROBE50_WIDTH {32} CONFIG.C_PROBE51_WIDTH {32} CONFIG.C_NUM_OF_PROBES {52} CONFIG.C_DATA_DEPTH {8192} CONFIG.C_EN_STRG_QUAL {1} CONFIG.ALL_PROBE_SAME_MU_CNT {2}] [get_ips ila_host_networking]
