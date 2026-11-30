# Arbitrary packet processing (APP) testbench

End-to-end testbench for the APP vFPGA (`hw/base/arbitrary_packet_processing`), using Verilator and a C++ harness. You do not need Vivado.

## Running it

```bash
./run.sh                 # build and run all scenarios
./run.sh irq reopen      # run only the named scenarios
```

`run.sh` reads three environment variables. `VERILATOR` is the Verilator command, default `verilator`. Use version 5 or later: 4.x cannot parse the interface-array ports in `host_networking_top.sv`. `COYOTE` is the Coyote checkout, default `submodules/Coyote` (run `git submodule update --init` first). `RTL` is the APP RTL directory. Without a local Verilator 5:

```bash
W=$(git rev-parse --show-toplevel)
VERILATOR="docker run --rm -u $(id -u):$(id -g) -e CCACHE_DISABLE=1 -v $W:$W -w $PWD verilator/verilator:v5.020" ./run.sh
```

Each scenario prints `PASS` or `FAIL`. Every check is tagged with the bug ID it targets, so a failure lists each bug it hit, with an error count and the first message. The tag `base` means a check with no known bug. The exit code is non-zero if any scenario fails.

## Files

- `tb_top.sv`. It contains three parts:
  - a subset of Coyote's `lynxTypes`, which Coyote renders from a template at `make project`;
  - the top level, which replaces `design_user_logic`, includes `vfpga_top.svh` and turns the interfaces into plain ports;
  - behavioural models of the IPs. The two `axis_data_fifo`s are modelled in packet mode. The Coyote register slices are wires, because a slice adds only latency.

  The interfaces themselves come from `$COYOTE/hw/hdl/pkg`.
- `tb.cpp`. Stream drivers and monitors with random back-pressure, an AXI4-Lite master, the golden model and the scenarios. Per packet, the golden model expects an `sq_wr` LOCAL_WRITE to `BUFF_VADDR + slot*6144` with length `len+4`. On `host_send` it expects a 4 B meta tag `{own:1, len:28, rsvd:3}` followed by the payload.

Only the non-CDC path is tested. `run.sh` removes the hard-coded `` `define EN_CDC`` from a copy of `vfpga_top.svh`.

## Scenarios (status on RTL `6581f62`)

Each phase runs on a fresh DUT, so one bug cannot hide another.

| Scenario | Checks | Fails today on |
|---|---|---|
| `rx_basic` | Every last-beat size (1..60 and 64 B) and frames up to 6140 B, sent one at a time (`base`). Last beats of 61..63 B (S4). 64 back-to-back packets (N1). 6141 B and 9000 B frames: `sq_wr` len must stay at or below 6144, and the next packet must arrive intact (S5). | S4, N1, S5 |
| `ring` | 20 packets into 8 slots while the host advances `RING_HEAD` (`base`). With `RING_HEAD` fixed, no slot is overwritten, and reception resumes once the head moves (S1). | S1 |
| `backpressure` | Random `tready` on `host_send`, random `ready` on `sq_wr`, gaps on RX; packets sent one at a time | S3 |
| `irq` | Coalescing, timeout and `ACTIVE` gating (`base`). Lowering `IRQ_COALESCE` below the current count (N2). `notify` held off: `valid` must stay high until `ready` (S6). | N2, S6 |
| `reopen` | `RING_TAIL` is 0 after reset (with random initial values) and after `ACTIVE` goes 1→0→1 | S2 |
| `tx` | `host_recv[0]` reaches network TX unchanged (data, tkeep, tlast, tid) under back-pressure | passes (S8) |
| `regmap` | Reset values and read-only registers (S11). Read-back of every read/write register (N3). | N3 |

Bugs S1..S11 are from the SCENIC plan. This testbench found three more:

- **N1.** `data_stream_ready_in` is registered and stays high for one cycle after the FSM has used the last beat. With packets queued back to back, this pops a beat of the next packet. Under back-pressure, it also pops beats that were never sent (S3).
- **N2.** The coalescing counter compares with `==`, so lowering `IRQ_COALESCE` below the current count stalls interrupts.
- **N3.** Only `STRIDE` and `RING_TAIL` read back; every read/write register reads 0.

Not covered: S9 (MMCM lock, CDC path only) and S10 (declaration order, which Verilator accepts).
