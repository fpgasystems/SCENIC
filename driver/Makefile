###############################################################################
# Copyright (c) 2026,  Systems Group, ETH Zurich
# All rights reserved.
# 
# This file is part of the SCENIC network driver for Linux.
#
# This source code is free software; you can redistribute it and/or modify it
# under the terms and conditions of the GNU General Public License,
# version 2, as published by the Free Software Foundation.
#
# This program is distributed in the hope that it will be useful, but WITHOUT
# ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
# FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
# more details.
#
# The full GNU General Public License is included in this distribution in
# the file called "COPYING". If not found, a copy of the GNU General Public  
# Licence can be found <https://www.gnu.org/licenses/>.
###############################################################################

# Target platform: ultrascale_plus for u55c, u250, u280 or versal for v80
TARGET_PLATFORM ?= ultrascale_plus

# Target output name
obj-m := scenic_driver.o

# Enable SCENIC in Coyote build process
EXTRA_CFLAGS += -DEN_SCENIC

# Pre-requisites that need to be compiled for the Coyote driver
scenic_driver-objs := src/coyote_driver.o 
scenic_driver-objs += src/coyote_setup.o 
scenic_driver-objs += src/coyote_sysfs.o 

ifeq ($(TARGET_PLATFORM), versal)
scenic_driver-objs += src/platform/pci_qdma.o
EXTRA_CFLAGS += -DPLATFORM_VERSAL
else ifeq ($(TARGET_PLATFORM), ultrascale_plus)
scenic_driver-objs += src/platform/pci_xdma.o
EXTRA_CFLAGS += -DPLATFORM_ULTRASCALE_PLUS
else
$(error "Unsupported TARGET_PLATFORM specified. Supported options are: ultrascale_plus, versal")
endif
scenic_driver-objs += src/platform/pci_util.o

scenic_driver-objs += src/reconfig/reconfig_hw.o 
scenic_driver-objs += src/reconfig/reconfig_isr.o
scenic_driver-objs += src/reconfig/reconfig_mem.o
scenic_driver-objs += src/reconfig/reconfig_ops.o

scenic_driver-objs += src/vfpga/vfpga_gup.o 
scenic_driver-objs += src/vfpga/vfpga_hw.o 
scenic_driver-objs += src/vfpga/vfpga_isr.o 
scenic_driver-objs += src/vfpga/vfpga_ops.o 
scenic_driver-objs += src/vfpga/vfpga_uisr.o 

# SCENIC network driver files
scenic_driver-objs += src/scenic/scenic_rdma.o
scenic_driver-objs += src/scenic/scenic_setup.o
scenic_driver-objs += src/scenic/vfpga_net.o

# Location of the Linux kernel header files, we will be building within the context of the kernel's Makefile (the flag -C sets the context)
# This gives us access to all the Linux kernel functionality, typically implemented in <linux/*.h> and <asm/*.h>
KERNEL_DIR ?= /lib/modules/$(shell uname -r)/build

BUILD_DIR := $(shell pwd)/build
COYOTE_DIR = $(shell pwd)/../submodules/Coyote/driver

EXTRA_CFLAGS += -std=gnu11 -Wno-declaration-after-statement -I$(PWD)/build/include -I$(PWD)/build/include/scenic -I$(PWD)/build/include/reconfig -I$(PWD)/build/include/vfpga -I$(PWD)/build/include/platform

# To avoid polluting the source files with a bunch of build (*.o, *.mod etc.) files, the source files are temporarily copied to the build folder for compilation
all:
	mkdir -p $(BUILD_DIR)
	cp Makefile $(BUILD_DIR)
	
	mkdir -p $(BUILD_DIR)/src/scenic
	mkdir -p $(BUILD_DIR)/include/scenic
	cp -r src/* $(BUILD_DIR)/src/scenic
	cp -r include/* $(BUILD_DIR)/include/scenic
	
	cp -r $(COYOTE_DIR)/src/* $(BUILD_DIR)/src/
	cp -r $(COYOTE_DIR)/include/* $(BUILD_DIR)/include/
	echo $(EXTRA_CFLAGS)

	$(MAKE) -C $(KERNEL_DIR) M=$(BUILD_DIR) modules
	rm -rf $(BUILD_DIR)/src $(BUILD_DIR)/include $(BUILD_DIR)/Makefile

clean:
	rm -rf build
