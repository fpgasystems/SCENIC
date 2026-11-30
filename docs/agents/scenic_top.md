# SCENIC — Agent Entry Point

**Purpose:** orientation map for agents working on SCENIC. Read this first, then the linked docs. Code is the source of truth; the paper (arXiv 2604.15128) may differ.

**Refs:** SCENIC `main` @ `6581f62`; Coyote submodule pinned at `52e4ed98` (`integrations/SCENIC`). Coyote `file:line` references below are for that commit.

## What SCENIC is
A FPGA SmartNIC built as a Coyote design plus host software:
- **Coyote** (`submodules/Coyote`) provides the shell: XDMA/QDMA host DMA, per-vFPGA MMU/TLBs, the RoCEv2 stack, CMAC (100G) / DCMAC (200G, V80), vFPGAs, the char-device driver and libcoyote (`cThread`).
- **SCENIC** adds:
  - the APP vFPGA (vFPGA 0): moves all non-RoCE packets between the network and a host RX ring;
  - an RDMA passthrough vFPGA (vFPGA 1);
  - a Linux netdev over APP, and an `ib_device` named `scenic_ib%d`;
  - a user-space verbs provider (`scenic_ib`, rdma-core fork) that maps verbs onto `cThread`;
  - later, the paper experiments.

## Coyote features SCENIC relies on
| Feature | Where (Coyote) | Used for |
|---|---|---|
| `EN_HOST_NETWORKING` | [FindCoyoteHW.cmake:158](../../submodules/Coyote/cmake/FindCoyoteHW.cmake), [host_networking_prefilter.sv](../../submodules/Coyote/hw/hdl/network/stack/host_networking_prefilter.sv), [dynamic_top_tmplt.txt:872-983](../../submodules/Coyote/hw/templates/common/dynamic_top_tmplt.txt) | Non-RoCE RX/TX stream to vFPGA 0 |
| `EN_RDMA` | `hw/hdl/network/rdma/`, `hw/services/network/` | RoCEv2 for verbs |
| `EN_STRM`, `notify`, `sq_wr` | user interface (`vfpga_top.svh`) | APP DMA into the host ring, RX interrupts |
| `-DEN_SCENIC` driver hooks | [pci_xdma.c:709-722,768-771](../../submodules/Coyote/driver/src/platform/pci_xdma.c), [pci_qdma.c:894-906,959-962](../../submodules/Coyote/driver/src/platform/pci_qdma.c), [vfpga_isr.c:84-90](../../submodules/Coyote/driver/src/vfpga/vfpga_isr.c), [coyote_defs.h:395,1059,1275-1292,1517+](../../submodules/Coyote/driver/include/coyote_defs.h) | Create/remove netdev + ib_device at probe; route APP IRQs |
| Kernel-side ctid and TLB | `vfpga_dev_ioctl_impl(..., from_kernel)` [vfpga_ops.c:100](../../submodules/Coyote/driver/src/vfpga/vfpga_ops.c), `tlb_get_kernel_buffers` [vfpga_gup.c:284](../../submodules/Coyote/driver/src/vfpga/vfpga_gup.c) | Netdev owns a ctid and kernel DMA buffers |
| libcoyote `cThread` | `sw/src/cThread.cpp` | Verbs provider data path |

## Data paths
- **Slow path (netdev).** RX: CMAC/DCMAC → `network_stack` → `host_networking_prefilter` (RoCE, and TCP with `EN_TCP`, go to the offloaded stacks; the rest to host networking) → `dynamic_top` (hard-wired to region 0, [dynamic_top_tmplt.txt:900-919](../../submodules/Coyote/hw/templates/common/dynamic_top_tmplt.txt)) → APP → `sq_wr` DMA into the host RX ring + `notify` (value 6) → `vfpga_isr` → NAPI. TX: `ndo_start_xmit` copies into a TX slot and issues `LOCAL_READ` to vFPGA 0 stream 0 → APP forwards it to `axis_host_networking_tx` → `tx_traffic_merger`/`mac_merger` → MAC. Details: [hw.md](hw.md), [driver.md](driver.md).
- **Fast path (verbs).** `ibv_*` → `scenic_ib` provider → `cThread` on vFPGA 1 (QP context, ARP, `invoke(REMOTE_RDMA_*)`) → Coyote RoCE stack. The RDMA vFPGA turns `rq_wr/rq_rd` into host `sq_wr/sq_rd`. The kernel `ib_device` only does bookkeeping (PD/CQ/QP objects, QPN). Details: [sw.md](sw.md), [driver.md](driver.md).

## Repository map
| Path | Content | Doc |
|---|---|---|
| [hw/base/](../../hw/base/) | `CMakeLists.txt` (base design), `arbitrary_packet_processing/` (vFPGA 0), `rdma/` (vFPGA 1) | [hw.md](hw.md) |
| [driver/](../../driver/) | `scenic_driver.ko`: `vfpga_net.c` (netdev), `scenic_rdma.c` (ib_device), `scenic_setup.c` (probe glue) | [driver.md](driver.md) |
| `submodules/rdma-core` | Fork `fpgasystems/rdma-core`, branch `integrations/SCENIC` | [sw.md](sw.md) |
| `submodules/Coyote` | Shell, driver core, libcoyote | Coyote `docs/agents` (master) |
| `experiments/` | Section 8 experiment harness (to come) | [experiments.md](experiments.md) |
| [util/program_hacc_local.sh](../../util/program_hacc_local.sh) | Program bitstream + insert driver on ETH HACC nodes (hdev CLI), one or more devices | — |
| [util/scenic_env.sh](../../util/scenic_env.sh) | `source` it so verbs applications load SCENIC's libibverbs + `scenic_ib` | [sw.md](sw.md) |

## Typical workflow
1. `git submodule update --init --recursive`.
2. HW: `cd hw/base && mkdir build_hw && cd build_hw && cmake .. -DFDEV_NAME=<dev> && make project && make bitgen`.
3. Driver: `cd driver && make TARGET_PLATFORM=<ultrascale_plus|versal>`.
4. Program + load: `util/program_hacc_local.sh -b <bit> -d driver/build/scenic_driver.ko -i <dev>`. The script passes `ip_addr`/`mac_addr` (comma-separated, one per device) from `hdev get network`.
5. Netdev: bring up the interface and assign an IP (`ip addr add`, `ip link set up`). Verbs: build rdma-core, install perftest, `source util/scenic_env.sh` ([sw.md](sw.md)).
