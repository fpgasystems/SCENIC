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

#include "scenic_setup.h"

int setup_scenic_rdma_device(struct bus_driver_data *data, struct device *dev) {
    int ret_val = 0;

    // Allocate global SCENIC RDMA device & store in bus_driver_data struct 
    struct scenic_rdma_device *scenic_rdma_dev = devm_kzalloc(dev, sizeof(struct scenic_rdma_device), GFP_KERNEL);

    if (!scenic_rdma_dev) {
        pr_err("could not allocate scenic rdma device\n");
        ret_val = -ENOMEM;
    }

    scenic_rdma_dev->bd_data = data;
    data->scenic_rdma_dev = scenic_rdma_dev;
    
    // Register the device
    ret_val = scenic_rdma_register(scenic_rdma_dev); 
    if (ret_val) {
        pr_err("could not register scenic rdma device\n");
        devm_kfree(dev, scenic_rdma_dev);
        data->scenic_rdma_dev = NULL;
        return ret_val;
    }

    // Iterate through the vFPGAs and assign the SCENIC RDMA device
    for (int i = 0; i < data->n_fpga_reg; i++) {
        data->vfpga_dev[i].scenic_rdma_dev = data->scenic_rdma_dev; 
    }

    dbg_info("scenic rdma devices allocated and registered\n");
    return 0;
}

int setup_scenic_net_device(struct bus_driver_data *data) {
    // Allocate and register netdev for vFPGA #0
    data->vfpga_dev[SCENIC_NETDEV_VFPGA_ID].ndev = alloc_etherdev(sizeof(struct vfpga_dev *));
    if (!data->vfpga_dev[SCENIC_NETDEV_VFPGA_ID].ndev) {
        pr_err("could not allocate etherdev structure for the network device\n");
        return -ENOMEM;
    }
    dbg_info("allocated etherdev structure for the network device\n");

    int ret_val = vfpga_net_register(&data->vfpga_dev[SCENIC_NETDEV_VFPGA_ID], data->net_mac_addr); 
    dbg_info("network device registered\n");

    return ret_val;
}

void release_scenic_rdma_device(struct bus_driver_data *data, struct device *dev) {
    scenic_rdma_deregister(data->scenic_rdma_dev);
    dbg_info("scenic rdma device deregistered\n");

    devm_kfree(dev, data->scenic_rdma_dev);
    dbg_info("scenic rdma device freed\n");
}

void release_scenic_net_device(struct bus_driver_data *data) {
    vfpga_net_unregister(&data->vfpga_dev[SCENIC_NETDEV_VFPGA_ID]);
    dbg_info("network device unregistered\n");

    free_netdev(data->vfpga_dev[SCENIC_NETDEV_VFPGA_ID].ndev);
    dbg_info("network device freed\n");
}
