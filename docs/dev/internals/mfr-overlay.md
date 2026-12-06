# Per-app manufacturer overlay (stock-global mode)

Internal note. Covers how detector apps are shown the keybox manufacturer on
devices where the global `ro.product.manufacturer` must stay the phone maker.

## Why

Default mode sets the global `ro.product.manufacturer` to the keybox
manufacturer, so detectors pass with zero Zygisk maps. On some devices a native
vendor process reads that property and breaks on a non-stock value — e.g. the
Meizu 20 Qualcomm camera provider aborts (`Consecutive 4 recovery ... raising
sigabort`). `needs_stock_global()` keeps the global value stock on those
devices. The cost was that Duck Detector's RKP cross-check then saw
`RKP map[3] != ro.product.manufacturer`.

The overlay gives such a device both: the global value stays stock (camera
safe) and detector apps alone see the keybox manufacturer, with no in-process
hook.

## Mechanism

All of libc `__system_property_get`, `getprop` and an app's own fresh mmap read
the **same** `/dev/__properties__` context file. So instead of hooking, the
module replaces that file's content for the detector's process only:

1. **Companion (root), on a detector request in stock-global mode**
   (`companion_handler` → `ovl::do_overlay`):
   - Resolves the context file holding `ro.product.manufacturer` at runtime by
     scanning `/dev/__properties__` (normally `u:object_r:build_prop:s0`).
   - Builds a **holeless** patched copy: a byte copy of that area with only the
     `ro.product.manufacturer` value slot and its serial length byte rewritten
     to `$MFR` (`/data/adb/rkp_mfr_auto.mfr`). The trie and every other property
     are untouched, so no prop-area hole is introduced. Cached under
     `/dev/rkp_mfr_auto/` (tmpfs, **not** under `/data/adb`, so the bind-mount
     source is not a root-path artifact). The original file's SELinux label is
     copied onto the cache so the app can still open it.
   - Gets the app pid via `SO_PEERCRED`, forks a child that `setns()` into the
     app's own mount namespace and bind-mounts the cache over the context file.
     The child **refuses** (and the module falls back) if the app still shares
     zygote's mount namespace, so a mount can never leak system-wide.

2. **In-app (`preAppSpecialize`, `ACTION_OVERLAY`)**: calls
   `__system_properties_init()` so bionic re-maps the property area (ResetAccess)
   from the now-overlaid file. The inherited zygote mapping would otherwise keep
   returning the stock value to libc, while fresh reads saw the overlay — an
   inconsistency a detector flags. After re-map, libc / getprop / mmap all agree
   on `$MFR`. `postAppSpecialize` still sets the Java `Build.MANUFACTURER` /
   `MANUFACTURER_FOR_ATTESTATION` fields, which were cached from zygote.

The module `dlclose`s after `postAppSpecialize`, so nothing stays mapped.

## Value source

`$MFR` is the manufacturer parsed from the active RKP keybox (`map[3]`), the
same value default mode writes globally. It is never hardcoded: a keybox change
re-derives it (hot-apply), and the cache is rebuilt for the new value. If `$MFR`
equals the device's real manufacturer, there is nothing to spoof and the overlay
is skipped.

## Fallback and scope

- Detector apps only; other non-whitelisted apps keep the Java Build spoof.
- If the context cannot be resolved, the mount fails, or the namespace is shared
  with zygote, the companion returns `ACTION_STEALTH_SPOOF` and behaviour is the
  pre-overlay Java spoof — no regression.
- No boot-script change: the companion creates its tmpfs dir and reads the
  existing `.mfr`.

## Device-verified assumptions

Two points can only be confirmed on a device and are the reason this ships as a
canary first:

- that a detector's mount namespace is already private at `preAppSpecialize`
  (so the overlay lands before first use and does not leak), and
- that `__system_properties_init()` triggers a real re-map on the target
  manager/Zygisk stack.

Both degrade safely to the Java-only fallback if they do not hold.
