# Kernel backport work area

No source has been imported or modified yet.

## Planned source comparison
- Device's known-good MTK r32p1 implementation and platform glue.
- MTK/Transsion r43p0 source tree.
- Target GKI 5.10.276 headers, config and exported symbol set.

## Required review before porting
1. Enumerate source files and build configuration.
2. Identify Linux API dependencies introduced after 5.10.
3. Identify MTK-only hooks and companion-module interfaces.
4. Compare KBase UAPI and ioctl structures against the PanVK backend's expectations.
5. Document every compatibility shim and its rationale.

Do not copy a prebuilt r43p0 module into vendor_dlkm as a substitute for a source port.
