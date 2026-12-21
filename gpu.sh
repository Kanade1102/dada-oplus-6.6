#!/bin/bash
set -euo pipefail
root=$1
geas=$root/geas
gpu=$root/graphics-kernel
mkdir -p "$geas"
cp dada_geas.[ch] "$root/game_opt/geas_ctrl.h" "$geas/"
echo 'obj-m := dada_geas.o' > "$geas/Kbuild"
make -C "$root/ack" M="$geas" ARCH=arm64 LLVM=-18 KBUILD_EXTRA_SYMBOLS="$root/game_opt/Module.symvers" modules
cp "$geas/dada_geas.ko" out/
[[ $(git -C ../dada-gpu66 rev-parse HEAD) == b4e78a867ebdd3a4d340fab4446a87bf99f65a1f ]]
cp -r qcom ../dada-gpu66/qcom/opensource/{graphics-kernel,synx-kernel} "$root/"
sed -i '/#include <linux\/io-pgtable.h>/a #include <linux/qcom-io-pgtable.h>' "$gpu/kgsl_iommu.h"
sed -i '/#include "kgsl_bus.h"/a #include "dada_geas.h"
/ab = _ab_buslevel_update(pwr, pwr->ddr_table\[buslevel\]);/a\
\t\tdada_geas_bus_vote(\&buslevel, \&ab, min_t(int, pwr->ddr_table_count - 1, pwr->pwrlevels[0].bus_max));\
\t\tpwr->cur_dcvs_buslevel = buslevel;
' "$gpu/kgsl_bus.c"
make -C "$root/ack" M="$gpu" ARCH=arm64 LLVM=-18 CONFIG_ARCH_SUN=y KERNEL_SRC="$root/ack" \
    EXTRA_CFLAGS="-I$geas -I$root/qcom/include" -j4 kgsl_bus.o
