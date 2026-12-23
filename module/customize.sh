#!/system/bin/sh

ui_print "- Installing RKP Manufacturer Auto-Match (Zygisk, or LKM mode without it)"

set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/backup.sh" 0 0 0755
# The kernel patch's loader and helpers run as programs. A zip packed without exec bits (a CI test build) leaves them
# 0644; the hot install below copies lkm/ with these modes.
for _b in "$MODPATH/lkm/lkmloader" "$MODPATH"/lkm/helper/*/rkpvb_va "$MODPATH"/lkm/helper/*/rkpvb_jstr; do
  if [ -f "$_b" ]; then set_perm "$_b" 0 0 0755; fi
done
# The module's own files live in one folder now (paths.sh). Move the loose files an older version left in /data/adb
# into it, and leave a link at each old name: the version being replaced keeps running from the old names until the
# reboot this update needs (its Zygisk library changes). The first boot of this version drops the links.
. "$MODPATH/paths.sh" || abort "! paths.sh missing from the package"
_rkp_mig=$(rkp_migrate bridge)
if [ -n "$_rkp_mig" ]; then
  ui_print "- Moved $(printf '%s\n' "$_rkp_mig" | grep -c '^moved ') settings files into $RKP_HOME"
  printf '%s install\n%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$_rkp_mig" >> "$RKP_LOGS/migrate.log" 2>/dev/null
fi
# Any install brings the module up to date: drop the "update available" note on the module card
# and remove legacy files from world-searchable /dev and /data/local/tmp paths.
rm -f "$RKP_STATE/update.note" "$RKP_STATE/update_cache.json" \
      /dev/.rkp_mfr_auto_boot_dbg /dev/.rkp_mfr_auto_idle_idx \
      /data/local/tmp/rkp_mfr_auto_update.zip /data/local/tmp/rkp_mfr_auto_update.zip.part \
      /data/local/tmp/teeka_install.zip /data/local/tmp/teeka_install.zip.json 2>/dev/null

# Run a module script with the KernelSU BusyBox when it is available, so
# install-time and boot-time behaviour match across root managers.
call_script() {
  _sc="$1"
  shift
  if [ -x /data/adb/ksu/bin/busybox ]; then
    /data/adb/ksu/bin/busybox sh "$_sc" "$@"
  else
    sh "$_sc" "$@"
  fi
}

LIVE_DIR="/data/adb/modules/rkp_mfr_auto"
REBOOT_FLAG="$RKP_STATE/reboot"

# Zygisk backend detection and keybox discovery live in post-fs-data.sh. Running
# it in the read-only --keybox mode keeps install-time and boot-time results in
# sync instead of maintaining a second copy of the detection logic here.
if [ ! -f "$MODPATH/post-fs-data.sh" ]; then
  abort "! post-fs-data.sh missing from the package"
fi
KB_INFO=$(call_script "$MODPATH/post-fs-data.sh" --keybox 2>/dev/null)
ZYGISK_BACKEND=$(printf '%s\n' "$KB_INFO" | sed -n 's/^ZYGISK_BACKEND=//p' | head -n 1)

LKM_ONLY_FILE="$RKP_STATE/lkm_only"
if [ -z "$ZYGISK_BACKEND" ]; then
  ui_print "! No Zygisk backend detected."
  # Without Zygisk the module can still run on its kernel object alone (LKM mode: the green boot state, and Build's
  # manufacturer per app through the kernel), when that object loads on this phone. rkpvb_lkm.sh probe tries it now,
  # under the boot guard, and turns on load at every boot when it is in.
  PROBE=""
  if [ -f "$MODPATH/rkpvb_lkm.sh" ]; then
    ui_print "- Trying the kernel patch (LKM) instead..."
    PROBE=$(call_script "$MODPATH/rkpvb_lkm.sh" probe 2>/dev/null)
  fi
  if printf '%s\n' "$PROBE" | grep -q '^RKPVB_PROBE=ok'; then
    : > "$LKM_ONLY_FILE" && chmod 0644 "$LKM_ONLY_FILE" 2>/dev/null
    ui_print "- The kernel patch loads on this phone: installing in LKM mode, no Zygisk needed"
    ui_print "- It runs now, and Load at every boot is on, so it loads again after each reboot"
    ui_print "- ro.product.manufacturer stays the phone's own; the kernel gives the keybox's to the apps that need it"
    ui_print "- Needs Zygisk, so not in LKM mode: the Pixel Camera fix and the Android 17 detector override"
  else
    WHY=$(printf '%s\n' "$PROBE" | sed -n 's/^RKPVB_PROBE_WHY=//p' | head -n 1)
    ui_print "! The kernel patch cannot run here either${WHY:+ ($WHY)}."
    ui_print "! Install ReZygisk, Zygisk Next, BreZygisk, NeoZygisk, or enable Magisk Zygisk first."
    abort "! This module needs Zygisk, or a kernel its kernel object loads on."
  fi
