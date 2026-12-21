#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root=${DADA_BUILD:-/root/dada-sa-build}
source_tree=../op13-driver66
revision=d50b305f7da9e14715a25120a4ac7b1a4b8b97c3
src=$root
if [[ ${1:-} == kernel ]]; then src=$root/ack/drivers/dada; fi
sa=$src/sched_assist
out=$src/frame_boost
[[ $(git -C "$source_tree" rev-parse HEAD) == "$revision" ]]
mkdir -p "$out" "$sa"
cp inputs/sa/* "$sa/"
sed -i 's|^#define TRACE_INCLUDE_PATH .*|#define TRACE_INCLUDE_PATH .|' "$sa/cputime.h"
cp "$source_tree"/vendor/oplus/kernel/cpu/sched/frame_boost/{Makefile,*.c,*.h} "$out/"
sed -i -E 's|<\.\./kernel/oplus_cpu/sched/([^>]+)>|"../\1"|g' "$sa"/*.[ch] "$out"/*.[ch]
flags="-I$sa -DCONFIG_OPLUS_SYSTEM_KERNEL_QCOM=1 -DCONFIG_OPLUS_SCHED_GROUP_OPT=1 -DCONFIG_OPLUS_FEATURE_SCHED_ASSIST_MODULE=1 -DCONFIG_OPLUS_FEATURE_FRAME_BOOST_MODULE=1"
sed -i 's|^#define TRACE_INCLUDE_PATH .*|#define TRACE_INCLUDE_PATH .|' "$out/frame_boost_trace.h"
# WALT owns the restricted schedule hook. Use Frame Boost's shared switch trace.
sed -i '/^static void fbg_update_freq_hook(/,/^}/ { /struct rq \*rq = NULL;/a\
\tfbg_android_rvh_schedule_handler(prev, next, this_rq());
}' "$out/frame_group.c"
# Avoid duplicate frame allocation and never unload registered hooks on debug probe failure.
sed -i '/ret = frame_group_init();/,/ofb_debug("frame_info init succeed/ { /ret = frame_info_init();/,+2d; }
/fbg_android_rvh_schedule_callback =/d
/register_kprobe failed/{n;s/goto out;/return 0;/;}' "$out/frame_boost.c"
if [[ ${1:-} == kernel ]]; then
    cp dada_healthinfo.c "$src/"
    cp Kbuild "$src/"
    grep -qxF 'obj-y += dada/' "$root/ack/drivers/Makefile" || echo 'obj-y += dada/' >> "$root/ack/drivers/Makefile"
    exit 0
fi
release=$(cat "$root/ack/include/config/kernel.release")
echo "ACK: $release"
[[ $release == 6.6.118-android15-8-*-4k ]]
cmp inputs/Module.symvers "$root/ack/Module.symvers"
make -C "$root/ack" M="$sa" ARCH=arm64 LLVM=-18 -j"$(nproc)" \
    CONFIG_OPLUS_FEATURE_SCHED_ASSIST=m CONFIG_OPLUS_SCHED_GROUP_OPT=y EXTRA_CFLAGS="$flags" modules
make -C "$root/ack" M="$out" ARCH=arm64 LLVM=-18 -j"$(nproc)" \
    CONFIG_OPLUS_FEATURE_FRAME_BOOST=m KBUILD_EXTRA_SYMBOLS="$sa/Module.symvers" \
    EXTRA_CFLAGS="-I$out $flags" modules
mkdir -p out
cp "$sa/oplus_bsp_sched_assist.ko" "$out/oplus_bsp_frame_boost.ko" out/

health=$root/healthinfo
game=$root/game_opt
mkdir -p "$health" "$game"
cp dada_healthinfo.c "$health/"
echo 'obj-m := dada_healthinfo.o' > "$health/Kbuild"
make -C "$root/ack" M="$health" ARCH=arm64 LLVM=-18 modules
cp "$health/dada_healthinfo.ko" out/

cp -r "$source_tree/vendor/oplus/kernel/cpu/game_opt/." "$game/"
sed -i 's|<../../kernel/time/tick-sched.h>|<kernel/time/tick-sched.h>|' "$game/yield_opt.h"
{
    echo 'obj-m := oplus_bsp_game_opt.o'
    sed -n 's/^ *"\([a-z_/]*\)\.c",[[:space:]]*$/oplus_bsp_game_opt-y += \1.o/p' "$game/oplus_local_modules.bzl"
} > "$game/Kbuild"
sed -i '/static long update_geas_params(/,/^}/c\
static long update_geas_params(void __user *arg) {\
    struct geas_params info;\
    int (*apply)(struct gpu_params *);\
    if (copy_from_user(\&info, arg, sizeof(info))) return -EFAULT;\
    apply = READ_ONCE(game_update_geas_gpu_params);\
    if (info.geasFlag != GPU_FLAG || !apply) return -EOPNOTSUPP;\
    return apply(\&info.gpu_datas);\
}
s/^\([[:space:]]*\)update_geas_params(uarg);/\1return update_geas_params(uarg);/' "$game/geas_ctrl.c"
make -C "$root/ack" M="$game" ARCH=arm64 LLVM=-18 -j"$(nproc)" \
    EXTRA_CFLAGS="-I$game -I$root/ack -DCONFIG_OPLUS_SYSTEM_KERNEL_QCOM=1 -DCONFIG_OPLUS_FEATURE_GEAS=1" modules
cp "$game/oplus_bsp_game_opt.ko" out/
bash gpu.sh "$root"
(
    cd out
    for ko in dada_healthinfo.ko oplus_bsp_{sched_assist,frame_boost,game_opt}.ko dada_geas.ko; do
        modinfo -F vermagic "$ko" | grep -F "$(cat "$root/ack/include/config/kernel.release") "
        modprobe --show-modversions "$ko" | grep -w module_layout | grep -w 0x4e276f37
    done
    modinfo -F depends oplus_bsp_frame_boost.ko | grep -w oplus_bsp_sched_assist
    modinfo -F depends dada_geas.ko | grep -w oplus_bsp_game_opt
    sha256sum *.ko > SHA256SUMS
    sha256sum -c SHA256SUMS
)
