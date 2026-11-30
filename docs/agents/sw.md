# Software (`submodules/rdma-core`, `submodules/perftest`)

**Purpose:** user-space verbs on top of Coyote's RDMA stack. SCENIC has no `sw/` directory yet; all software lives in forked submodules. Refs: rdma-core `9d08fec5` (fork `fpgasystems/rdma-core`, branch `integrations/SCENIC`, rebased on upstream master), perftest `c70ec4c5` (fork by maximilianheer). Line numbers below are for these commits.

## rdma-core: `providers/scenic_ib`
| File | Role |
|---|---|
| `CMakeLists.txt` | Compiles `submodules/Coyote/sw/src/*.cpp` into a static `Coyote` lib (`EN_AVX=1`, `-march=native`) and links it into the provider. Registered in the top-level `CMakeLists.txt:746` |
| `scenic_ib.c` | Verbs provider (`PROVIDER_DRIVER(scenic_ib, ...)`) |
| `cthread_bridge.{h,cpp}` | C wrapper around `coyote::cThread` (create, userMap, QP context, ARP, invoke RDMA, completion counters) |
| `coyote_rdma_abi.h` | Copy of the kernel udata structs ([scenic_rdma_abi.h](../../driver/include/scenic_rdma_abi.h)) |

Build: `cd submodules/rdma-core && ./build.sh` → `build/lib/libscenic_ib-rdmav*.so`. Device match: PCI `10ee:903f` (`scenic_ib.c` match table, ~`:776-784`).

**Verbs → cThread mapping (`scenic_ib.c`):**
- `create_qp` (`:390`): one `cThread` per QP, created with `cthread_create(1, getpid(), 0, NULL)` (`:401`), i.e. **vFPGA 1 on FPGA 0, hard-coded**. The QPN comes from the cThread and is passed to the kernel. All MRs registered so far are `userMap`ped into the new cThread (`:434`).
- `reg_mr` (`:123`): kernel call (fixed keys), then `cthread_user_map` into every existing QP's cThread (`:170`), so the TLBs are filled per QP.
- `modify_qp` (`:498`): on RTR it sets the remote QPN/rkey/PSN/IP (IP taken from the GID), runs an ARP lookup and writes the QP context. On RTS it writes the remote PSN.
- `post_send` (`:564`): only `IBV_WR_RDMA_WRITE` and `IBV_WR_RDMA_READ`. When the rkey changes, the QP context is rewritten first (`cthread_write_qp_ctx(..., 0, 1)`), then the provider calls `cthread_invoke_rdma`. There is no `post_recv`, so SEND/RECV is unsupported.
- `poll_cq` (`:285`): completions come from per-QP cThread completion counters (`checkCompleted` for RDMA WRITE/READ), not from a hardware CQ.

## perftest fork
Upstream perftest plus data validation for RDMA write/read (`4f48008d`) and `export_paths.sh`. That script sets `LD_LIBRARY_PATH` and `RDMA_PROVIDER_PATH` to `../rdma-core/build/lib`. Build: `./autogen.sh && ./configure && make`, then `source export_paths.sh` before running `ib_write_bw`/`ib_read_lat` etc.

## libcoyote / pyCoyote
- Coyote apps use `coyote::cThread` directly (`submodules/Coyote/sw`). See Coyote's `docs/agents/software.md` on master.
- pyCoyote is not a SCENIC submodule yet. The plan is to use pyCoyote/libcoyote unchanged, without SCENIC wrappers.