else
  # Zygisk is here: the usual install, whatever an earlier install without it chose
  rm -f "$LKM_ONLY_FILE"
  ui_print "- Zygisk backend detected: $ZYGISK_BACKEND"
fi

# Old hardcoded RKP modules set the same props; disable them non-destructively
# so both modules do not fight over ro.product.manufacturer.
if [ -d /data/adb/modules/rkp_nubia ] && [ ! -f /data/adb/modules/rkp_nubia/disable ]; then
  touch /data/adb/modules/rkp_nubia/disable 2>/dev/null
  ui_print "! Disabled conflicting module rkp_nubia (re-enable it in your manager if needed)"
fi

# Old builds listed GCam ports / OEM cameras here. Start clean, the next
# boot (or opening the WebUI) re-checks for Pixel Camera only.
: > "$RKP_STATE/cam_auto" 2>/dev/null

# The vendor prop toggle is gone from the WebUI. Reset it right at install so
# an old "on" value cannot stick around; the debug log choice is kept. Props
# changed by the old toggle only go back on reboot, so ask for one.
# STOCK_GLOBAL_MFR is carried over as it is: post-fs-data.sh sets it from the
# phone model (needs_stock_global) at every boot and Hot Apply.
OLD_CONF="$RKP_STATE/conf"
NEED_REBOOT=0
[ -f "$REBOOT_FLAG" ] && NEED_REBOOT=1
if [ -f "$OLD_CONF" ]; then
  OLD_DBG=0
  grep -q '^DEBUG_LOG=1' "$OLD_CONF" 2>/dev/null && OLD_DBG=1
  OLD_STOCK=0
  grep -q '^STOCK_GLOBAL_MFR=1' "$OLD_CONF" 2>/dev/null && OLD_STOCK=1
  if grep -q '^SPOOF_VENDOR_MFR=1' "$OLD_CONF" 2>/dev/null; then
    ui_print "- Old prop toggle was on, turned it off"
    NEED_REBOOT=1
  fi
  printf 'SPOOF_VENDOR_MFR=0\nSTOCK_GLOBAL_MFR=%s\nDEBUG_LOG=%s\n' "$OLD_STOCK" "$OLD_DBG" > "$OLD_CONF"
  chmod 0644 "$OLD_CONF" 2>/dev/null
fi
# Show the pending reboot on the module card even before hot-apply runs.
[ "$NEED_REBOOT" = "1" ] && touch "$REBOOT_FLAG" 2>/dev/null

# Check if this is an update where native Zygisk .so libraries did NOT change.
# If unchanged, hot-install scripts + webroot directly into LIVE_DIR and clear
# KernelSU's pending update marker so the WebUI stays accessible without a reboot.
IS_FIRST_INSTALL=0
if [ ! -d "$LIVE_DIR" ] || [ "$MODPATH" = "$LIVE_DIR" ]; then
  IS_FIRST_INSTALL=1
fi

# Blacklist is the default app list mode now. One time only: switch whitelist users over (their old list is backed up,
# the WebUI tells them why); after that a user who picks Whitelist again keeps it.
if [ "$IS_FIRST_INSTALL" = "1" ]; then
  MIG_OUT=$(call_script "$MODPATH/backup.sh" migrate-black first 2>/dev/null)
else
  MIG_OUT=$(call_script "$MODPATH/backup.sh" migrate-black 2>/dev/null)
fi
if printf '%s\n' "$MIG_OUT" | grep -q '^MIGRATE_RESULT=migrated'; then
  ui_print "- App list switched to Blacklist mode (the new default): every app gets its real manufacturer,"
  ui_print "  detector apps and Google's core apps stay spoofed. Your old whitelist was backed up;"
  ui_print "  you can switch back in WebUI > Apps."
