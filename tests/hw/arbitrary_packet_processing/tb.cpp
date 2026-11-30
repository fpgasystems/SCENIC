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

// C++ harness for the APP vFPGA: stream drivers and monitors with random back-pressure, an
// AXI4-Lite master, a golden model and the scenarios. Usage: Vtb_top [scenario ...]
// Every check is tagged with the bug ID it targets ("base": no known bug), so a FAIL names the bugs.

#include <algorithm>
#include <cstdio>
#include <deque>
#include <map>
#include <memory>
#include <random>
#include <set>
#include <string>
#include <vector>

#include "Vtb_top.h"
#include "verilated.h"

using Bytes = std::vector<uint8_t>;
using std::to_string;

// Register map of host_networking_axi_ctrl_parser.sv (64-bit AXI4-Lite, 8 B per register)
enum Reg { PID, BUFF_VADDR, STRIDE, RING_SIZE, RING_TAIL, RING_HEAD, IRQ_COALESCE, IRQ_TIMEOUT, ACTIVE, N_REGS };
constexpr uint32_t SLOT = 6144, MAX_PKT = SLOT - 4, NO_TIMEOUT = 0xffffffff, APP_PID = 9;
constexpr uint64_t BASE = 0x7f1234560000ull;

std::map<std::string, std::pair<int, std::string>> errs;  // per bug ID: error count, first message
void expect(bool ok, const std::string &bug, const std::string &msg) {
    if (!ok && !errs[bug].first++) errs[bug].second = msg;
}

struct Cmd { uint64_t vaddr; uint32_t len, opcode, strm, vfid, pid, last; };
struct Source { std::deque<Bytes> q; size_t off = 0; int gap_pct = 0; bool fire = false; };
struct Sink { Bytes cur; std::vector<Bytes> pkts; int ready_pct = 100; };

struct Tb {
    std::unique_ptr<Vtb_top> m;
    std::string tag;  // bug ID that errors are reported under
    std::mt19937 rng{1};
    Source rx, hr;
    Sink hs, tx;
    std::vector<Cmd> cmds;
    std::vector<std::pair<uint32_t, uint32_t>> irqs;  // {pid, value}
    int sq_ready_pct = 100, nt_ready_pct = 100;
    bool aw = false, w = false, b = false, ar = false, r = false, prev_v[3] = {}, prev_r[3] = {};

    explicit Tb(const char *tag, int rand_reset = 0) : tag(tag) {
        Verilated::randReset(rand_reset);  // 2: random initial values, exposes missing resets
        m = std::make_unique<Vtb_top>();
        m->rx_tvalid = m->hr_tvalid = m->axil_awvalid = m->axil_wvalid = m->axil_bready = 0;
        m->axil_arvalid = m->axil_rready = m->aresetn = 0;
        run(16);
        m->aresetn = 1;
        run(4);
    }
    ~Tb() { m->final(); }

    Bytes pkt(size_t len) { Bytes p(len); for (auto &x : p) x = rng(); return p; }
    bool chance(int pct) { return int(rng() % 100) < pct; }
    void run(int n) { while (n--) cycle(); }
    template <class F> bool wait(F done, int max) {
        while (max--) { cycle(); if (done()) return true; }
        return false;
    }

    // One clock: sample handshakes before the rising edge, drive new inputs after it.
    void cycle() {
        m->aclk = 0; m->eval();
        if (m->aresetn) sample();
        m->aclk = 1; m->eval();
        drive(rx, m->rx_tdata, m->rx_tkeep, m->rx_tlast, m->rx_tvalid);
        drive(hr, m->hr_tdata, m->hr_tkeep, m->hr_tlast, m->hr_tvalid);
        m->hr_tid = 0x2a;
        m->hs_tready = chance(hs.ready_pct);
        m->tx_tready = chance(tx.ready_pct);
        m->sq_ready = chance(sq_ready_pct);
        m->nt_ready = chance(nt_ready_pct);
    }

