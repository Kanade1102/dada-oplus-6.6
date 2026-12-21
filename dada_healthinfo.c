// SPDX-License-Identifier: GPL-2.0-only
#include <linux/cpufreq.h>
#include <linux/cpu.h>
#include <linux/delay.h>
#include <linux/module.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>

static struct proc_dir_entry *health;

static int loading_show(struct seq_file *s, void *unused)
{
	u64 idle = 0, wall = 0, now, elapsed, busy;
	unsigned int cpu;

	/* OnePlus OHM samples 25 ms and treats I/O wait as busy. */
	cpus_read_lock();
	for_each_online_cpu(cpu) {
		idle -= get_cpu_idle_time(cpu, &now, 1);
		wall -= now;
	}
	msleep(25);
	for_each_online_cpu(cpu) {
		idle += get_cpu_idle_time(cpu, &now, 1);
		wall += now;
	}
	cpus_read_unlock();
	elapsed = max_t(u64, wall, 1);
	busy = wall - min(idle, wall);
	seq_printf(s, "cur_cpuloading: %llu\ncur_cpu_ctrl: true\ncur_cpu_logon: false\ncur_cpu_trig: false\n",
		   div64_u64(busy * 100, elapsed));
	return 0;
}
DEFINE_PROC_SHOW_ATTRIBUTE(loading);

static int __init health_init(void)
{
	health = proc_mkdir("oplus_healthinfo", NULL);
	if (!health)
		return -ENOMEM;
	if (!proc_create("cpu_loading", 0444, health, &loading_proc_ops)) {
		proc_remove(health);
		return -ENOMEM;
	}
	return 0;
}

static void __exit health_exit(void)
{
	proc_remove(health);
}
module_init(health_init);
module_exit(health_exit);
MODULE_LICENSE("GPL");
