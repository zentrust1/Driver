/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Platform configuration for MT6789, Mali Valhall r43p0, 5.10 kernel.
 *
 * The DDK reaches this header through mali_kbase_config_defaults.h, which
 * includes <mali_kbase_config_platform.h>. The compiler finds it because the
 * top-level Makefile adds -I$(KO_CODE_PATH)/platform/$(MALI_PLATFORM_DIR).
 *
 * POWER_MANAGEMENT_CALLBACKS is read by kbase_pm_runtime_init() in
 * backend/gpu/mali_kbase_pm_backend.c, after mtk_common_device_init() has called
 * mtk_platform_pm_init() (the two are ordered that way in the device init
 * table), so the runtime-PM callbacks set there are the ones that take effect.
 */

#ifndef _MALI_KBASE_CONFIG_PLATFORM_MT6789_H_
#define _MALI_KBASE_CONFIG_PLATFORM_MT6789_H_

struct kbase_pm_callback_conf;

#define POWER_MANAGEMENT_CALLBACKS (&pm_callbacks)
#define PLATFORM_FUNCS (NULL)

extern struct kbase_pm_callback_conf pm_callbacks;

/*
 * Autosuspend timeout, in milliseconds, used when the device tree enables
 * "sleep-mode-enable". This device does not set that property, so the value is
 * not used at runtime today; it is kept at the DDK default so enabling the
 * property later behaves like the vendor build.
 */
#define AUTO_SUSPEND_DELAY (100)

#endif /* _MALI_KBASE_CONFIG_PLATFORM_MT6789_H_ */
