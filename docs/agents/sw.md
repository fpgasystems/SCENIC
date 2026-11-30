# Software (`submodules/rdma-core`)

**Purpose:** user-space verbs on top of Coyote's RDMA stack. SCENIC has no `sw/` directory yet; all software lives in forked submodules. Refs: rdma-core `eb49c2e5` (fork `fpgasystems/rdma-core`, branch `integrations/SCENIC`, rebased on upstream master). Line numbers below are for this commit.

## rdma-core: `providers/scenic_ib`
| File | Role |
|---|---|
| `CMakeLists.txt` | Compiles `submodules/Coyote/sw/src/*.cpp` into a static `Coyote` lib (`EN_AVX=1` by default: `-DEN_AVX -mavx`; `-O3`) and links it into the provider. Registered in the top-level `CMakeLists.txt:746` |
| `scenic_ib.c` | Verbs provider (`PROVIDER_DRIVER(scenic_ib, ...)`) |
| `cthread_bridge.{h,cpp}` | C wrapper around `coyote::cThread` (create, userMap, QP context, ARP, invoke RDMA, completion counters) |
| `coyote_rdma_abi.h` | Copy of the kernel udata structs ([scenic_rdma_abi.h](../../driver/include/scenic_rdma_abi.h)) |

Build: `cd submodules/rdma-core && ./build.sh` → `build/lib/libscenic_ib-rdmav*.so`. Device match: PCI `10ee:903f` (`scenic_ib.c` match table, ~`:771-789`).

**Verbs → cThread mapping (`scenic_ib.c`):**
- `create_qp` (`:386`): one `cThread` per QP, created with `cthread_create(1, getpid(), 0, NULL)` (`:397`), i.e. **vFPGA 1 on FPGA 0, hard-coded**. The QPN comes from the cThread and is passed to the kernel. All MRs registered so far are `userMap`ped into the new cThread (`:434`).
- `reg_mr` (`:123`): kernel call (fixed keys), then `cthread_user_map` into every existing QP's cThread (`:170`), so the TLBs are filled per QP.
- `modify_qp` (`:497`): on RTR it sets the remote QPN/rkey/PSN/IP (IP taken from the GID), runs an ARP lookup and writes the QP context. On RTS it writes the remote PSN.
- `post_send` (`:563`): only `IBV_WR_RDMA_WRITE` and `IBV_WR_RDMA_READ`. When the rkey changes, the QP context is rewritten first (`cthread_write_qp_ctx(..., 0, 1)`), then the provider calls `cthread_invoke_rdma`. There is no `post_recv`, so SEND/RECV is unsupported.
- `poll_cq` (`:283`): completions come from per-QP cThread completion counters (`checkCompleted` for RDMA WRITE/READ), not from a hardware CQ.

## Running verbs applications (perftest)
rdma-core is built in place (`-DIN_PLACE=1`): its `libibverbs` loads providers from `build/`. `source util/scenic_env.sh` prepends `submodules/rdma-core/build/lib` to `LD_LIBRARY_PATH`, so any verbs application (`ibv_devinfo`, the distribution's perftest, user code) uses that `libibverbs` and finds `scenic_ib`. The system `libibverbs` cannot load the provider (private ABI tied to the rdma-core version). perftest is not a submodule: use the distribution package and record its version with results.

## libcoyote / pyCoyote
- Coyote apps use `coyote::cThread` directly (`submodules/Coyote/sw`). See Coyote's `docs/agents/software.md` on master.
- pyCoyote is not a SCENIC submodule yet. The plan is to use pyCoyote/libcoyote unchanged, without SCENIC wrappers.
