#!/system/bin/sh
# Opens the WebUI of the companion module (TeeKa <-> RKP-Mfr-Auto-Match) in the app that shows this WebUI.
# The same file ships in both modules.
#
# Which app: the one in front right now (dumpsys window), and only when that screen is a WebUI screen (its class name
# has "WebUI" in it). So it follows the manager you use today, also after you switch: KernelSU (me.weishu.kernelsu),
# KernelSU Next (com.rifsxd.ksunext), SukiSU Ultra (com.sukisu.nova, before com.sukisu.ultra), ReSukiSU / BakaSU
# (com.resukisu.resukisu), APatch (me.bmax.apatch), MMRL (com.dergoogler.mmrl), WebUI X (com.dergoogler.mmrl.wx),
# KsuWebUI (io.github.a13e300.ksuwebui), and builds with a changed package name. Anything else: no Open button.
#
# How the module is passed: each app reads it a different way, so all of them go along (an app ignores the others):
#   data ksu://webui?id=ID   KernelSU, SukiSU, ReSukiSU (the "id" query)
#   extra id / name          KernelSU Next, APatch, KsuWebUI (APatch needs both)
#   extra MODULE_ID          WebUI X        extra MOD_ID   MMRL
# The WebUI screens are not exported in most of these apps; am started from root may still open them.
#
#   probe VERID NOTEFILE ID...   HOST=<package/activity or empty>, VER=<version of VERID, when installed and enabled>,
#                                OPEN=<first ID with a webroot/index.html>, NOTE=<first line of NOTEFILE>
#   open ID NAME                 OPENED, or FAILED <why>
ADB=${RKP_TEST_ADB:-/data/adb}

host() {
  # the window in focus; when that is not a WebUI (a dialog on top, say), the resumed activity
  for src in "dumpsys window" "dumpsys activity activities"; do
    c=$($src 2>/dev/null | grep -m1 -E 'mCurrentFocus=Window|topResumedActivity|mResumedActivity' |
      grep -oE '[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+/[A-Za-z0-9_.$]+' | head -n 1)
    case "$c" in *[Ww][Ee][Bb][Uu][Ii]*) echo "$c"; return 0 ;; esac
  done
  return 1
}

case "$1" in
  probe)
    verid=$2; note=$3; shift 3
    # First: is there a WebUI to open at all? Only then ask Android which app is in front. That question (dumpsys) is
    # the slow part of this probe, and without something to open its answer is not used. Same lines as before.
    M="$ADB/modules/$verid"; there=""; ver=""; open=""
    if [ -f "$M/module.prop" ] && [ ! -e "$M/disable" ] && [ ! -e "$M/remove" ]; then
      there=1
      ver=$(sed -n 's/^version=//p' "$M/module.prop" | head -n 1 | tr -d '\r')
      for id in "$@"; do
        if [ -f "$ADB/modules/$id/webroot/index.html" ] && [ ! -e "$ADB/modules/$id/disable" ]; then open=$id; break; fi
      done
    fi
    if [ -n "$open" ]; then echo "HOST=$(host)"; else echo "HOST="; fi
    [ -n "$there" ] && echo "VER=$ver"
    [ -n "$open" ] && echo "OPEN=$open"
    echo "NOTE=$(head -n 1 "$note" 2>/dev/null | tr -d '\r')"
    ;;
  open)
    id=$2; name=$3
    case "$id" in ''|*[!A-Za-z0-9._-]*) echo "FAILED bad id"; exit 1 ;; esac
    c=$(host) || { echo "FAILED no WebUI app in front"; exit 1; }
    [ -f "$ADB/modules/$id/webroot/index.html" ] || { echo "FAILED $id has no WebUI"; exit 1; }
    out=$(am start --user current -n "$c" -d "ksu://webui?id=$id" --es id "$id" --es name "$name" \
      --es MODULE_ID "$id" --es MOD_ID "$id" 2>&1)
    rc=$?
    case "$out" in *Error*|*Exception*|*"does not exist"*) rc=1 ;; esac
    if [ "$rc" = 0 ]; then echo OPENED; else echo "FAILED $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; exit 1; fi
    ;;
  *) echo "usage: crosswebui.sh probe VERID NOTEFILE ID... | open ID NAME"; exit 2 ;;
esac
