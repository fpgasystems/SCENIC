/*
 * Copyright (c) 2025-2026,  Systems Group, ETH Zurich
 * All rights reserved.
 *
 * This file is part of the SCENIC network driver for Linux.
 *
 * This source code is free software; you can redistribute it and/or modify it
 * under the terms and conditions of the GNU General Public License,
 * version 2, as published by the Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
 * more details.
 *
 * The full GNU General Public License is included in this distribution in
 * the file called "COPYING". If not found, a copy of the GNU General Public  
 * License can be found <https://www.gnu.org/licenses/>.
 */

#ifndef _VFPGA_NET_H_
#define _VFPGA_NET_H_

// Include the FPGA device header for device-specific structures and definitions
#include "coyote_defs.h"
#include "coyote_setup.h"
#include "vfpga_isr.h"
#include "vfpga_uisr.h"
#include "vfpga_ops.h"
#include <linux/ethtool.h>

// Only declare the public interfaces for registering and unregistering the FPGA network device

/**
 * fpga_net_register - Register the FPGA network device
 * @priv: pointer to the FPGA device structure (for a vFPGA)
 * 
 * Returns 0 on success, negative error code on failure
 */
int vfpga_net_register(struct vfpga_dev *vfpga, uint64_t net_mac_addr);

/**
 * fpga_net_unregister - Unregister the FPGA network device
 * @priv: pointer to the FPGA device structure (for a vFPGA)
 */
void vfpga_net_unregister(struct vfpga_dev *vfpga);

/**
 * fpga_net_irq_dispatch - Dispatch network-related IRQs
 * @vfpga: pointer to the FPGA device structure (for a vFPGA)
 */
void vfpga_net_irq_dispatch(struct vfpga_dev *vfpga);

/**
 * fpga_net_check_completed - Check if a local operation has completed
 * @vfpga: pointer to the FPGA device structure (for a vFPGA)
 * @oper: Coyote operation type
 */
uint32_t vfpga_net_check_completed(struct vfpga_dev *vfpga, CoyoteOper oper);

/**
 * fpga_net_clear_completed - Clear the writeback entry after operation completion
 * @vfpga: pointer to the FPGA device structure (for a vFPGA)
 */
void vfpga_net_clear_completed(struct vfpga_dev *vfpga);


/**
 * Definition of all the registers required for talking to the HW 
 */
typedef enum {
    HOST_NETWORKING_PID_REG = 0,            // PID process ID for the transmission
    HOST_NETWORKING_BUFF_VADDR_REG = 1,     // Virtual address of the buffer for RX
    HOST_NETWORKING_BUFF_STRIDE_REG = 2,    // Stride between two packets in the RX buffer
    HOST_NETWORKING_RING_SIZE_REG = 3,      // Size of the ring buffer in number of packets 
    HOST_NETWORKING_RING_TAIL_REG = 4,      // Tail pointer of the ring buffer (updated by FPGA)
    HOST_NETWORKING_RING_HEAD_REG = 5,      // Head pointer of the ring buffer
    HOST_NETWORKING_IRQ_COALESCE_REG = 6    // IRQ coalescing timer in microseconds
} BenchmarkRegisters;

/**
 * Definition of the datatype for metatags in the descriptor ring 
 */
typedef struct {
    uint32_t possession_flag : 1; // 1 Bit 
    uint32_t packet_len : 28;      // 28 Bits
    uint32_t rsvd : 3;            // 3 Bits, not relevant   
} meta_tag_decoded_t; 

/**
 * Function for parsing meta tags from the descriptor ring
 */
meta_tag_decoded_t decode_meta_tag(uint32_t raw);

#endif