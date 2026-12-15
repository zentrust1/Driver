# Architecture and compatibility boundaries

## Intended userspace-to-kernel path

```text
Android Vulkan application
  -> Android Vulkan loader
  -> Mesa PanVK
  -> Panfrost KBase backend
  -> /dev/mali0 and KBase UAPI/ioctl
  -> Mali KBase kernel driver
  -> MTK platform integration
  -> Mali-G57 MC2
```

The diagram is a target architecture, not evidence that the stack currently works on this device.

## Work areas

### Kernel driver
- Adapt r43p0 to Linux 5.10.276 APIs and configuration.
- Preserve required MTK platform hooks or implement reviewed equivalents.
- Audit memory management, DMA-BUF, synchronization, power management, clocks, voltage, QoS, gpufreq/GED and thermal integration.
- Keep userspace-visible KBase UAPI and ioctl structures compatible with the selected PanVK backend.

### Module integration
- Compare vermagic, exported symbols, symbol CRCs with CONFIG_MODVERSIONS, module dependencies and linker relocations.
- Treat the currently installed r32p1 stack and its companion MTK modules as the known-good baseline.
- Never assume a module built against another 5.10 tree is ABI-compatible based on kernel release alone.

### Android userspace
- Confirm Vulkan loader discovery and ICD packaging.
- Validate Android native buffer / gralloc integration and dma-buf import.
- Exercise WSI surface creation, swapchain creation, acquire/present, resize and lifecycle handling.

## Validation gates

1. Source and license inventory.
2. API and platform-hook comparison.
3. UAPI/ioctl layout comparison.
4. Build-only compile checks.
5. Static module and symbol validation.
6. Controlled boot test with recovery available.
7. GPU stress, suspend/resume and thermal validation.
8. PanVK Vulkan and Android WSI tests.

A failed gate blocks flashing or progression to the next stage.