fi

CAN_HOT_INSTALL=0
if [ "$IS_FIRST_INSTALL" = "0" ]; then
  if [ -f "$LIVE_DIR/zygisk/src.sha256" ] && [ -f "$MODPATH/zygisk/src.sha256" ]; then
    cmp -s "$MODPATH/zygisk/src.sha256" "$LIVE_DIR/zygisk/src.sha256" && CAN_HOT_INSTALL=1
  elif [ -f "$LIVE_DIR/zygisk/arm64-v8a.so" ] && [ -f "$MODPATH/zygisk/arm64-v8a.so" ] && \
       [ -f "$LIVE_DIR/zygisk/armeabi-v7a.so" ] && [ -f "$MODPATH/zygisk/armeabi-v7a.so" ]; then
    if cmp -s "$MODPATH/zygisk/arm64-v8a.so" "$LIVE_DIR/zygisk/arm64-v8a.so" && \
       cmp -s "$MODPATH/zygisk/armeabi-v7a.so" "$LIVE_DIR/zygisk/armeabi-v7a.so"; then
      CAN_HOT_INSTALL=1
    fi
  fi
fi

# A Zygisk setting was force-reset (or a reboot was already pending): install
# the normal way so the module card asks for a reboot.
ZYGISK_LIB_SAME="$CAN_HOT_INSTALL"
[ "$NEED_REBOOT" = "1" ] && CAN_HOT_INSTALL=0

HOT_API=0
if [ "$CAN_HOT_INSTALL" = "1" ] && [ "$KSU_HAS_HOT_INSTALL" = true ] && [ "$MODPATH" != "$LIVE_DIR" ]; then
  HOT_API=1
fi

if [ "$HOT_API" = "1" ]; then
  # Official KernelSU hot install: ksud moves the staged module over the live one
  # after this script and leaves no pending-update marker, so the manager shows the
  # close (X) button with no race. Scripts run from the staged dir and go live on the
  # swap; props are applied now by --hot-apply below, so no run script is needed.
  ui_print "- Zygisk libraries unchanged; hot-installing (no reboot)..."
  MODULE_HOT_INSTALL_REQUEST=true
  TARGET_SCRIPT="$MODPATH/post-fs-data.sh"
