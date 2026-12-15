// SPDX-License-Identifier: GPL-2.0
/*
 * Placeholder for the two MTK platform-PM entry points that the r43p0 DDK
 * expects from platform/mt6789/mali_kbase_config_mt6789.c.
 *
 * Why this file exists
 * --------------------
 * The r43p0 snapshot in the vendor tree ships platform/mtk_platform_common but
 * not platform/mt6789. mtk_platform_common.c calls mtk_platform_pm_init() and
 * mtk_platform_pm_term() unconditionally from mtk_common_device_init(), so the
 * module links with two undefined symbols unless something provides them.
 *
 * What it does, and what it does not
 * ----------------------------------
 * It detects the same device-tree property the MTK implementation looks at
 * ("sleep-mode-enable") and reports it the same way. This device's GPU node
 * (/proc/device-tree/soc/mali@13000000) has no such property, so the MTK
 * implementation would report "No dts property setting, default disabled" and
 * register no runtime-PM callbacks.
 *
 * It does NOT power the GPU. The real mt6789 platform file is the component
 * that drives GPU power through the gpufreq glue (gpufreq_power_control,
 * gpufreq_power_ctrl_enable) and wires the PM callbacks. Without it this module
 * is for ABI verification only: it links against the device's exact CRCs, but
 * it cannot bring the GPU up.
 *
 * Every kernel log line from here is prefixed "stub" on purpose, so a build
 * made with this placeholder can never be mistaken for a working driver.
 */

#include <linux/of.h>
#include <linux/device.h>

#include <mali_kbase.h>
#include <platform/mtk_platform_common.h>

int mtk_platform_pm_init(struct kbase_device *kbdev)
{
	struct device_node *np;
	u32 sleep_mode_enable = 0;

	if (IS_ERR_OR_NULL(kbdev))
		return -1;

	np = kbdev->dev->of_node;

	if (!of_property_read_u32(np, "sleep-mode-enable", &sleep_mode_enable)) {
		dev_info(kbdev->dev, "stub: Sleep mode %s",
			 sleep_mode_enable ? "enabled" : "disabled");

		if (sleep_mode_enable == 1)
			dev_warn(kbdev->dev,
				 "stub: sleep-mode-enable is set but runtime PM is not implemented in this build\n");
	} else {
		dev_info(kbdev->dev,
			 "stub: Sleep mode: No dts property setting, default disabled");
	}

	dev_warn(kbdev->dev,
		 "stub: MTK platform PM is a placeholder; GPU power is not managed by this module\n");

	return 0;
}

void mtk_platform_pm_term(struct kbase_device *kbdev)
{
	if (IS_ERR_OR_NULL(kbdev))
		return;
}
