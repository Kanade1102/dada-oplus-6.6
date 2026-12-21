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
    CONFIG_DEVFREQ_GOV_QCOM_ADRENO_TZ=m CONFIG_DEVFREQ_GOV_QCOM_GPUBW_MON=m \
    EXTRA_CFLAGS="-I$geas -I$root/qcom/include -DCONFIG_QCOM_RPROC_COMMON_MODULE=1 \
        -DCONFIG_DEVFREQ_GOV_QCOM_ADRENO_TZ_MODULE=1 -DCONFIG_DEVFREQ_GOV_QCOM_GPUBW_MON_MODULE=1 \
        -include $root/qcom/include/linux/firmware/qcom/qcom_scm.h \
        -include $root/qcom/include/linux/remoteproc.h \
        -include $root/qcom/include/linux/remoteproc/qcom_rproc.h" -j"$(nproc)" \
    KBUILD_EXTRA_SYMBOLS="$geas/Module.symvers $root/qcom/vendor.symvers" msm_kgsl.ko
# Check the entire relocatable driver, not just the bus translation unit.
llvm-nm-18 -u "$gpu/msm_kgsl.o" > "$gpu/imports.txt"
grep -w dada_geas_bus_vote "$gpu/imports.txt"
grep -w rproc_set_state "$gpu/imports.txt"
awk 'NR==FNR { known[$2]=1; next } $NF != "__this_module" && !($NF in known) {print $NF}' \
    <(cat "$root/ack/Module.symvers" "$geas/Module.symvers") "$gpu/imports.txt" > out/kgsl-vendor-imports.txt
# Stock vendor exports cross-checked against the original dada KGSL imports.
modprobe --show-modversions "$gpu/msm_kgsl.ko" > "$gpu/versions.txt"
awk 'NR==FNR {crc[$2]=$1; next} $2 in crc {if ($1 != crc[$2]) exit 1; delete crc[$2]} END {if (length(crc)) exit 1}' \
    "$root/qcom/vendor.symvers" "$gpu/versions.txt"
modinfo -F depends "$gpu/msm_kgsl.ko" | grep -w dada_geas
modinfo -F vermagic "$gpu/msm_kgsl.ko" | grep -F "$(cat "$root/ack/include/config/kernel.release") "
cp "$gpu/msm_kgsl.ko" out/