elif [ "$CAN_HOT_INSTALL" = "1" ]; then
  ui_print "- Zygisk libraries unchanged; hot-installing WebUI & scripts..."
  cp -f "$MODPATH/paths.sh" "$LIVE_DIR/paths.sh"   # every script below sources it: copy it first
  cp -f "$MODPATH/post-fs-data.sh" "$LIVE_DIR/post-fs-data.sh"
  cp -f "$MODPATH/service.sh" "$LIVE_DIR/service.sh"
  [ -f "$MODPATH/uninstall.sh" ] && cp -f "$MODPATH/uninstall.sh" "$LIVE_DIR/uninstall.sh"
  # The health check (Action button) was removed: drop the copy an earlier hot install left, or the button stays.
  rm -f "$LIVE_DIR/action.sh"
  [ -f "$MODPATH/backup.sh" ] && cp -f "$MODPATH/backup.sh" "$LIVE_DIR/backup.sh" && chmod 0755 "$LIVE_DIR/backup.sh"
  [ -f "$MODPATH/crosswebui.sh" ] && cp -f "$MODPATH/crosswebui.sh" "$LIVE_DIR/crosswebui.sh"
  # the WebUI's file picker (kernel patch card: Install file, Make from a boot image file)
  [ -f "$MODPATH/filepick.sh" ] && cp -f "$MODPATH/filepick.sh" "$LIVE_DIR/filepick.sh"
  # the manufacturer-in-the-kernel feasibility test (feat/lkm-spoof)
  [ -f "$MODPATH/rkpvb_jstr_diag_v2.sh" ] && cp -f "$MODPATH/rkpvb_jstr_diag_v2.sh" "$LIVE_DIR/rkpvb_jstr_diag_v2.sh"
  [ -f "$MODPATH/zygisk/src.sha256" ] && cp -f "$MODPATH/zygisk/src.sha256" "$LIVE_DIR/zygisk/src.sha256"
  # The RKP vb_state LKM (Duck Detector + picked apps): loader script + the ko/loader/helper assets.
  # Safe to hot-swap - they are only read when the user (re)loads the module.
  [ -f "$MODPATH/rkpvb_lkm.sh" ] && cp -f "$MODPATH/rkpvb_lkm.sh" "$LIVE_DIR/rkpvb_lkm.sh" && chmod 0755 "$LIVE_DIR/rkpvb_lkm.sh"
  if [ -d "$MODPATH/lkm" ]; then
    rm -rf "$LIVE_DIR/lkm.new" 2>/dev/null
    if cp -af "$MODPATH/lkm" "$LIVE_DIR/lkm.new" 2>/dev/null; then
      rm -rf "$LIVE_DIR/lkm" 2>/dev/null
      mv "$LIVE_DIR/lkm.new" "$LIVE_DIR/lkm" 2>/dev/null
    fi
  fi
  chmod 0755 "$LIVE_DIR/post-fs-data.sh" "$LIVE_DIR/service.sh"
  # Our own HTTPS downloader (scripts use it for every GitHub download; stock Android has no curl or wget).
  if [ -f "$MODPATH/bin/dl.jar" ]; then mkdir -p "$LIVE_DIR/bin" && cp -f "$MODPATH/bin/dl.jar" "$LIVE_DIR/bin/dl.jar" && chmod 0644 "$LIVE_DIR/bin/dl.jar"; fi

  # Swap the WebUI through a staging directory. If staging or the final rename
  # fails, the previous WebUI stays in place instead of being deleted first.
  WEB_NEW="$LIVE_DIR/webroot.new.$$"
  WEB_OLD="$LIVE_DIR/webroot.old.$$"
  rm -rf "$WEB_NEW" "$WEB_OLD"
  if cp -af "$MODPATH/webroot" "$WEB_NEW" 2>/dev/null && [ -f "$WEB_NEW/index.html" ]; then
    [ -d "$LIVE_DIR/webroot" ] && mv "$LIVE_DIR/webroot" "$WEB_OLD" 2>/dev/null
    if mv "$WEB_NEW" "$LIVE_DIR/webroot" 2>/dev/null; then
      rm -rf "$WEB_OLD"
    else
      [ -d "$WEB_OLD" ] && mv "$WEB_OLD" "$LIVE_DIR/webroot" 2>/dev/null
      rm -rf "$WEB_NEW" "$WEB_OLD"
      ui_print "! WebUI swap failed, keeping the previous WebUI"
    fi
  else
    rm -rf "$WEB_NEW"
    ui_print "! Could not stage the new WebUI, keeping the previous WebUI"
  fi

  # module.prop last: the version shown in the manager flips only after the
  # scripts and WebUI have landed.
  cp -f "$MODPATH/module.prop" "$LIVE_DIR/module.prop"
  TARGET_SCRIPT="$LIVE_DIR/post-fs-data.sh"
else
  TARGET_SCRIPT="$MODPATH/post-fs-data.sh"
fi

# KB_INFO was filled by the read-only --keybox run above; reuse it so the
# install-time and boot-time detection results cannot diverge.
KB=$(printf '%s\n' "$KB_INFO" | sed -n 's/^KEYBOX_PATH=//p' | head -n 1)
KS_MODULES=$(printf '%s\n' "$KB_INFO" | sed -n 's/^KEYSTORE_MODULES=//p' | head -n 1)
KS_WARNINGS=$(printf '%s\n' "$KB_INFO" | sed -n 's/^WARNINGS=//p' | head -n 1)

if [ -n "$KS_MODULES" ]; then
  printf '%s\n' "$KS_MODULES" | tr ';' '\n' | while IFS='|' read -r ks_label ks_id ks_state; do
    [ -n "$ks_label" ] || continue
    ui_print "- Keystore module: $ks_label ($ks_state, id=$ks_id)"
  done
fi

case "$KS_WARNINGS" in
  *multi_module*)
    ui_print "! More than one keystore module is enabled, they may conflict"
    ;;
esac
# The active keystore module is the original Oh My Keymint by qwq233 (post-fs-data.sh omk_original): no keybox of it
# is chosen, so nothing is applied. The install goes on.
OMK_ORIGINAL=0
case "$KS_WARNINGS" in
  *omk_original*)
    OMK_ORIGINAL=1
    ui_print "! RKP no longer pairs with the original OhMyKeymint (by qwq233)"
    ui_print "! Use TeeKa, or ITxiao6666's CustomMyKeymint; nothing is applied until then"
    ;;
