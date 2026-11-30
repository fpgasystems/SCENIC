#!/usr/bin/env bash
# This file is part of SCENIC
#
# MIT Licence
# Copyright (c) 2026, Systems Group, ETH Zurich
# All rights reserved.
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

# Build and run the APP testbench. Usage: ./run.sh [scenario ...]   (default: all)
# Environment: VERILATOR (default: verilator, needs >= 5), COYOTE (default: submodules/Coyote),
#              RTL (default: hw/base/arbitrary_packet_processing)
set -euo pipefail

TB=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$TB/../../.." && pwd)
COYOTE=${COYOTE:-$ROOT/submodules/Coyote}
RTL=${RTL:-$ROOT/hw/base/arbitrary_packet_processing}
VERILATOR=${VERILATOR:-verilator}
BUILD=$TB/build
PKG=$COYOTE/hw/hdl/pkg

[ -f "$PKG/lynx_intf.sv" ] || { echo "Coyote not found at $COYOTE (git submodule update --init, or set COYOTE)" >&2; exit 1; }

# Only the non-CDC path is tested: drop the hard-coded `define EN_CDC until it is a build option.
mkdir -p "$BUILD"
sed '/^`define EN_CDC/d' "$RTL/vfpga_top.svh" > "$BUILD/vfpga_top.svh"

$VERILATOR --cc --exe --build -j 4 --top-module tb_top --Mdir "$BUILD/obj" \
    -DSYNTHESIS -Wno-fatal -Wno-WIDTH -Wno-PINMISSING -Wno-CASEINCOMPLETE -I"$BUILD" -I"$PKG" \
    "$TB/tb_top.sv" "$PKG/axi_macros.svh" "$PKG/axi_intf.sv" "$PKG/lynx_intf.sv" \
    "$RTL/hdl/host_networking_axi_ctrl_parser.sv" "$RTL/hdl/host_networking_top.sv" "$TB/tb.cpp"

"$BUILD/obj/Vtb_top" "$@"