    void sample() {
        rx.fire = m->rx_tvalid && m->rx_tready;
        hr.fire = m->hr_tvalid && m->hr_tready;
        if (m->hs_tvalid && m->hs_tready) collect(hs, m->hs_tdata, m->hs_tkeep, m->hs_tlast, "host_send");
        if (m->tx_tvalid && m->tx_tready) collect(tx, m->tx_tdata, m->tx_tkeep, m->tx_tlast, "net_tx");
        expect(!m->tx_tvalid || m->tx_tid == 0x2a, tag, "net_tx: tid changed");
        if (m->sq_valid && m->sq_ready)
            cmds.push_back({m->sq_vaddr, m->sq_len, m->sq_opcode, m->sq_strm, m->sq_vfid, m->sq_pid, m->sq_last});
        if (m->nt_valid && m->nt_ready) irqs.push_back({m->nt_pid, m->nt_value});
        protocol(0, m->hs_tvalid, m->hs_tready, "host_send");
        protocol(1, m->sq_valid, m->sq_ready, "sq_wr");
        protocol(2, m->nt_valid, m->nt_ready, "notify");
        aw = m->axil_awvalid && m->axil_awready; w = m->axil_wvalid && m->axil_wready;
        b = m->axil_bvalid && m->axil_bready; ar = m->axil_arvalid && m->axil_arready;
        r = m->axil_rvalid && m->axil_rready;
    }

    void protocol(int i, bool v, bool rdy, const char *name) {  // valid must stay high until the handshake
        expect(!prev_v[i] || prev_r[i] || v, tag, std::string(name) + ": valid dropped without handshake");
        prev_v[i] = v; prev_r[i] = rdy;
    }

    template <class W> void collect(Sink &s, const W &data, uint64_t keep, bool last, const char *name) {
        int n = __builtin_popcountll(keep);
        expect(n && keep == (n == 64 ? ~0ull : (1ull << n) - 1) && (last || n == 64), tag, std::string(name) + ": bad tkeep");
        for (int i = 0; i < n; i++) s.cur.push_back(data[i / 4] >> (8 * (i % 4)));
        if (last) { s.pkts.push_back(s.cur); s.cur.clear(); }
    }

    template <class W, class K, class C> void drive(Source &s, W &data, K &keep, C &last, C &valid) {
        if (s.fire && (s.off += 64) >= s.q.front().size()) { s.q.pop_front(); s.off = 0; }
        if (valid && !s.fire) return;  // hold the beat until it is accepted
        valid = !s.q.empty() && !chance(s.gap_pct);
        if (!valid) return;
        size_t n = std::min<size_t>(64, s.q.front().size() - s.off);
        for (int i = 0; i < 16; i++) data[i] = 0;
        for (size_t i = 0; i < n; i++) data[i / 4] |= uint32_t(s.q.front()[s.off + i]) << (8 * (i % 4));
        keep = n == 64 ? ~0ull : (1ull << n) - 1;
        last = s.off + n == s.q.front().size();
    }

    void write(Reg reg, uint64_t v) {
        m->axil_awaddr = 8 * reg; m->axil_wdata = v; m->axil_wstrb = 0xff;
        m->axil_awvalid = m->axil_wvalid = m->axil_bready = 1;
        expect(wait([&] { if (aw) m->axil_awvalid = 0; if (w) m->axil_wvalid = 0; return b; }, 1000), tag, "AXI4-Lite write timeout");
        m->axil_awvalid = m->axil_wvalid = m->axil_bready = 0;
    }

    uint64_t read(Reg reg) {
        uint64_t v = 0;
        m->axil_araddr = 8 * reg; m->axil_arvalid = m->axil_rready = 1;
        expect(wait([&] { if (ar) m->axil_arvalid = 0; if (r) v = m->axil_rdata; return r; }, 1000), tag, "AXI4-Lite read timeout");
        m->axil_arvalid = m->axil_rready = 0;
        return v;
    }

    void configure(int ring, uint32_t coalesce = 0, uint64_t base = BASE) {
        write(PID, APP_PID); write(BUFF_VADDR, base); write(RING_SIZE, ring); write(RING_HEAD, 0);
        write(IRQ_COALESCE, coalesce); write(IRQ_TIMEOUT, NO_TIMEOUT); write(ACTIVE, 1);
    }