esac

# Optional pair, information only: nothing is asked, installed or changed here.
# A copy installed a moment ago (before the reboot) counts as installed.
has_module() {
  { [ -f "/data/adb/modules/$1/module.prop" ] && [ ! -f "/data/adb/modules/$1/remove" ]; } || [ -f "/data/adb/modules_update/$1/module.prop" ]
}

# RKP does nothing beside the original OhMyKeymint, so it offers the way on: TeeKa, which takes over from OMK with the app
# list and the app keys. With no key pressed it goes ahead, so this is only asked
#   - when TeeKa can bring the app keys along (--omk-keys), or apps would lose their logins,
#   - in the root manager's install screen. An update started in the WebUI (--self-update, also of an older version)
#     shows no screen: nobody could say no there.
# OMK is only switched off, and only once TeeKa was downloaded and checked. See --takeover in post-fs-data.sh.
SWITCH_WAIT=15   # half seconds: 7.5 seconds
TAKEOVER=0
wait_key() {  # one volume key within SWITCH_WAIT half seconds: KEY=up, down or none
  KEY=none; _kf="$RKP_TMP/key.$$"; : > "$_kf"
  getevent -ql > "$_kf" 2>/dev/null &
  _kp=$!; _i=$SWITCH_WAIT
  while [ "$_i" -gt 0 ]; do
    case "$_i" in 15) ui_print "     7.5 ..." ;; 10) ui_print "     5 ..." ;; 5) ui_print "     2.5 ..." ;; esac
    sleep 0.5 2>/dev/null || sleep 1     # a sleep without fractions waits longer, never shorter
    _i=$((_i - 1))
    case "$(grep -m1 -E 'KEY_VOLUME(UP|DOWN) +DOWN' "$_kf" 2>/dev/null)" in
      *VOLUMEUP*) KEY=up; break ;;
      *VOLUMEDOWN*) KEY=down; break ;;
    esac
  done
  kill "$_kp" 2>/dev/null; wait "$_kp" 2>/dev/null; rm -f "$_kf"
}
if [ "$OMK_ORIGINAL" = "1" ] && ! has_module teeka && command -v getevent >/dev/null 2>&1 &&
   [ -z "$(grep -al -e '--self-updat[e]' /proc/[0-9]*/cmdline 2>/dev/null)" ] &&
   call_script "$MODPATH/post-fs-data.sh" --omk-keys 2>/dev/null | grep -q '^OMK_KEYS=ok'; then
  ui_print " "
  # at most 44 characters a line: the install screen wraps longer ones
  ui_print "********************************************"
  ui_print " Switch from OhMyKeymint to TeeKa?"
  ui_print " RKP cannot work with this OhMyKeymint."
  ui_print " "
  ui_print " Your app list, keybox and app keys come"
  ui_print " along, so your apps stay logged in."
  ui_print " OhMyKeymint is switched off, not removed."
  ui_print " "
  ui_print " [+] Volume UP   = no, keep OhMyKeymint"
  ui_print " [-] Volume DOWN = yes"
  ui_print " (no key in 7.5 seconds = yes)"
  wait_key
  if [ "$KEY" = up ]; then
    ui_print " - Keeping OhMyKeymint, nothing changed"
  else
    ui_print " - Downloading TeeKa..."
    _got=$(call_script "$MODPATH/post-fs-data.sh" --install-addon fetch 2>/dev/null | sed -n 's/^ADDON_RESULT=//p')
    if [ "$_got" = ok ]; then
      TAKEOVER=1
      ui_print " - Downloaded and checked"
    else
      ui_print " ! TeeKa could not be downloaded"
      ui_print "   (${_got:-no answer})."
      ui_print " ! OhMyKeymint stays on, nothing changed."
    fi
  fi
  ui_print "********************************************"
  ui_print " "
fi

if has_module teeka; then
  ui_print "- 🟢 TeeKa is installed (keystore engine with built-in WebUI)"
elif [ "$TAKEOVER" = "0" ]; then
  ui_print "- 🟡 Optional: TeeKa, a keystore engine with a built-in WebUI: https://github.com/Najip/TeeKa/releases/latest"
