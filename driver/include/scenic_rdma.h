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

#ifndef _SCENIC_RDMA_H_
#define _SCENIC_RDMA_H_

#include "coyote_defs.h"
#include "coyote_setup.h"

#include "vfpga_isr.h"
#include "vfpga_uisr.h"
#include "vfpga_ops.h"

#include "scenic_rdma_abi.h"

#include <linux/ethtool.h>

/// @brief Register the SCENIC RDMA device with the RDMA core
int scenic_rdma_register(struct scenic_rdma_device *scenic_rdma_dev);

/// @brief Register the SCENIC RDMA device with the RDMA core
void scenic_rdma_deregister(struct scenic_rdma_device *scenic_rdma_dev);

#endif
