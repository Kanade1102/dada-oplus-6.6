// SPDX-License-Identifier: GPL-2.0-only
#include <linux/module.h>
#include <linux/sysctl.h>
#include "geas_ctrl.h"
#include "dada_geas.h"

static DEFINE_SPINLOCK(vote_lock);
static struct gpu_params vote;
static int type = 2; /* OP13 GEAS_PARAM_TYPE_GPU */
static int gpu_type = 2;
extern int (*game_update_geas_gpu_params)(struct gpu_params *);

static int update_vote(struct gpu_params *p)
{
	if (!p || p->imin < 0 || p->imax < 0 || p->amin < 0 || p->amax < 0 ||
	    (p->imax && p->imin > p->imax) || (p->amax && p->amin > p->amax))
		return -EINVAL;
	spin_lock_irq(&vote_lock);
	vote = *p;
	spin_unlock_irq(&vote_lock);
	return 0;
}

void dada_geas_bus_vote(int *level, u32 *ab, int max_level)
{
	unsigned long flags;
	struct gpu_params v;

	spin_lock_irqsave(&vote_lock, flags);
	v = vote;
	spin_unlock_irqrestore(&vote_lock, flags);
	if (v.imin && v.imin <= max_level)
		*level = max(*level, v.imin);
	if (v.imax && v.imax <= max_level)
		*level = min(*level, v.imax);
	*ab = max_t(u32, *ab, v.amin);
	if (v.amax)
		*ab = min_t(u32, *ab, v.amax);
}
EXPORT_SYMBOL_GPL(dada_geas_bus_vote);

static int params(struct ctl_table *table, int write, void *buffer, size_t *len, loff_t *pos)
{
	struct gpu_params v = {};
	char input[96], extra;

	if (!write || !*len || *len >= sizeof(input))
		return -EINVAL;
	memcpy(input, buffer, *len);
	input[*len] = 0;
	if (sscanf(input, "2 %d %d %d %d %c", &v.imin, &v.imax, &v.amin, &v.amax, &extra) != 4)
		return -EINVAL;
	return update_vote(&v);
}

static struct ctl_table controls[] = {
	{ .procname = "update_geas_params_type", .data = &type, .maxlen = sizeof(type),
	  .mode = 0644, .proc_handler = proc_dointvec_minmax, .extra1 = &gpu_type, .extra2 = &gpu_type },
	{ .procname = "update_geas_params", .mode = 0200, .proc_handler = params },
	{}
};

static int __init geas_init(void)
{
	if (!register_sysctl("geas", controls))
		return -ENOMEM;
	WRITE_ONCE(game_update_geas_gpu_params, update_vote);
	return 0;
}
/* KGSL and GameOpt retain callbacks for the lifetime of this boot. */
module_init(geas_init);
MODULE_LICENSE("GPL");