fi

if [ -n "$KB" ]; then
  ui_print "- Found keybox: $KB"
  ui_print "- Preparing RKP manufacturer data..."
  if [ "$IS_FIRST_INSTALL" = "1" ]; then
    HOT_OUT=$(call_script "$TARGET_SCRIPT" --hot-apply --first-install 2>&1)
  else
    HOT_OUT=$(call_script "$TARGET_SCRIPT" --hot-apply 2>&1)
  fi
  ui_print "- $HOT_OUT"
elif [ "$OMK_ORIGINAL" = "0" ]; then
  ui_print "- No keybox.xml found yet, import one and reboot"
fi

if [ "$CAN_HOT_INSTALL" = "1" ]; then
  rm -f "$REBOOT_FLAG"
  # Drop the stale "[Reboot pending]" suffix now that no reboot is needed.
  call_script "$TARGET_SCRIPT" --refresh-desc >/dev/null 2>&1
  if [ "$HOT_API" != "1" ]; then
    # Older manager without hot-install support: it leaves a pending-update marker and
    # finishes at the next boot, so clear the marker by hand to keep the close button.
    (
      sleep 1
      rm -f "$LIVE_DIR/update"
      rm -rf "$MODPATH"
      sleep 1
      rm -f "$LIVE_DIR/update"
    ) >/dev/null 2>&1 &
  fi
  # The kernel patch: while it is loaded, the update's object goes in by itself once the new files are live, with no
  # Unload and Load by hand. rkpvb_lkm.sh reload keeps the same object in, swaps in a changed one under the boot guard,
  # and puts the old one back if the new one will not load; Settings > kernel patch shows what it did. In its own
  # session, so it outlives this script.
  if grep -q '^rkpvb ' /proc/modules 2>/dev/null && [ -f "$MODPATH/rkpvb_lkm.sh" ]; then
    if command -v setsid >/dev/null 2>&1; then
      setsid sh "$MODPATH/rkpvb_lkm.sh" reload-after "$MODPATH" "$LIVE_DIR" </dev/null >/dev/null 2>&1 &
    else
      nohup sh "$MODPATH/rkpvb_lkm.sh" reload-after "$MODPATH" "$LIVE_DIR" </dev/null >/dev/null 2>&1 &
    fi
    ui_print "- Kernel patch is loaded: the update's kernel object goes in without a reboot"
  fi
  if [ "$TAKEOVER" = "1" ]; then ui_print "- RKP is installed"
  else ui_print "- Hot-install complete (WebUI ready immediately, no reboot required)"; fi
else
  # --mark-reboot touches the flag and refreshes the module description.
  call_script "$TARGET_SCRIPT" --mark-reboot >/dev/null 2>&1 || touch "$REBOOT_FLAG" 2>/dev/null
  if [ "$IS_FIRST_INSTALL" = "1" ]; then
    ui_print "- Reboot required to activate module (first install)"
  elif [ "$NEED_REBOOT" = "1" ] && [ "$ZYGISK_LIB_SAME" = "1" ]; then
    ui_print "- Reboot required, a Zygisk setting was changed"
  else
    ui_print "- Reboot required to load updated Zygisk library"
  fi
fi

# TeeKa goes in once this installer has ended. A copy of the script runs, because the staged one moves meanwhile.
if [ "$TAKEOVER" = "1" ]; then
  mkdir -p "$RKP_TMP/takeover" && cp "$MODPATH/post-fs-data.sh" "$MODPATH/paths.sh" "$RKP_TMP/takeover/"
  _sh=sh; [ -x /data/adb/ksu/bin/busybox ] && _sh="/data/adb/ksu/bin/busybox sh"
  if command -v setsid >/dev/null 2>&1; then
    setsid $_sh "$RKP_TMP/takeover/post-fs-data.sh" --takeover $$ </dev/null >/dev/null 2>&1 &
  else
    nohup $_sh "$RKP_TMP/takeover/post-fs-data.sh" --takeover $$ </dev/null >/dev/null 2>&1 &
  fi
  ui_print " "
  ui_print "********************************************"
  ui_print " NOT DONE YET: TeeKa goes in now."
  ui_print " Wait about 20 seconds for the notification"
  ui_print " \"TeeKa is ready\", then restart once."
  ui_print "********************************************"
fi
