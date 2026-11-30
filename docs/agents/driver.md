# Driver (`driver/`)

**Purpose:** `scenic_driver.ko`, a single module made of Coyote's driver plus SCENIC's netdev and `ib_device`. GPL-2.0. The Coyote side (probe, vFPGA char devices, TLBs, ISRs) is documented in `submodules/Coyote/docs/agents/driver.md`.

## Build
`cd driver && make TARGET_PLATFORM=<ultrascale_plus|versal>` → `driver/build/scenic_driver.ko`.
- [Makefile](../../driver/Makefile) copies `submodules/Coyote/driver/{src,include}` and SCENIC's `src/`, `include/` (into `src/scenic`, `include/scenic`) into `build/`, compiles with `-DEN_SCENIC`, then deletes the copies (`:72-86`).
- Object list: Coyote objects (`:31-55`) plus `scenic_rdma.o`, `scenic_setup.o`, `vfpga_net.o` (`:58-60`).
- Module parameters are Coyote's (`ip_addr`, `mac_addr` as per-device arrays, `eost`). The MAC is also used for the netdev.
- The module conflicts with `coyote_driver.ko`; [program_hacc_local.sh](../../util/program_hacc_local.sh) removes both before inserting.

## Files
| File | Role |
|---|---|
| [src/scenic_setup.c](../../driver/src/scenic_setup.c) | `setup_/release_scenic_rdma_device`, `setup_/release_scenic_net_device`; called from Coyote's probe/remove |
| [src/vfpga_net.c](../../driver/src/vfpga_net.c), [include/vfpga_net.h](../../driver/include/vfpga_net.h) | Netdev `scenic_%d` over vFPGA 0 (APP) |
| [src/scenic_rdma.c](../../driver/src/scenic_rdma.c), [include/scenic_rdma.h](../../driver/include/scenic_rdma.h) | `ib_device` `scenic_ib%d` |
| [include/scenic_rdma_abi.h](../../driver/include/scenic_rdma_abi.h) | Kernel↔provider udata structs (`cyt_rdma_*`) |

Structs (`scenic_rdma_device`, `scenic_qp`, ...) and constants (`SCENIC_NETDEV_VFPGA_ID 0`, `BUFFER_RING_SIZE 512`, `BUFFER_STRIDE 6144`, `TX_NUM_SLOTS 512`, `SCENIC_MAX_NUM_*`, `IRQ_NET_PACKET_COALESCE 6`) live in Coyote's [coyote_defs.h](../../submodules/Coyote/driver/include/coyote_defs.h) (`:398`, `:1081-1130`, `:1303-1326`, `:1551-1697`) under `#ifdef EN_SCENIC`.

## Hooks into Coyote (all `#ifdef EN_SCENIC`)
- Probe: [pci_xdma.c:724-737](../../submodules/Coyote/driver/src/platform/pci_xdma.c) / [pci_qdma.c:927-940](../../submodules/Coyote/driver/src/platform/pci_qdma.c) create the `ib_device`, then the netdev. Remove (start of `pci_remove`): `pci_xdma.c:778-781` / `pci_qdma.c:987-990`.
- IRQ: [vfpga_isr.c:84-90](../../submodules/Coyote/driver/src/vfpga/vfpga_isr.c). A user notify with value 6 calls `vfpga_net_irq_dispatch` (NAPI schedule) instead of the eventfd path.
- Kernel-side Coyote API: `vfpga_dev_ioctl_impl(..., from_kernel=true)` ([vfpga_ops.c:112](../../submodules/Coyote/driver/src/vfpga/vfpga_ops.c)) to register a ctid, and `tlb_get_kernel_buffers` ([vfpga_gup.c:420](../../submodules/Coyote/driver/src/vfpga/vfpga_gup.c)) to map kernel DMA buffers into the vFPGA TLB.

## Netdev (`vfpga_net.c`)
- **Register** (`:649-713`): `alloc_netdev("scenic_%d")`, `max_mtu` 4096, MAC from `mac_addr`, NAPI with `vfpga_net_poll`, ethtool reports 100GbE (`:613-627`).
- **Open** (`:172-314`):
  1. ioremap the vFPGA user CSRs (`VFPGA_CTRL_USER_OFFS`) and the AVX config space (command posting);
  2. register a ctid via `IOCTL_REGISTER_CTID` (`:224`);
  3. `dma_alloc_coherent` RX (512 × 6144 B) and TX (512 × 6144 B) rings and map them into the TLB (`:233-252`);
  4. program the APP registers (`:264-290`): PID, BUFF_VADDR, check stride, RING_SIZE, IRQ_COALESCE 32, IRQ_TIMEOUT 500, ACTIVE 1.
- **RX** (`:341-403`, `:405-515`): the APP IRQ schedules NAPI. Poll reads the meta tag at `rx_buf_head`; while the possession flag is set, it copies the frame into an skb, clears the flag and advances the head modulo 512. The head is never written back to the hardware (`:375-377` is commented out).
- **TX** (`:517-570`): copy the skb into TX slot `tx_head % 512`, then `LOCAL_READ` (stream host, dest 0) through `vfpga_net_invoke_local_op` → `vfpga_net_post_command` (AVX config writes, `:58-100`). Completions are counted from the Coyote writeback buffer (`vfpga_net_check_completed`, `:154`). The queue stops when 512 frames are in flight.

## ib_device (`scenic_rdma.c`)
- Registered once per FPGA as `scenic_ib%d` (`:701-759`). Node type IB CA, link layer InfiniBand (`:206-212`), one port, MTU 4096, `driver_id = RDMA_DRIVER_UNKNOWN` (`:648`). The provider matches it by PCI ID (see [sw.md](sw.md)).
- Control plane only. It implements query device/port/gid/pkey, PD, CQ, QP and MR objects (ops table `:646-679`):
  - `create_qp` accepts only RC and takes the QPN from the provider via udata (`:300-360`);
  - `modify_qp` checks state transitions and requires MTU 4096 (`:374-431`);
  - `reg_user_mr` neither pins nor maps memory and returns fixed `lkey`/`rkey` 0x1000 (`:433-471`);
  - `mmap` is a no-op (`:543`), and `alloc_ucontext` returns limits only (`:490-535`).
- The data path does not go through this module: the provider opens Coyote's vFPGA char device through `cThread`.

## Observations (verify before relying on them)
- `vfpga_net_ctid` is a file-scope global (`:33`), shared by all FPGAs in a node.
- `setup_scenic_net_device` calls `alloc_etherdev` (`scenic_setup.c:57`), and `vfpga_net_register` allocates a second netdev that overwrites the first.
- `vfpga_net_stop` (`:316-332`) writes 0 to `PID` (not `ACTIVE`). It frees neither the DMA rings, the AVX mapping nor the ctid, and does not call `napi_disable`.
- Open writes `0` to index 4 (`RING_TAIL`, read-only) where the comment says `RING_HEAD` (`:280-281`).
- `vfpga_net.h:66-74` lists registers 0-6 only and documents `IRQ_COALESCE` as microseconds. The RTL counts packets.
