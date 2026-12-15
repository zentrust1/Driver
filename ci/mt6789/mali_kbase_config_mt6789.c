// SPDX-License-Identifier: GPL-2.0
/*
 * MT6789 platform integration for the Mali Valhall r43p0 DDK on a 5.10 kernel.
 *
 * On MT6789 the GPU is not powered through device tree clocks and regulators.
 * It is powered through the MediaTek gpufreq wrapper (mtk_gpufreq_wrapper), and
 * its frequency is chosen by that wrapper and by ged. The vendor's own platform
 * file therefore drives gpufreq_power_control() and gpufreq_power_ctrl_enable()
 * instead of clk_*()/regulator_*() calls. The import list of the stock
 * mali_kbase_mt6789.ko says the same thing from the other side: it imports the
 * gpufreq and ged power calls and never imports clk_get_rate() or
 * regulator_enable().
 *
 * This file is that integration. Every power operation is a call into glue
 * modules that are already loaded on the device; nothing here reimplements the
 * glue. The symbols used are part of the 45-symbol contract recorded in
 * docs/mtk-interface-contract.md of the Driver repository, with CRCs read from
 * the stock module's own __versions section.
 *
 * Runtime PM ("sleep mode") is registered only when the GPU device tree node
 * has "sleep-mode-enable". This device does not have that property
 * (/proc/device-tree/soc/mali@13000000), so power is switched directly in the
 * power_on/power_off callbacks, which is also how the vendor code behaves.
 */

#include <linux/device.h>
#include <linux/of.h>
#include <linux/pm_runtime.h>

#include <mali_kbase.h>
#include <mali_kbase_config.h>
#include <mali_kbase_defs.h>

#include <mtk_gpufreq.h>
#include <platform/mtk_platform_common.h>

#if IS_ENABLED(CONFIG_MALI_MIDGARD_DVFS) && IS_ENABLED(CONFIG_MALI_MTK_DVFS_POLICY)
#include <ged_dvfs.h>
#endif

#include "mali_kbase_config_platform.h"

/* Serialises the gpufreq power transitions, like the vendor file does. */
static DEFINE_MUTEX(mt6789_mfg_lock);

/* Last OPP committed before the GPU was powered off, restored on power-on. */
static int mt6789_cur_opp;

/* Set between power_suspend and power_resume. */
static bool mt6789_suspended;

/*
 * gpufreq owns the power switch only when the wrapper is out of bring-up mode
 * and reports that power control is enabled. When it does not, the vendor code
 * treats the GPU as active and reports that its state may have been lost, so
 * that is what happens here too.
 */
static bool mt6789_gpufreq_owns_power(void)
{
	return !mtk_common_gpufreq_bringup() && gpufreq_power_ctrl_enable();
}

/* Caller holds mt6789_mfg_lock. */
static int mt6789_power_on_locked(struct kbase_device *kbdev)
{
	if (!mt6789_gpufreq_owns_power()) {
		mtk_common_pm_mfg_active();
		return 1;
	}

	if (mtk_common_pm_is_mfg_active())
		return 0;

	if (mt6789_suspended) {
		dev_info(kbdev->dev,
			 "%s: GPU is suspending, power-on skipped\n", __func__);
		return 0;
	}

	if (gpufreq_power_control(GPU_PWR_ON) < 0) {
		dev_err(kbdev->dev,
			"%s: gpufreq_power_control(GPU_PWR_ON) failed\n",
			__func__);
		/* The GPU is not usable; tell the core its state is not valid. */
		return 1;
	}

	mtk_common_pm_mfg_active();

#if IS_ENABLED(CONFIG_MALI_MIDGARD_DVFS) && IS_ENABLED(CONFIG_MALI_MTK_DVFS_POLICY)
	ged_dvfs_gpu_clock_switch_notify(GED_POWER_ON);
#endif

	/*
	 * Restore the OPP that was committed before the last power-off. It stays
	 * 0 until the first power-off, which matches the vendor code (its
	 * g_curFreqID is a zero-initialised static int).
	 */
	if (mt6789_cur_opp >= 0)
		mtk_common_gpufreq_commit(mt6789_cur_opp);

	return 1;
}

/* Caller holds mt6789_mfg_lock. */
static void mt6789_power_off_locked(struct kbase_device *kbdev)
{
	int opp;

	if (!mt6789_gpufreq_owns_power())
		return;

	if (!mtk_common_pm_is_mfg_active())
		return;

	/*
	 * ged reports -1 when the MTK DVFS policy is compiled out, which is the
	 * case for this build; keep the previous value then instead of
	 * overwriting it with -1.
	 */
	opp = mtk_common_ged_dvfs_get_last_commit_idx();
	if (opp >= 0)
		mt6789_cur_opp = opp;

#if IS_ENABLED(CONFIG_MALI_MIDGARD_DVFS) && IS_ENABLED(CONFIG_MALI_MTK_DVFS_POLICY)
	ged_dvfs_gpu_clock_switch_notify(GED_POWER_OFF);
#endif

	mtk_common_pm_mfg_idle();

	if (gpufreq_power_control(GPU_PWR_OFF) < 0)
		dev_err(kbdev->dev,
			"%s: gpufreq_power_control(GPU_PWR_OFF) failed\n",
			__func__);
}