    // Queue packets on network RX and wait until all are delivered (or 5000 cycles pass: dropped).
    void send(const std::vector<Bytes> &pkts) {
        size_t n = std::max(hs.pkts.size(), cmds.size()) + pkts.size();
        for (auto &p : pkts) rx.q.push_back(p);
        wait([&] { return rx.q.empty(); }, 1000000);
        wait([&] { return hs.pkts.size() >= n && cmds.size() >= n; }, 5000);
    }

    // Golden model: packet i of `sent` is the (first + i)-th sq_wr command and host_send frame, written
    // to ring slot (slot + i) % ring as a 4 B meta tag {own:1, len:28, rsvd:3} followed by the payload.
    void check_rx(const std::vector<Bytes> &sent, int ring, int slot = 0, size_t first = 0, uint64_t base = BASE) {
        size_t n = first + sent.size();
        expect(cmds.size() == n && hs.pkts.size() == n, tag, "expected " + to_string(n) + " packets, got " +
               to_string(cmds.size()) + " sq_wr / " + to_string(hs.pkts.size()) + " host_send");
        for (size_t i = 0; first + i < std::min({n, cmds.size(), hs.pkts.size()}); i++) {
            const Cmd &c = cmds[first + i];
            const Bytes &p = sent[i], &got = hs.pkts[first + i];
            uint32_t meta = (1u << 31) | (uint32_t(p.size()) << 3);
            Bytes frame = {uint8_t(meta), uint8_t(meta >> 8), uint8_t(meta >> 16), uint8_t(meta >> 24)};
            frame.insert(frame.end(), p.begin(), p.end());
            uint64_t vaddr = base + uint64_t((slot + i) % ring) * SLOT;
            std::string id = to_string(p.size()) + " B packet: ";
            expect(c.opcode == 2 && c.strm == 1 && c.last && c.pid == APP_PID && c.vfid == 0, tag,  // LOCAL_WRITE, STRM_HOST
                   id + "bad sq_wr opcode/strm/last/pid/vfid");
            expect(c.vaddr == vaddr, tag, id + "sq_wr to slot " + to_string(int64_t(c.vaddr - base) / SLOT) +
                   ", expected " + to_string((slot + i) % ring));
            expect(c.len == frame.size(), tag, id + "sq_wr len " + to_string(c.len));
            expect(got == frame, tag, id + "host_send frame of " + to_string(got.size()) + " B, expected " +
                   to_string(frame.size()) + " B" + (got.size() == frame.size() ? " (data differs)" : ""));
        }
        expect(read(RING_TAIL) == (slot + sent.size()) % ring, tag, "RING_TAIL readback");
    }

    void check_irqs(size_t from, size_t n, const std::string &what) {
        expect(irqs.size() - from == n, tag, what + ": " + to_string(irqs.size() - from) + " notifies, expected " + to_string(n));
        for (size_t i = from; i < irqs.size(); i++) expect(irqs[i] == std::make_pair(APP_PID, 6u), tag, what + ": bad notify pid/value");
    }
};

std::vector<size_t> random_lens(int n) {  // 60..1514 B, avoiding the S4 tails (61..63 B in the last beat)
    std::mt19937 rng(n);
    std::vector<size_t> lens;
    while (int(lens.size()) < n)
        if (size_t len = 60 + rng() % 1455; len % 64 < 61) lens.push_back(len);
    return lens;
}

// Sends packets one at a time (or as one back-to-back burst) to a fresh DUT and checks them.
void rx_phase(const char *tag, const std::vector<size_t> &lens, bool burst = false, bool backpressure = false) {
    Tb tb(tag);
    tb.configure(1024);
    if (backpressure) { tb.hs.ready_pct = 60; tb.sq_ready_pct = 50; tb.rx.gap_pct = 20; }
    std::vector<Bytes> sent;
    for (size_t len : lens) sent.push_back(tb.pkt(len));
    if (burst) tb.send(sent);
    else for (auto &p : sent) tb.send({p});
    tb.check_rx(sent, 1024);
}

