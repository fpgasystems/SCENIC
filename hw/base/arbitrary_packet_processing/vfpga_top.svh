/**
 * This file is part of SCENIC
 *
 * MIT Licence
 * Copyright (c) 2025-2026, Systems Group, ETH Zurich
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

// Uncomment to enable clock domain crossing (CDC) between aclk and aclk_int (150 MHz)
// For heavy designs with timing closure issues, running the host networking at a lower speed can 
// sometimes help without impacing throughput (host networking is the "slow, fallback path")
`define EN_CDC

////////////////////////////////////////////////////////////////////////////////
// Clock and reset generation
////////////////////////////////////////////////////////////////////////////////

logic aclk_int;
logic aresetn_int;

`ifdef EN_CDC

clk_wiz_hn inst_clk_wiz_hn (
    .clk_in1 (aclk),
    .clk_out1(aclk_int)
);

xpm_cdc_async_rst #(
    .DEST_SYNC_FF   (4),
    .INIT_SYNC_FF   (0),
    .RST_ACTIVE_HIGH(0)
) inst_reset_sync_hn (
    .src_arst (aresetn),
    .dest_clk (aclk_int),
    .dest_arst(aresetn_int)
);

`else

assign aclk_int    = aclk;
assign aresetn_int = aresetn;

`endif

////////////////////////////////////////////////////////////////////////////////
// CDC / Register interfaces
////////////////////////////////////////////////////////////////////////////////

AXI4L  axi_ctrl_int  ();

AXI4SR axis_host_send_int [1] ();
AXI4SR axis_host_recv_int [1] ();

AXI4SR axis_host_networking_rx_int ();
AXI4SR axis_host_networking_tx_int ();

metaIntf #(.STYPE(req_t))     sq_wr_int ();
metaIntf #(.STYPE(irq_not_t)) notify_int ();

`ifdef EN_CDC

axil_ccross inst_axil_ccross_hn (
    .s_aclk   (aclk),
    .s_aresetn(aresetn),
    .m_aclk   (aclk_int),
    .m_aresetn(aresetn_int),
    .s_axi    (axi_ctrl),
    .m_axi    (axi_ctrl_int)
);

axisr_ccross inst_cdc_host_send (
    .s_aclk   (aclk_int),
    .s_aresetn(aresetn_int),
    .m_aclk   (aclk),
    .m_aresetn(aresetn),
    .s_axis   (axis_host_send_int[0]),
    .m_axis   (axis_host_send[0])
);

axisr_ccross inst_cdc_host_recv (
    .s_aclk   (aclk),
    .s_aresetn(aresetn),
    .m_aclk   (aclk_int),
    .m_aresetn(aresetn_int),
    .s_axis   (axis_host_recv[0]),
    .m_axis   (axis_host_recv_int[0])
);

axisr_ccross inst_cdc_net_rx (
    .s_aclk   (aclk),
    .s_aresetn(aresetn),
    .m_aclk   (aclk_int),
    .m_aresetn(aresetn_int),
    .s_axis   (axis_host_networking_rx),
    .m_axis   (axis_host_networking_rx_int)
);

axisr_ccross inst_cdc_net_tx (
    .s_aclk   (aclk_int),
    .s_aresetn(aresetn_int),
    .m_aclk   (aclk),
    .m_aresetn(aresetn),
    .s_axis   (axis_host_networking_tx_int),
    .m_axis   (axis_host_networking_tx)
);

meta_ccross #(.DATA_BITS($bits(req_t))) inst_sq_wr_ccross_hn (
    .s_aclk   (aclk_int),
    .s_aresetn(aresetn_int),
    .m_aclk   (aclk),
    .m_aresetn(aresetn),
    .s_meta   (sq_wr_int),
    .m_meta   (sq_wr)
);

meta_ccross #(.DATA_BITS(64)) inst_cdc_notify (
    .s_aclk   (aclk_int),
    .s_aresetn(aresetn_int),
    .m_aclk   (aclk),
    .m_aresetn(aresetn),
    .s_meta   (notify_int),
    .m_meta   (notify)
);

`else

axil_reg inst_axil_reg_hn (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_axi  (axi_ctrl),
    .m_axi  (axi_ctrl_int)
);

axisr_reg inst_reg_host_send (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_axis (axis_host_send_int[0]),
    .m_axis (axis_host_send[0])
);

axisr_reg inst_reg_host_recv (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_axis (axis_host_recv[0]),
    .m_axis (axis_host_recv_int[0])
);

axisr_reg inst_reg_net_rx (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_axis (axis_host_networking_rx),
    .m_axis (axis_host_networking_rx_int)
);

axisr_reg inst_reg_net_tx (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_axis (axis_host_networking_tx_int),
    .m_axis (axis_host_networking_tx)
);

meta_reg #(.DATA_BITS($bits(req_t))) inst_reg_sq_wr_hn (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_meta (sq_wr_int),
    .m_meta (sq_wr)
);

meta_reg #(.DATA_BITS(64)) inst_reg_notify_hn (
    .aclk   (aclk),
    .aresetn(aresetn),
    .s_meta (notify_int),
    .m_meta (notify)
);

`endif

////////////////////////////////////////////////////////////////////////////////
// host_networking_top
////////////////////////////////////////////////////////////////////////////////

host_networking_top inst_host_networking_top (
    .aclk                   (aclk_int),
    .aresetn                (aresetn_int),
    .axi_ctrl               (axi_ctrl_int),
    .axis_host_networking_rx(axis_host_networking_rx_int),
    .axis_host_send         (axis_host_send_int),
    .sq_wr                  (sq_wr_int),
    .notify                 (notify_int),
    .axis_host_recv         (axis_host_recv_int),
    .axis_host_networking_tx(axis_host_networking_tx_int)
);

////////////////////////////////////////////////////////////////////////////////
// Tie-off unused signals
////////////////////////////////////////////////////////////////////////////////

always_comb cq_rd.tie_off_s();
always_comb cq_wr.tie_off_s();
always_comb sq_rd.tie_off_m();
always_comb axis_host_send[1].tie_off_m();
always_comb axis_host_recv[1].tie_off_s();

always_comb axis_rreq_send[0].tie_off_m();
always_comb axis_rreq_recv[0].tie_off_s();
always_comb axis_rrsp_send[0].tie_off_m();
always_comb axis_rrsp_recv[0].tie_off_s();
