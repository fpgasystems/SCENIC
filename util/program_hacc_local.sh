#!/bin/bash

######################################################################################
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
######################################################################################

CLI_PATH=/opt/hdev/cli

usage() {
  echo "Usage: $0 [-b <bitstream_path>] [-d <driver_path>] [-i <device_index>[,<device_index>,...]]"
  echo ""
  echo "  -b  Path to bitstream. If omitted, bitstream programming is skipped."
  echo "  -d  Path to driver (.ko). If omitted, driver insertion is skipped."
  echo "  -i  Comma-separated list of hdev device indices to target (default: 1)."
  echo ""
  echo "At least one of -b or -d must be provided. Up to 4 devices are supported."
  echo ""
  echo "Examples:"
  echo "  $0 -b /path/to/bitstream.bit -d /path/to/driver.ko -i 1"
  echo "  $0 -b /path/to/bitstream.bit -i 1,2"
  echo "  $0 -d /path/to/driver.ko -i 1,2,3"
  exit 0
}

BITSTREAM_PATH=""
DRIVER_PATH=""
DEVICE_INDICES_STR=""

while getopts "hb:d:i:" opt; do
  case $opt in
    h) usage ;;
    b) BITSTREAM_PATH="$OPTARG" ;;
    d) DRIVER_PATH="$OPTARG" ;;
    i) DEVICE_INDICES_STR="$OPTARG" ;;
    *) usage ;;
  esac
done

# Default to device 1 if not specified
if [ -z "$DEVICE_INDICES_STR" ]; then
  DEVICE_INDICES_STR="1"
fi

# Parse comma-separated device indices into an array
IFS=',' read -ra DEVICES <<< "$DEVICE_INDICES_STR"

# Validate at least one action is requested
if [ -z "$BITSTREAM_PATH" ] && [ -z "$DRIVER_PATH" ]; then
  echo "Error: At least one of -b (bitstream) or -d (driver) must be provided."
  exit 1
fi

# Validate device count
if [ ${#DEVICES[@]} -gt 4 ]; then
  echo "Error: At most 4 devices are supported."
  exit 1
fi

# Check Vivado is available if programming a bitstream
if [ -n "$BITSTREAM_PATH" ]; then
  if ! [ -x "$(command -v vivado)" ]; then
    echo "Error: Vivado not found. Please make sure Vivado is installed."
    exit 1
  fi
fi

# Remove any existing drivers (causes DMA core to shut down gracefully before PCIe hotplug)
if lsmod | grep -q "^coyote_driver"; then
  sudo rmmod coyote_driver
fi

if lsmod | grep -q "^scenic_driver"; then
  sudo rmmod scenic_driver
fi

# Also attempt to remove the AMI driver (only applicable to the V80 with AVED/SLASH)
if lsmod | grep -q "^ami"; then
  sudo rmmod ami
fi

# Per-device: program bitstream and collect network addresses
IP_HEX_LIST=()
MAC_HEX_LIST=()

for DEV in "${DEVICES[@]}"; do
  # Get IP and MAC address for this device
  IP_ADDRESS=$($CLI_PATH/hdev get network -d $DEV | awk -v dev="${DEV}:" '$1 == dev {print $2}')
  MAC_ADDRESS=$($CLI_PATH/hdev get network -d $DEV | awk -v dev="${DEV}:" '$1 == dev {print $3}' | tr -d '()')
  IP_HEX=$($CLI_PATH/common/address_to_hex IP $IP_ADDRESS)
  MAC_HEX=$($CLI_PATH/common/address_to_hex MAC $MAC_ADDRESS)
  IP_HEX_LIST+=("$IP_HEX")
  MAC_HEX_LIST+=("$MAC_HEX")

  if [ -n "$BITSTREAM_PATH" ]; then
    echo "** Programming device $DEV with $BITSTREAM_PATH"
    $CLI_PATH/hdev program vivado -b $BITSTREAM_PATH -d $DEV
    if [ $? -ne 0 ]; then
      echo "Error: Failed to program device $DEV with the bitstream."
      exit 1
    fi
  fi
done

# Driver insertion
if [ -n "$DRIVER_PATH" ]; then
  IP_PARAM=$(IFS=','; echo "${IP_HEX_LIST[*]}")
  MAC_PARAM=$(IFS=','; echo "${MAC_HEX_LIST[*]}")

  echo "** Inserting driver from $DRIVER_PATH"
  for i in "${!DEVICES[@]}"; do
    echo "**   Device ${DEVICES[$i]}: IP=${IP_HEX_LIST[$i]}, MAC=${MAC_HEX_LIST[$i]}"
  done
  sudo insmod $DRIVER_PATH ip_addr=$IP_PARAM mac_addr=$MAC_PARAM
  if [ $? -ne 0 ]; then
    echo "Error: Failed to insert driver."
    exit 1
  fi
fi

# Final greetings
echo "** It's Coyote after all, so thoughts & prayers!"
echo "** Lasciate ogni speranza, voi ch'entrate - Ihr, die ihr hier eintretet, lasst alle Hoffnung fahren"