// Every last-beat size and jumbo frames, then 61..63 B tails, a back-to-back burst and oversize
// frames, each on a fresh DUT so that one bug does not mask another.
void rx_basic() {
    std::vector<size_t> lens;
    for (size_t len = 60; len < 124; len++)
        if (len % 64 < 61) lens.push_back(len);  // last beat 1..60 and 64 B
    for (size_t len = 1514; len < MAX_PKT; len += 509) lens.push_back(len);
    lens.push_back(MAX_PKT);
    rx_phase("base", lens);
    rx_phase("S4", {61, 62, 63, 125, 126, 127, 1517, 1518, 1519});
    rx_phase("N1", random_lens(64), true);

    Tb tb("S5");  // frames above the slot limit must not spill into the next slot
    tb.configure(64);
    tb.send({tb.pkt(MAX_PKT + 1)});
    tb.send({tb.pkt(9000)});
    for (auto &c : tb.cmds) expect(c.len <= SLOT, "S5", "sq_wr len " + to_string(c.len) + " exceeds the slot");
    Bytes small = tb.pkt(64);
    size_t first = tb.cmds.size();
    tb.send({small});
    tb.check_rx({small}, 64, first, first);
}

// The tail wraps while the host advances RING_HEAD; without that, no unconsumed slot is overwritten.
void ring() {
    {
        Tb tb("base");
        tb.configure(8);
        std::vector<Bytes> sent;
        for (size_t len : random_lens(20)) {
            sent.push_back(tb.pkt(len));
            tb.send({sent.back()});
            tb.write(RING_HEAD, sent.size() % 8);
        }
        tb.check_rx(sent, 8);
    }
    Tb tb("S1");
    tb.configure(8);
    std::vector<Bytes> sent;
    for (int i = 0; i < 12; i++) { sent.push_back(tb.pkt(100 + i)); tb.send({sent.back()}); }
    size_t got = tb.cmds.size();
    std::set<uint64_t> slots;
    for (auto &c : tb.cmds) slots.insert(c.vaddr);
    expect(got == 7 || got == 8, "S1", to_string(got) + " packets written into 8 slots while RING_HEAD stayed 0");
    expect(slots.size() == got, "S1", "a slot was overwritten before the host consumed it");
    if (got > 8) return;
    tb.check_rx({sent.begin(), sent.begin() + got}, 8);
    tb.write(RING_HEAD, got % 8);  // the host consumes everything: reception resumes
    std::vector<Bytes> more = {tb.pkt(200), tb.pkt(300)};
    for (auto &p : more) tb.send({p});
    tb.check_rx(more, 8, got % 8, got);
}

// Random back-pressure on host_send and sq_wr and gaps on RX; one packet at a time to stay clear of N1.
void backpressure() { rx_phase("S3", random_lens(40), false, true); }

// Coalescing, timeout, ACTIVE gating, lowering IRQ_COALESCE, and back-pressure on notify.
void irq() {
    {
        Tb tb("base");
        auto rx = [&](int n) { size_t from = tb.irqs.size(); while (n--) tb.send({tb.pkt(100)}); return from; };
        tb.configure(64, 3);
        tb.check_irqs(rx(8), 2, "coalesce=3, 8 packets");
        tb.write(IRQ_COALESCE, 100);
        tb.write(IRQ_TIMEOUT, 2000);
        tb.run(3000);  // let a pending timer expire
        size_t from = rx(2);
        tb.run(3000);
        tb.check_irqs(from, 1, "timeout=2000, 2 packets");
        tb.write(ACTIVE, 0);
        size_t cmds = tb.cmds.size();
        from = rx(3);
        tb.run(3000);
        tb.check_irqs(from, 0, "ACTIVE=0");
        expect(tb.cmds.size() == cmds, "base", "ACTIVE=0: packets written to the host");
        tb.tag = "N2";  // a coalesce value below the current count must not stall interrupts
        tb.write(IRQ_TIMEOUT, NO_TIMEOUT);
        tb.write(IRQ_COALESCE, 0);
        tb.write(ACTIVE, 1);
        tb.check_irqs(rx(2), 2, "coalesce lowered to 0, 2 packets");
    }
    Tb tb("S6");  // notify held off: valid must stay high and no interrupt may be lost
    tb.configure(64);
    tb.nt_ready_pct = 0;
    for (int i = 0; i < 4; i++) tb.send({tb.pkt(100)});
    tb.nt_ready_pct = 100;
    tb.run(200);
    expect(!tb.irqs.empty(), "S6", "no notify delivered");
}

