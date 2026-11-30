# Hardware (`hw/`)

**Purpose:** the SCENIC base design: two vFPGAs built with Coyote's CMake flow. Shell-side details (host networking plumbing, RDMA stack, MMU) live in Coyote; see [scenic_top.md](scenic_top.md) for the Coyote file map.

## Base design: `hw/base/CMakeLists.txt`
| Setting | Value | Why |
|---|---|---|
| `EN_STRM`, `N_STRM_AXI` | 1, 2 | Host streams; APP uses stream 0, RDMA vFPGA uses 0 and 1 |
| `EN_RDMA` | 1 | RoCEv2 stack |
| `EN_HOST_NETWORKING` | 1 | Non-RoCE stream to vFPGA 0 |
| `N_REGIONS` | 2 | vFPGA 0 = APP, vFPGA 1 = RDMA |
| `BUILD_OPT` | 1 | Timing closure |
| `load_apps` | `VFPGA_C0_0 "arbitrary_packet_processing"`, `VFPGA_C0_1 "rdma"` | Each dir holds `vfpga_top.svh`, `init_ip.tcl`, optional `hdl/` |

`FDEV_NAME` is passed with `-D`. Clocks use Coyote defaults (`ACLK_F` 250 MHz). The V80 391 MHz setup is not in this file yet.

## vFPGA 0: arbitrary packet processing (APP)
Files: [vfpga_top.svh](../../hw/base/arbitrary_packet_processing/vfpga_top.svh), [hdl/host_networking_top.sv](../../hw/base/arbitrary_packet_processing/hdl/host_networking_top.sv), [hdl/host_networking_axi_ctrl_parser.sv](../../hw/base/arbitrary_packet_processing/hdl/host_networking_axi_ctrl_parser.sv), [init_ip.tcl](../../hw/base/arbitrary_packet_processing/init_ip.tcl).

**Clocking.** `` `define EN_CDC `` (`vfpga_top.svh:30`) runs APP on `clk_wiz_hn` at 150 MHz with `axil_ccross`/`axisr_ccross`/`meta_ccross` on every interface (`:78-141`). Without it, `*_reg` slices are used (`:145-192`). Unused interfaces (`cq_*`, `sq_rd`, stream 1, `axis_rreq/rrsp_*`) are tied off (`:216-225`).

**RX** (`host_networking_top.sv`):
1. `axis_host_networking_rx` is accepted only when `ACTIVE` is set (`:159-160`). Data goes into `axis_data_fifo_512_dma_cmd` (512 × 64 B); the reception FSM counts bytes from `tkeep` and pushes a 32-bit meta tag into `axis_meta_fifo_32` (`:188-355`).
2. Meta tag (`:192-196`): bit 31 = possession flag (1 = filled by FPGA), bits 30:3 = packet length, bits 2:0 reserved.
3. The release FSM (`:360-725`) prepends the meta tag to the payload and issues one `LOCAL_WRITE` on `sq_wr` per packet (`:752-764`): `vaddr = BUFF_VADDR + tail × stride` (`:511`), `len = packet_len + 4`, stream 0. `tail` wraps at `RING_SIZE` (`:514-518`).
4. Interrupt: `notify` with value 6 and `pid = PID` (`:797-798`). It fires every `IRQ_COALESCE` packets (`:521-530`) or when no packet has been sent for `IRQ_TIMEOUT` APP-clock cycles (`:404-446`), only while `ACTIVE` (`:449`).

**TX.** `axis_host_recv[0]` is wired straight to `axis_host_networking_tx` (`:767`). The driver issues `LOCAL_READ` of one frame from a TX slot, and the frame leaves through Coyote's `tx_traffic_merger`/`mac_merger`.

**Register map** (`host_networking_axi_ctrl_parser.sv:79-87`; 64-bit registers, byte offset = index × 8 in the vFPGA user CSR space):
| Idx | Name | Access | Meaning |
|---|---|---|---|
| 0 | `PID` | W | ctid used for `sq_wr` and `notify` |
| 1 | `BUFF_VADDR` | W | RX ring base (virtual address, TLB-mapped) |
| 2 | `BUFF_STRIDE` | R | Slot size, constant 6144 (`host_networking_top.sv:46`) |
| 3 | `RING_SIZE` | W | Number of slots |
| 4 | `RING_TAIL` | R | Next slot the FPGA writes |
| 5 | `RING_HEAD` | W | Host consumer index (stored, not used by the RTL) |
| 6 | `IRQ_COALESCE` | W | Packets per interrupt |
| 7 | `IRQ_TIMEOUT` | W | Idle cycles before a timeout interrupt |
| 8 | `ACTIVE` | W | Bit 0 enables RX and interrupts |

Only `BUFF_STRIDE` and `RING_TAIL` are readable (`:184-190`); reads of other registers return 0. The driver copy of this map is `driver/include/vfpga_net.h:66-74` (indices 0-6 only) plus raw offsets in `vfpga_net.c:264-290`.

**Observed limits.** The RTL never compares `tail` with the host head, so a full ring is overwritten instead of dropping packets. Frames longer than 6144 − 4 B overflow their slot.

## vFPGA 1: RDMA passthrough
[rdma/vfpga_top.svh](../../hw/base/rdma/vfpga_top.svh), same pattern as Coyote example 09:
- `rq_wr`/`rq_rd` → `sq_wr`/`sq_rd` with `strm = STRM_HOST` (`:27-48`). `dest` 0 = read response, 1 = incoming write.
- Streams: `axis_host_recv[0]` → `axis_rreq_send` (outgoing WRITE), `axis_rreq_recv` → `axis_host_send[0]` (READ response), `axis_host_recv[1]` → `axis_rrsp_send`, `axis_rrsp_recv` → `axis_host_send[1]` (`:55-64`).
- `axi_ctrl`, `notify`, `cq_*` and host-networking ports are tied off. An ILA `ila_perf_rdma` is instantiated (`:75-99`, IP in `rdma/init_ip.tcl`).

## Shell-side host networking (Coyote)
RX: MAC → `network_stack` → `host_networking_prefilter` ([network_stack.sv:320](../../submodules/Coyote/hw/hdl/network/stack/network_stack.sv)) → `host_networking_ccross_net_late` (`network_top.sv:473`) → shell → `dynamic_top`, where only region 0 is connected and regions ≥ 1 are tied off ([dynamic_top_tmplt.txt:927-946](../../submodules/Coyote/hw/templates/common/dynamic_top_tmplt.txt)) → `user_wrapper` → `axis_host_networking_rx`. TX is the reverse, merged with RoCE TX in `tx_traffic_merger` and `mac_merger` (`network_stack.sv:678-787`). Changes here go to Coyote's `integrations/SCENIC`.
