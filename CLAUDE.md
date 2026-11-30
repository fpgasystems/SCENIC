# SCENIC

## Introduction & motivation
SCENIC (Stream Computation-Enhanced SmartNIC, arXiv 2604.15128) is an open-source 100G/200G FPGA SmartNIC built on the Coyote shell (`submodules/Coyote`, branch `integrations/SCENIC`). It targets AMD Alveo U55C/U250/U280 (UltraScale+, 100G CMAC) and V80 (Versal, 200G DCMAC).

Coyote provides the shell: host DMA, MMU/TLBs, the RoCEv2 stack and vFPGAs. SCENIC adds what makes the FPGA a NIC: (1) an arbitrary packet processing (APP) vFPGA that carries all non-RoCE traffic between the network and a host packet ring, (2) a Linux netdev on top of it, (3) an `ib_device` plus an rdma-core provider so standard verbs applications (e.g. perftest) run on Coyote's RDMA stack, and (4) the experiment scripts for the paper.

## Start here
- Agent docs: @docs/agents/scenic_top.md. It maps the repo, the Coyote features SCENIC uses and links to `hw.md`, `driver.md`, `sw.md`, `experiments.md`.
- Known bugs: `.claude/plans/known_issues.md` (local, not committed). Check it before assuming a feature works.
- Coyote's agent docs (`submodules/Coyote/CLAUDE.md`, `docs/agents/`) describe upstream Coyote, not the SCENIC additions: e.g. they say networking is a CMake fatal error on Versal, while `integrations/SCENIC` supports it (DCMAC, QSFP 0 only).
- Local planning files (not committed): `.claude/plans/master_plan.md` (work packages) and `.claude/plans/progress.md` (task ledger).

## Stack
- HW: SystemVerilog vFPGAs in `hw/`, built through Coyote's CMake flow (`find_package(CoyoteHW)`, `load_apps`, `create_hw`). Vivado ≥ 2022.1 for UltraScale+, ≥ 2024.2 for Versal.
- Driver: one Linux kernel module (`scenic_driver.ko`), C, GPL-2.0. It is Coyote's driver compiled with `-DEN_SCENIC` plus SCENIC's files.
- SW: rdma-core fork (submodule) with the `scenic_ib` provider (C + C++17 bridge to libcoyote's `cThread`). perftest is the distribution package.

## Conventions & rules
- Keep code changes to the bare minimum needed for the feature or fix. No overly complex or verbose code.
- Comments and docs must be concise and human-readable; verbose text is rejected by the human reviewer.
- Licence headers: driver files are GPL-2.0, everything else is MIT. New files get the licence header, "Systems Group, ETH Zurich" and the current year, as in existing files.
- Code is the source of truth; the paper may differ (it says SCU and `ScenicThread`; the code says vFPGA and `cThread`).
- git: no branches, commits, pushes, PRs or GitHub comments unless a human asks. Branches: `bugfix/…`, `feature/…`, `docs/…`, `dev/…`. Conventional commits (`fix(driver): …`), one logical change each.
- Never add yourself as commit co-author; add the trailer `Assisted-by: Claude Opus 5.5` instead.
- Larger changes (more than one file, new files, more than one layer) must be planned first and reviewed by a human, including how the change is verified.
- Update `docs/agents/` in the same change when behaviour changes. `CLAUDE.md` must not exceed 100 lines.

## Testing
- The only committed testbench is `tests/hw/arbitrary_packet_processing/` (APP end-to-end, Verilator ≥ 5; see its README).
- Per-task SCENIC testbenches and scripts live in `.claude/tb/<task>/`. Coyote testbenches live in `submodules/Coyote/.claude/tb/<task>/`. Neither is committed.
- A bug-fix test must fail on the old code and pass with the fix. Check the simulator log, not just the exit code.
- No Vivado `make project`/`bitgen`/`sim` without asking (hours). Driver and SW builds are fine.

## Build
- Submodules: `git submodule update --init --recursive`.
- HW (hours): `cd hw/base && mkdir build_hw && cd build_hw && cmake .. -DFDEV_NAME=<u55c|u250|u280|v80> && make project && make bitgen`.
- Driver: `cd driver && make TARGET_PLATFORM=<ultrascale_plus|versal>` → `driver/build/scenic_driver.ko`. It copies `submodules/Coyote/driver` into `build/`, so the Coyote submodule must be checked out. No new warnings.
- rdma-core provider: `cd submodules/rdma-core && ./build.sh` (compiles `submodules/Coyote/sw/src/*.cpp` into the provider).
- perftest: install the distribution package (`apt install perftest`), then `source util/scenic_env.sh` so it uses SCENIC's libibverbs and `scenic_ib` provider.
- Program and load on the ETH HACC: `util/program_hacc_local.sh -b <bitstream> -d driver/build/scenic_driver.ko -i <dev>[,<dev>]`.

## Gotchas
- vFPGA 0 is reserved for APP. Coyote hard-wires the host-networking stream to region 0 (`dynamic_top_tmplt.txt`), the driver binds the netdev to `SCENIC_NETDEV_VFPGA_ID 0`, and the APP IRQ (notify value 6) is routed to the netdev. User logic (SCUs) starts at vFPGA 1; SCU id = vFPGA id.
- The `scenic_ib` provider creates every QP's `cThread` on vFPGA 1 (hard-coded).
- Clocks: 250 MHz on UltraScale+, 391 MHz on V80. APP runs on its own 150 MHz clock while `EN_CDC` is defined in `hw/base/arbitrary_packet_processing/vfpga_top.svh`.
- The APP register map is duplicated in RTL (`host_networking_axi_ctrl_parser.sv`) and the driver (`vfpga_net.h`, raw offsets in `vfpga_net.c`). Change both together.
- Several SCENIC driver structs and constants (`scenic_*`, `BUFFER_STRIDE`, `IRQ_NET_PACKET_COALESCE`) live in Coyote's `driver/include/coyote_defs.h` under `#ifdef EN_SCENIC`.
- Coyote's `integrations/SCENIC` is a WIP branch: approved changes are committed and pushed straight onto it (usually no PR), then the SCENIC submodule pin is bumped. Work in a Coyote worktree, never in `submodules/Coyote` in place.
- Never hand-edit generated HDL in build dirs (`hw/**/build*/`). Edit `hw/` here or Coyote's templates/HDL on `integrations/SCENIC`.

## When compacting
Preserve the list of modified files (SCENIC and Coyote), the architectures and layers they touch, build/sim commands used and their results, the current task ID from `progress.md`, and any open known_issues IDs.
