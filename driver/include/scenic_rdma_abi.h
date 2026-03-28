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

/**
 * @file scenic_rdma_abi.h
 *
 * @brief Structures used for communication between the RDMA core and the userspace library
 */
#ifndef _SCENIC_RDMA_ABI_H_
#define _SCENIC_RDMA_ABI_H_

#include <linux/types.h>

// Response structure for for ibv_create_cq
struct cyt_rdma_create_cq_resp {
    uint32_t cqn; 
    uint32_t entries; 
}; 

// Response structure for allocating user context 
struct cyt_rdma_alloc_ucontext_resp {
    // Maximum number of QPs supported by the FPGA-RDMA device
    uint32_t max_qp;

    // Maximum number of CQs supported by the FPGA-RDMA device 
    uint32_t max_cq;

    // Needs to communicate all the memory regions that we need for RDMA operations 
    uint64_t vfpga_ctrl_reg; 
    uint64_t vfpga_cnfg_reg;
    uint64_t vfpga_wb_reg;
}; 

struct cyt_rdma_alloc_pd_resp {
    uint32_t pdn; 
};

struct cyt_rdma_reg_mr_resp {
    uint32_t lkey; 
    uint32_t rkey; 
};

struct cyt_rdma_create_cq_req {
    uint32_t cqn; 
};

struct cyt_rdma_create_qp_cmd {
    uint32_t qpn; 
};

#endif