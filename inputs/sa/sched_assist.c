// SPDX-License-Identifier: GPL-2.0-only
/*
 * Copyright (C) 2020 Oplus. All rights reserved.
 */

#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/version.h>
#include <linux/cgroup-defs.h>
#include <linux/sched/cputime.h>
#include <kernel/sched/sched.h>
#include <linux/cgroup.h>
#include <trace/hooks/cgroup.h>
#include <trace/hooks/signal.h>
#include <trace/events/sched.h>
#include <linux/kprobes.h>

#include "sched_assist.h"
#include "sa_common.h"
#include "sa_sysfs.h"
#include "sa_exec.h"
#include "sa_fair.h"
#include "sa_oemdata.h"
#include "sa_priority.h"
#if IS_ENABLED(CONFIG_OPLUS_FEATURE_LOADBALANCE)
#include "sa_balance.h"
#endif

#if IS_ENABLED(CONFIG_OPLUS_SCHED_GROUP_OPT)
#include "sa_group.h"
#endif

#define HI_MASK		0xFF00000000000000UL
#define HI_FLAG		0xAB00000000000000UL

static wake_up_new_task_handler_t wunt_handler;

static void set_ux_to_task(struct task_struct *new)
{
	struct pt_regs *childregs = task_pt_regs(new);
	unsigned long newsp;
	unsigned long fn_addr;
	void __user *user_sp_ptr;
	int ux_state;

	if (is_compat_thread(task_thread_info(new)))
		newsp = childregs->compat_sp;
	else
		newsp = childregs->sp;

	if ((void *)newsp == NULL)
		return;

	user_sp_ptr = (void __user *)(uintptr_t)(newsp);
	if (0 != copy_from_user(&fn_addr, user_sp_ptr, sizeof(unsigned long)))
		return;

	if ((fn_addr & HI_MASK) != HI_FLAG)
		return;

	ux_state = oplus_get_static_ux_state(current->group_leader);
	if (ux_state) {
		oplus_set_ux_state_lock(new, ux_state, -1, true);
		return;
	}

	ux_state = oplus_get_inherited_ux_state(current->group_leader);
	if (ux_state) {
		oplus_set_ux_state_lock(new, ux_state, INHERIT_UX_MAX, true);
	}
}

static void __maybe_unused android_rvh_wake_up_new_task_handler(void *unused, struct task_struct *new)
{
	set_ux_to_task(new);

#if IS_ENABLED(CONFIG_OPLUS_SCHED_GROUP_OPT)
	oplus_sg_wake_up_new_task(new);
#endif
	/*
	 * Due to function vendor hook limitation,
	 * used ext handler pointer to invoke to other module
	 */
	if (wunt_handler) {
		wunt_handler(new);
	}
}

void register_wake_up_new_task_ext_handler(wake_up_new_task_handler_t ext_handler)
{
	wunt_handler = ext_handler;
}
EXPORT_SYMBOL(register_wake_up_new_task_ext_handler);

static void __maybe_unused android_rvh_do_sched_yield_handler(void *unused, struct rq *rq)
{
	struct oplus_rq *orq = get_oplus_rq(rq);
	struct oplus_task_struct *ots = get_oplus_task_struct(rq->curr);

	if (!raw_spin_is_locked(__rq_lockp(rq))) {
		DEBUG_BUG_ON(1);
	}

	/* ignore if only one ux task in the tree */
	if (orq->nr_running <= 1) {
		return;
	}

	/* ignore if yield task that isn't an ux task */
	if (IS_ERR_OR_NULL(ots) || oplus_rbnode_empty(&ots->ux_entry)) {
		return;
	}

	orq->skip_ots = ots;
}

static bool scheduler_hooks_ready;

static int register_scheduler_vendor_hooks(void)
{
	int ret;

	ret = register_trace_android_rvh_after_dequeue_task(
		android_rvh_dequeue_task_handler, NULL);
	if (ret)
		return ret;
	/* Restricted hooks cannot be unregistered; pin before registering another. */
	__module_get(THIS_MODULE);

	ret = register_trace_android_rvh_after_enqueue_task(
		android_rvh_after_enqueue_task_handler, NULL);
	if (ret) {
		ux_err("after_enqueue hook unavailable; module kept disabled\n");
		return 1;
	}

	scheduler_hooks_ready = true;
	return 0;
}

typedef int (*profile_event_register_t)(enum profile_type type,
		struct notifier_block *n);
static profile_event_register_t  _profile_event_register;
kallsyms_lookup_name_t _kallsyms_lookup_name;
EXPORT_SYMBOL_GPL(_kallsyms_lookup_name);

int __nocfi detect_symbol(void)
{
	int ret;
	static struct kprobe kp = {
		.symbol_name = "kallsyms_lookup_name"
	};

	ret = register_kprobe(&kp);
	if (ret < 0) {
		pr_warn("register  failed\n");
		return ret;
	}
	_kallsyms_lookup_name  = (kallsyms_lookup_name_t)kp.addr;
	_profile_event_register = (profile_event_register_t)(*_kallsyms_lookup_name)("profile_event_register");
	pr_info("_profile_event_register:%ps\n", _profile_event_register);
	unregister_kprobe(&kp);

	return 0;
}

void enable_sched_assist(int step) {
	static int ux_hooks = 0;
	ux_hooks |= step;

	if (OPLUS_UX_HOOK_MASK == ux_hooks) {
		global_sched_assist_enabled |= FEATURE_COMMON;
	#ifdef CONFIG_OPLUS_FEATURE_SCHED_SPREAD
		global_sched_assist_enabled |= FEATURE_SPREAD;
	#endif
	}
}
EXPORT_SYMBOL_GPL(enable_sched_assist);

static int __init oplus_sched_assist_init(void)
{
	int ret;

	ret = sa_oemdata_init();
	if (ret)
		return ret;

	ret = sched_assist_init_oplus_rq();
	if (ret)
		goto err_oemdata;
	update_ux_sched_cputopo();

	ret = oplus_sched_assist_proc_init();
	if (ret)
		goto err_oemdata;

	ret = register_scheduler_vendor_hooks();
	if (ret < 0)
		goto err_proc;
	if (!scheduler_hooks_ready)
		return 0;

	enable_sched_assist(OPLUS_UX_HOOK_MASK);
	ux_debug("sched assist init succeed!\n");
	return 0;

err_proc:
	oplus_sched_assist_proc_deinit();
err_oemdata:
	sched_assist_deinit_oplus_rq();
	sa_oemdata_deinit();
	return ret;
}
module_init(oplus_sched_assist_init);

MODULE_DESCRIPTION("Oplus Sched Assist Vendor Hooks Driver");
MODULE_LICENSE("GPL v2");
