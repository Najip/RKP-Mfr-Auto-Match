#!/bin/sh
# An installed kernel object of your own (custom.ko, built in a fork for a non-GKI kernel) is opaque: the module cannot
# rebuild it. When an update changes the module's object, the module compares the object source version it stamped
# (lkm/ko/srcver) with the version recorded when the object was installed (custom.srcver), and - only when both are known
# and differ - reports it as stale, so the updater and the WebUI can tell the user to rebuild. This covers: recording the
# version at install, the staleness comparison (and its conservative "unknown -> not stale" cases), the status flags, and
# the reload result that a loaded self-built object gets on such an update.
cd "$(dirname "$0")/.."
fail=0
chk() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

REL=test-kernel-6.1
M="$T/mod"; mkdir -p "$M/lkm/ko"
cp module/rkpvb_lkm.sh module/paths.sh "$M/"
SH="$M/rkpvb_lkm.sh"
# a helper stand-in: reports the object is a valid rkpvb object for this kernel (cmd_install's checks)
HELP="$T/helper"; printf '#!/bin/sh\ncase "$1" in --ko) echo KO_ARCH=aarch64; echo KO_NAME=rkpvb; echo "KO_VERMAGIC=%s SMP preempt";; esac\n' "$REL" > "$HELP"; chmod 755 "$HELP"
ADB="$T/adb"; ST="$ADB/rkp_mfr_auto/state"; LK="$ADB/rkp_mfr_auto/lkm"; mkdir -p "$ST" "$LK"
run() { RKPVB_TEST_ADB="$ADB" RKPVB_TEST_RELEASE="$REL" RKPVB_TEST_HELPER="$HELP" sh "$SH" "$@" 2>/dev/null; }
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1; }

echo AAAA > "$M/lkm/ko/srcver"                       # the module's current object source version

# --- install records the source version it was built against ---
KOF="$T/rkpvb-$REL.ko"; printf 'dummy-object-bytes\n' > "$KOF"
out=$(run install "$KOF")
chk "install ok" 'printf "%s" "$out" | grep -q "^RKPVB_INSTALL=ok"'
chk "install recorded the current source version" '[ "$(cat "$LK/custom.srcver")" = AAAA ]'
chk "an installed object of your own exists" '[ -f "$LK/custom.ko" ]'

# --- same version: not stale ---
chk "srcstale: same version -> not stale" 'run srcstale | grep -qx "RKPVB_SRC_STALE=0"'
st=$(run status)
chk "status: self-built flagged" 'printf "%s" "$st" | grep -qx "RKPVB_SELFBUILT=1"'
chk "status: not stale" 'printf "%s" "$st" | grep -qx "RKPVB_SRC_STALE=0"'

# --- an update changes the object: now stale ---
echo BBBB > "$M/lkm/ko/srcver"
chk "srcstale: changed object -> stale" 'run srcstale | grep -qx "RKPVB_SRC_STALE=1"'
chk "status: stale" 'run status | grep -qx "RKPVB_SRC_STALE=1"'

# --- a loaded self-built object gets the stale reload result, not a silent "same" ---
PM="$T/procmods"; echo "rkpvb 16384 0 - Live 0x0" > "$PM"
SUM=$(cksum < "$LK/custom.ko" | awk '{print $1"-"$2}'); printf '%s %s\n' "$SUM" "$LK/custom.ko" > "$ST/vb_lkm_loaded"
rl=$(RKPVB_TEST_ADB="$ADB" RKPVB_TEST_RELEASE="$REL" RKPVB_TEST_HELPER="$HELP" RKPVB_TEST_PROC_MODULES="$PM" sh "$SH" reload 2>/dev/null)
chk "reload: loaded self-built + changed object -> self-built-stale" 'printf "%s" "$rl" | grep -qx "RKPVB_RELOAD=self-built-stale"'
echo AAAA > "$M/lkm/ko/srcver"
rl2=$(RKPVB_TEST_ADB="$ADB" RKPVB_TEST_RELEASE="$REL" RKPVB_TEST_HELPER="$HELP" RKPVB_TEST_PROC_MODULES="$PM" sh "$SH" reload 2>/dev/null)
chk "reload: same object -> plain same" 'printf "%s" "$rl2" | grep -qx "RKPVB_RELOAD=same"'

# --- conservative: unknown versions are never called stale ---
echo BBBB > "$M/lkm/ko/srcver"; rm -f "$LK/custom.srcver"
chk "srcstale: recorded version unknown -> not stale" 'run srcstale | grep -qx "RKPVB_SRC_STALE=0"'
echo AAAA > "$LK/custom.srcver"; rm -f "$M/lkm/ko/srcver"
chk "srcstale: shipped version unknown -> not stale" 'run srcstale | grep -qx "RKPVB_SRC_STALE=0"'
echo BBBB > "$M/lkm/ko/srcver"; rm -f "$LK/custom.ko"
chk "srcstale: no object of your own -> not stale" 'run srcstale | grep -qx "RKPVB_SRC_STALE=0"'

# --- make / remove clear the recorded version ---
echo AAAA > "$M/lkm/ko/srcver"; printf 'x\n' > "$LK/custom.ko"; echo AAAA > "$LK/custom.srcver"
run remove >/dev/null 2>&1
chk "remove clears the recorded version" '[ ! -e "$LK/custom.srcver" ] && [ ! -e "$LK/custom.ko" ]'

# --- wiring: the updater and the WebUI act on the stale flag ---
chk "CI stamps the object source version into the package" 'grep -q "module/lkm/ko/srcver" .github/workflows/build.yml'
chk "updater checks srcstale after an install" 'grep -q "rkpvb_lkm.sh\" srcstale" module/post-fs-data.sh'
chk "updater emits a rebuild signal" 'grep -q "UPD_SELFBUILT=rebuild" module/post-fs-data.sh'
chk "updater tells the user to rebuild and reinstall" 'grep -q "Rebuild it for your kernel and reinstall it" module/post-fs-data.sh'
chk "WebUI shows the stale note from the flag" 'grep -q "SRC_STALE === \"1\"" module/webroot/index.html'
chk "WebUI has the rebuild note text (both locales)" '[ "$(grep -c "lkm.srcStale.body" module/webroot/index.html)" -ge 3 ]'

[ "$fail" = 0 ] && echo "ALL OK" || { echo "SOME FAILED"; exit 1; }