static int pm_callback_power_on(struct kbase_device *kbdev)
{
	int ret;

	mutex_lock(&mt6789_mfg_lock);
	ret = mt6789_power_on_locked(kbdev);
	mutex_unlock(&mt6789_mfg_lock);

	return ret;
}

static void pm_callback_power_off(struct kbase_device *kbdev)
{
	mutex_lock(&mt6789_mfg_lock);
	mt6789_power_off_locked(kbdev);
	mutex_unlock(&mt6789_mfg_lock);
}

static void pm_callback_power_suspend(struct kbase_device *kbdev)
{
	mutex_lock(&mt6789_mfg_lock);

	if (mtk_common_pm_is_mfg_active())
		mt6789_power_off_locked(kbdev);

	mt6789_suspended = true;

	mutex_unlock(&mt6789_mfg_lock);
}

static void pm_callback_power_resume(struct kbase_device *kbdev)
{
	mutex_lock(&mt6789_mfg_lock);
	mt6789_suspended = false;
	mutex_unlock(&mt6789_mfg_lock);
}

#ifdef KBASE_PM_RUNTIME
static int kbase_device_runtime_init(struct kbase_device *kbdev)
{
	int ret = 0;

	pm_runtime_set_autosuspend_delay(kbdev->dev, AUTO_SUSPEND_DELAY);
	pm_runtime_use_autosuspend(kbdev->dev);

	pm_runtime_set_active(kbdev->dev);
	pm_runtime_enable(kbdev->dev);

	if (!pm_runtime_enabled(kbdev->dev)) {
		dev_warn(kbdev->dev, "pm_runtime not enabled\n");
		ret = -EINVAL;
	} else if (atomic_read(&kbdev->dev->power.usage_count)) {
		dev_warn(kbdev->dev,
			 "%s: runtime usage count unexpectedly non zero %d\n",
			 __func__, atomic_read(&kbdev->dev->power.usage_count));
		ret = -EINVAL;
	}

	return ret;
}

static void kbase_device_runtime_disable(struct kbase_device *kbdev)
{
	if (atomic_read(&kbdev->dev->power.usage_count))
		dev_warn(kbdev->dev,
			 "%s: runtime usage count unexpectedly non zero %d\n",
			 __func__, atomic_read(&kbdev->dev->power.usage_count));

	pm_runtime_disable(kbdev->dev);
}

static int pm_callback_runtime_on(struct kbase_device *kbdev)
{
	return 0;
}

static void pm_callback_runtime_off(struct kbase_device *kbdev)
{
}
#endif /* KBASE_PM_RUNTIME */

struct kbase_pm_callback_conf pm_callbacks = {
	.power_on_callback = pm_callback_power_on,
	.power_off_callback = pm_callback_power_off,
	.power_suspend_callback = pm_callback_power_suspend,
	.power_resume_callback = pm_callback_power_resume,
};

/*
 * Under CONFIG_OF the struct is empty; the GPU resources come from the device
 * tree node and the power comes from gpufreq. This mirrors the vendor file.
 */
static struct kbase_platform_config mt6789_platform_config;

struct kbase_platform_config *kbase_get_platform_config(void)
{
	return &mt6789_platform_config;
}

int mtk_platform_pm_init(struct kbase_device *kbdev)
{
	struct device_node *np;
	u32 sleep_mode_enable = 0;

	if (IS_ERR_OR_NULL(kbdev))
		return -1;

	np = kbdev->dev->of_node;

	if (!of_property_read_u32(np, "sleep-mode-enable", &sleep_mode_enable)) {
		dev_info(kbdev->dev, "Sleep mode %s\n",
			 sleep_mode_enable ? "enabled" : "disabled");

		if (sleep_mode_enable == 1) {
#ifdef KBASE_PM_RUNTIME
			pm_callbacks.power_runtime_init_callback =
				kbase_device_runtime_init;
			pm_callbacks.power_runtime_term_callback =
				kbase_device_runtime_disable;
			pm_callbacks.power_runtime_on_callback =
				pm_callback_runtime_on;
			pm_callbacks.power_runtime_off_callback =
				pm_callback_runtime_off;
#else
			dev_warn(kbdev->dev,
				 "Sleep mode requested but CONFIG_PM is not available\n");
#endif
		}
	} else {
		dev_info(kbdev->dev,
			 "Sleep mode: No dts property setting, default disabled\n");
	}

	dev_info(kbdev->dev, "GPU PM Callback - Initialize Done\n");

	return 0;
}

void mtk_platform_pm_term(struct kbase_device *kbdev)
{
	if (IS_ERR_OR_NULL(kbdev))
		return;
}
