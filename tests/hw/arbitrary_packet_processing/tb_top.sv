/**
 * This file is part of SCENIC
 *
 * MIT Licence
 * Copyright (c) 2026, Systems Group, ETH Zurich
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

// Testbench top level and stand-ins for what vfpga_top.svh needs beyond the APP RTL and Coyote's
// hw/hdl/pkg: a lynxTypes subset, the top (replacing Coyote's design_user_logic, it flattens the used
// interfaces into plain ports for the C++ harness), and behavioural models of the Xilinx IPs and
// Coyote register slices. Compile this file first: the package must precede axi_intf.sv.

// Subset of Coyote's lynxTypes (rendered from hw/templates/common/lynx_pkg_tmplt.txt at `make project`):
// only what the APP RTL and the AXI4L/AXI4SR/metaIntf interfaces use, with the same values and layouts.
`timescale 1ns / 1ps
package lynxTypes;
    localparam integer AXI_DATA_BITS = 512, AXI_ADDR_BITS = 64, AXIL_DATA_BITS = 64, AXI_ID_BITS = 6;
    localparam integer VADDR_BITS = 48, LEN_BITS = 28, DEST_BITS = 4, PID_BITS = 6, OFFS_BITS = 6;
    localparam integer OPCODE_BITS = 5, STRM_BITS = 2, LOCAL_WRITE = 2, STRM_HOST = 1;

    typedef struct packed {
        logic [OPCODE_BITS-1:0] opcode;
        logic [STRM_BITS-1:0]   strm;
        logic                   mode, rdma, remote;
        logic [DEST_BITS-1:0]   vfid;
        logic [PID_BITS-1:0]    pid;
        logic [DEST_BITS-1:0]   dest;
        logic                   last;
        logic [VADDR_BITS-1:0]  vaddr;
        logic [LEN_BITS-1:0]    len;
        logic                   actv, host;
        logic [OFFS_BITS-1:0]   offs;
        logic [128-OFFS_BITS-2-VADDR_BITS-LEN_BITS-1-2*DEST_BITS-PID_BITS-3-STRM_BITS-OPCODE_BITS-1:0] rsrvd;
    } req_t;

    typedef struct packed {
        logic [OPCODE_BITS-1:0] opcode;
        logic [STRM_BITS-1:0]   strm;
        logic                   remote, host;
        logic [DEST_BITS-1:0]   dest;
        logic [PID_BITS-1:0]    pid;
        logic [DEST_BITS-1:0]   vfid;
        logic [32-OPCODE_BITS-STRM_BITS-2-DEST_BITS-PID_BITS-DEST_BITS-1:0] rsrvd;
    } ack_t;

    typedef struct packed {
        logic [PID_BITS-1:0] pid;
        logic [31:0]         value;
    } irq_not_t;
endpackage

import lynxTypes::*;

module tb_top (
    input  logic         aclk, aresetn,
    // axi_ctrl (AXI4-Lite)
    input  logic [63:0]  axil_awaddr, axil_wdata, axil_araddr,
    input  logic [7:0]   axil_wstrb,
    input  logic         axil_awvalid, axil_wvalid, axil_bready, axil_arvalid, axil_rready,
    output logic         axil_awready, axil_wready, axil_bvalid, axil_arready, axil_rvalid,
    output logic [63:0]  axil_rdata,
    // Streams: network RX -> host_send[0], host_recv[0] -> network TX
    input  logic [511:0] rx_tdata, hr_tdata,
    input  logic [63:0]  rx_tkeep, hr_tkeep,
    input  logic [5:0]   hr_tid,
    input  logic         rx_tlast, rx_tvalid, hr_tlast, hr_tvalid, hs_tready, tx_tready,
    output logic         rx_tready, hr_tready, hs_tlast, hs_tvalid, tx_tlast, tx_tvalid,
    output logic [511:0] hs_tdata, tx_tdata,
    output logic [63:0]  hs_tkeep, tx_tkeep,
    output logic [5:0]   tx_tid,
    // sq_wr and notify
    input  logic         sq_ready, nt_ready,
    output logic         sq_valid, nt_valid,
    output logic [4:0]   sq_opcode,
    output logic [1:0]   sq_strm,
    output logic [3:0]   sq_vfid,
    output logic [5:0]   sq_pid, nt_pid,
    output logic         sq_last,
    output logic [47:0]  sq_vaddr,
    output logic [27:0]  sq_len,
    output logic [31:0]  nt_value
);

AXI4L                         axi_ctrl ();
metaIntf #(.STYPE(irq_not_t)) notify ();
metaIntf #(.STYPE(req_t))     sq_rd (), sq_wr ();
metaIntf #(.STYPE(ack_t))     cq_rd (), cq_wr ();
AXI4SR                        axis_host_send [2] (), axis_host_recv [2] ();
AXI4SR                        axis_rreq_send [1] (), axis_rreq_recv [1] ();
AXI4SR                        axis_rrsp_send [1] (), axis_rrsp_recv [1] ();
AXI4SR                        axis_host_networking_rx (), axis_host_networking_tx ();

`include "vfpga_top.svh"

assign {axi_ctrl.awaddr, axi_ctrl.awvalid, axi_ctrl.wdata, axi_ctrl.wstrb, axi_ctrl.wvalid, axi_ctrl.bready}
     = {axil_awaddr, axil_awvalid, axil_wdata, axil_wstrb, axil_wvalid, axil_bready};
assign {axi_ctrl.araddr, axi_ctrl.arvalid, axi_ctrl.rready, axi_ctrl.awprot, axi_ctrl.arprot}
     = {axil_araddr, axil_arvalid, axil_rready, 6'b0};
assign {axil_awready, axil_wready, axil_bvalid, axil_arready, axil_rvalid, axil_rdata}
     = {axi_ctrl.awready, axi_ctrl.wready, axi_ctrl.bvalid, axi_ctrl.arready, axi_ctrl.rvalid, axi_ctrl.rdata};

assign {axis_host_networking_rx.tdata, axis_host_networking_rx.tkeep, axis_host_networking_rx.tid,
        axis_host_networking_rx.tlast, axis_host_networking_rx.tvalid} = {rx_tdata, rx_tkeep, 6'b0, rx_tlast, rx_tvalid};
assign rx_tready = axis_host_networking_rx.tready;
assign {axis_host_recv[0].tdata, axis_host_recv[0].tkeep, axis_host_recv[0].tid, axis_host_recv[0].tlast,
        axis_host_recv[0].tvalid} = {hr_tdata, hr_tkeep, hr_tid, hr_tlast, hr_tvalid};
assign hr_tready = axis_host_recv[0].tready;
assign {hs_tdata, hs_tkeep, hs_tlast, hs_tvalid} = {axis_host_send[0].tdata, axis_host_send[0].tkeep,
                                                  axis_host_send[0].tlast, axis_host_send[0].tvalid};
assign axis_host_send[0].tready = hs_tready;
assign {tx_tdata, tx_tkeep, tx_tid, tx_tlast, tx_tvalid} = {axis_host_networking_tx.tdata, axis_host_networking_tx.tkeep,
        axis_host_networking_tx.tid, axis_host_networking_tx.tlast, axis_host_networking_tx.tvalid};
assign axis_host_networking_tx.tready = tx_tready;
assign {sq_valid, sq_wr.ready, nt_valid, notify.ready} = {sq_wr.valid, sq_ready, notify.valid, nt_ready};
assign {sq_opcode, sq_strm, sq_vfid, sq_pid, sq_last, sq_vaddr, sq_len}
     = {sq_wr.data.opcode, sq_wr.data.strm, sq_wr.data.vfid, sq_wr.data.pid, sq_wr.data.last, sq_wr.data.vaddr, sq_wr.data.len};
assign {nt_pid, nt_value} = {notify.data.pid, notify.data.value};

endmodule

// axis_data_fifo in packet mode (FIFO_MODE=2): m_axis_tvalid only once a whole packet is stored.
`define TB_PKT_FIFO(NAME, BYTES, ENTRIES)                                                     \
module NAME (                                                                              \
    input  logic s_axis_aclk, s_axis_aresetn, s_axis_tvalid, s_axis_tlast, m_axis_tready,  \
    input  logic [8*BYTES-1:0] s_axis_tdata,                                               \
    input  logic [BYTES-1:0]   s_axis_tkeep,                                               \
    output logic s_axis_tready, m_axis_tvalid, m_axis_tlast,                               \
    output logic [8*BYTES-1:0] m_axis_tdata,                                               \
    output logic [BYTES-1:0]   m_axis_tkeep                                                \
);                                                                                         \
    logic [9*BYTES:0] mem [ENTRIES];                                                       \
    int wr_ptr, rd_ptr, count, pkts;                                                       \
    wire wr = s_axis_tvalid && s_axis_tready, rd = m_axis_tvalid && m_axis_tready;         \
    assign s_axis_tready = s_axis_aresetn && count != ENTRIES;                             \
    assign m_axis_tvalid = pkts != 0;                                                      \
    assign {m_axis_tlast, m_axis_tkeep, m_axis_tdata} = mem[rd_ptr];                       \
    always_ff @(posedge s_axis_aclk) begin                                                 \
        if (!s_axis_aresetn) {wr_ptr, rd_ptr, count, pkts} <= 0;                           \
        else begin                                                                         \
            if (wr) mem[wr_ptr] <= {s_axis_tlast, s_axis_tkeep, s_axis_tdata};             \
            wr_ptr <= (wr_ptr + int'(wr)) % ENTRIES;                                       \
            rd_ptr <= (rd_ptr + int'(rd)) % ENTRIES;                                       \
            count  <= count + int'(wr) - int'(rd);                                         \
            pkts   <= pkts + int'(wr && s_axis_tlast) - int'(rd && m_axis_tlast);          \
        end                                                                                \
    end                                                                                    \
endmodule

`TB_PKT_FIFO(axis_data_fifo_512_dma_cmd, 64, 512)
`TB_PKT_FIFO(axis_meta_fifo_32, 4, 32)

// Coyote register slices, modelled as wires. A slice only adds latency: it forwards exactly the
// beats that complete a valid/ready handshake, so protocol violations stay visible at the ports.
module axisr_reg (input logic aclk, aresetn, AXI4SR.s s_axis, AXI4SR.m m_axis);
    assign {m_axis.tdata, m_axis.tkeep, m_axis.tid, m_axis.tlast, m_axis.tvalid}
         = {s_axis.tdata, s_axis.tkeep, s_axis.tid, s_axis.tlast, s_axis.tvalid};
    assign s_axis.tready = m_axis.tready;
endmodule

module meta_reg #(parameter DATA_BITS = 32) (input logic aclk, aresetn, metaIntf.s s_meta, metaIntf.m m_meta);
    assign {m_meta.data, m_meta.valid, s_meta.ready} = {s_meta.data, s_meta.valid, m_meta.ready};
endmodule

module axil_reg (input logic aclk, aresetn, AXI4L.s s_axi, AXI4L.m m_axi);
    assign {m_axi.awaddr, m_axi.awprot, m_axi.awvalid, m_axi.wdata, m_axi.wstrb, m_axi.wvalid, m_axi.bready}
         = {s_axi.awaddr, s_axi.awprot, s_axi.awvalid, s_axi.wdata, s_axi.wstrb, s_axi.wvalid, s_axi.bready};
    assign {m_axi.araddr, m_axi.arprot, m_axi.arvalid, m_axi.rready} = {s_axi.araddr, s_axi.arprot, s_axi.arvalid, s_axi.rready};
    assign {s_axi.awready, s_axi.wready, s_axi.bresp, s_axi.bvalid, s_axi.arready, s_axi.rdata, s_axi.rresp, s_axi.rvalid}
         = {m_axi.awready, m_axi.wready, m_axi.bresp, m_axi.bvalid, m_axi.arready, m_axi.rdata, m_axi.rresp, m_axi.rvalid};
endmodule