// RING_TAIL is 0 after reset, and ACTIVE 1->0->1 with a new buffer restarts at slot 0.
void reopen() {
    Tb tb("S2", 2);
    expect(tb.read(RING_TAIL) == 0, "S2", "RING_TAIL not 0 after reset (random init)");
    tb.configure(16);
    for (int i = 0; i < 5; i++) tb.send({tb.pkt(100)});
    tb.write(ACTIVE, 0);
    tb.configure(16, 0, 0x7f00aa000000ull);
    expect(tb.read(RING_TAIL) == 0, "S2", "RING_TAIL not 0 after re-open");
    Bytes p = tb.pkt(100);
    tb.send({p});
    tb.check_rx({p}, 16, 0, 5, 0x7f00aa000000ull);
}

// host_recv[0] reaches network TX unchanged (data, tkeep, tlast, tid), with back-pressure.
void tx() {
    Tb tb("S8");
    tb.hr.gap_pct = 20; tb.tx.ready_pct = 60;
    std::vector<Bytes> sent;
    for (size_t len = 1; len <= 130; len++) sent.push_back(tb.pkt(len));
    for (size_t len : {1514, 6140, 9000}) sent.push_back(tb.pkt(len));
    for (auto &p : sent) tb.hr.q.push_back(p);
    tb.wait([&] { return tb.tx.pkts.size() >= sent.size(); }, 100000);
    expect(tb.tx.pkts == sent, "S8", "TX stream differs from host_recv input");
}

// Reset values and read-only registers (S11); every read/write register reads back (N3).
void regmap() {
    Tb tb("S11");
    const uint64_t reset[N_REGS] = {0, 0, SLOT, 0, 0, 0, 0, 0, 0};
    const uint64_t val[N_REGS] = {0x15, 0x7abcdef01000ull, 0x5a5a, 0x123, 0x5a5a, 0x45, 0x77, 0x12345, 1};
    for (int i = 0; i < N_REGS; i++) expect(tb.read(Reg(i)) == reset[i], "S11", "reg " + to_string(i) + " reset value");
    for (int i = 0; i < N_REGS; i++) tb.write(Reg(i), val[i]);
    for (int i = 0; i < N_REGS; i++) {
        bool ro = i == STRIDE || i == RING_TAIL;
        uint64_t got = tb.read(Reg(i)), want = ro ? reset[i] : val[i];
        expect(got == want, ro ? "S11" : "N3", "reg " + to_string(i) + " reads " + to_string(got) + ", expected " + to_string(want));
    }
}

struct Scenario { const char *name, *bugs; void (*fn)(); };
const Scenario scenarios[] = {
    {"rx_basic", "S4 S5 N1", rx_basic}, {"ring", "S1", ring}, {"backpressure", "S3", backpressure},
    {"irq", "S6 N2", irq}, {"reopen", "S2", reopen}, {"tx", "S8", tx}, {"regmap", "S11 N3", regmap},
};

int main(int argc, char **argv) {
    std::vector<std::string> sel(argv + 1, argv + argc);
    int runs = 0, fails = 0;
    for (const Scenario &s : scenarios) {
        if (!sel.empty() && std::find(sel.begin(), sel.end(), s.name) == sel.end()) continue;
        errs.clear();
        s.fn();
        runs++;
        fails += !errs.empty();
        printf("%s  %-13s [%s]\n", errs.empty() ? "PASS" : "FAIL", s.name, s.bugs);
        for (auto &[bug, e] : errs) printf("      %-4s %3d error(s), first: %s\n", bug.c_str(), e.first, e.second.c_str());
    }
    printf("%d/%d scenarios passed\n", runs - fails, runs);
    return runs ? fails != 0 : 2;
}
