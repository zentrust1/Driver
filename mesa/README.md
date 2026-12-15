# Mesa / PanVK integration

No Mesa source or Android package is included yet.

## Questions to resolve
- Exact Mesa revision and PanVK KBase backend revision.
- Required KBase UAPI version and ioctl structure sizes.
- Android Vulkan loader and ICD packaging requirements.
- Android native buffer / gralloc / dma-buf import path.
- WSI surface and swapchain support on the target ROM.

## Acceptance tests
- Loader enumerates the PanVK ICD.
- Physical device enumeration succeeds.
- Vulkan instance and device creation succeed.
- Required extensions and formats are reported accurately.
- Android surface and swapchain creation work.
- Buffer import, acquire/present, resize and app lifecycle are stable.

Passing a basic Vulkan enumeration test is not proof of full Vulkan conformance.
