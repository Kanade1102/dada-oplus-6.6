# SPDX-License-Identifier: GPL-2.0-only
obj-y += sched_assist/ frame_boost/ dada_healthinfo.o
subdir-ccflags-y += -I$(srctree) -I$(srctree)/drivers/dada/sched_assist -I$(srctree)/drivers/dada/frame_boost
subdir-ccflags-y += -DCONFIG_OPLUS_SYSTEM_KERNEL_QCOM=1 -DCONFIG_OPLUS_SCHED_GROUP_OPT=1
subdir-ccflags-y += -DCONFIG_OPLUS_FEATURE_SCHED_ASSIST=1 -DCONFIG_OPLUS_FEATURE_FRAME_BOOST=1
