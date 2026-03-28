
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

#ifndef _SCENIC_SETUP_H_
#define _SCENIC_SETUP_H_

#include "coyote_defs.h"
#include "scenic_rdma.h"

/// Allocates and sets up the global SCENIC RDMA device, compatible with rdmacore
int setup_scenic_rdma_device(struct bus_driver_data *data, struct device *dev);

/// Allocates and sets up the network device for vFPGA #0, registered as a netdev in Linux
int setup_scenic_net_device(struct bus_driver_data *data);

/// Deregisters and deallocates the global SCENIC RDMA device
void release_scenic_rdma_device(struct bus_driver_data *data, struct device *dev);

/// Unregisters and deallocates the network device for vFPGA #0
void release_scenic_net_device(struct bus_driver_data *data);

#endif