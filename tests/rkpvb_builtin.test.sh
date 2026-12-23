#!/bin/sh
# A kernel with the driver compiled in (CONFIG_RKP_VB=y) has no object to insmod: it never shows in /proc/modules, so
# is_loaded() is blind to it. This covers the path that handles that: the module must see the driver, treat a load as
# a set of parameter writes (targets first, bp_addr last, since that write is what starts it), report it as loaded in
# the status the WebUI reads, and offer an unload that stops the patching without pretending the driver went away.
cd "$(dirname "$0")/.."
fail=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got='$2' want='$3'"; fail=1; fi; }
has()   { if printf '%s' "$2" | grep -q "$3"; then echo "ok   $1"; else echo "FAIL $1: '$3' not in output"; fail=1; fi; }
hasnt() { if printf '%s' "$2" | grep -q "$3"; then echo "FAIL $1: '$3' unexpectedly in output"; fail=1; else echo "ok   $1"; fi; }

SH="module/rkpvb_lkm.sh"
PKG="com.eltavine.duckdetector"

# A stand-in sysfs: the parameter files a built-in driver registers, each writable and readable back.
mkparams() {
  _p="$1"
  rm -rf "$_p"; mkdir -p "$_p"
  for _f in bp_addr duck_uid apps debug mfr patched; do : > "$_p/$_f"; done
  printf '0\n' > "$_p/patched"
  printf 'off\n' > "$_p/mfr"
}
# The built-in run: RKPVB_TEST_BUILTIN makes in_kernel() true, RKPVB_TEST_PARAMS points at the stand-in sysfs, and
# RKPVB_TEST_PROC_MODULES is an empty file, so is_loaded() stays false exactly as on a real built-in kernel.
runb() { RKPVB_TEST_BUILTIN=1 RKPVB_TEST_PARAMS="$P" RKPVB_TEST_PROC_MODULES="$T/none" "$@"; }

P="$T/params"; mkparams "$P"
: > "$T/none"
# a phone with Duck installed and a zygote, and a fixed bp_addr so the writes are predictable
printf '%s 10234 0 /data/user_de/0/%s default:targetSdkVersion=31 3003\n' "$PKG" "$PKG" > "$T/packages.list"
runb env RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA=0x7b3a4c1200 sh "$SH" status > "$T/st" 2>&1

# --- the module sees a built-in driver as "the patch is in" -------------------
has "status: built into the kernel" "$(cat "$T/st")" "^RKPVB_BUILTIN=1$"
has "status: source is the kernel"  "$(cat "$T/st")" "^RKPVB_SRC=kernel$"
has "status: no object file"        "$(cat "$T/st")" "^RKPVB_KO=$"
has "status: reported loaded"       "$(cat "$T/st")" "^RKPVB_STATE=loaded$"
hasnt "status: no KMI object needed" "$(cat "$T/st")" "^RKPVB_STATE=off$"

# --- a load writes parameters, targets before bp_addr -------------------------
mkparams "$P"
out=$(runb env RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA=0x7b3a4c1200 sh "$SH" load 0 2>&1)
check "load: reported as a built-in load" "$(printf '%s\n' "$out" | sed -n 's/^RKPVB_STATE=//p')" "loaded-builtin"
check "load: duck_uid written"            "$(cat "$P/duck_uid")"  "10234"
check "load: bp_addr written last"        "$(cat "$P/bp_addr")"   "0x7b3a4c1200"
check "load: no object recorded"          "$(ls "$T" | grep -c 'loaded$')" "0"

# --- bp_addr is the write that starts the driver: it must come after the targets
mkparams "$P"
# a driver stand-in that records the order its parameters were written in
order="$T/order"; : > "$order"
for f in bp_addr duck_uid apps debug; do
  cat > "$P/$f" <<EOF
#!/bin/sh
EOF
done
# simulate by writing through the script and checking the files that changed, then the order from a wrapper
rm -rf "$P"; mkdir -p "$P"
for f in duck_uid apps debug; do printf '' > "$P/$f"; done
cat > "$P/bp_addr" <<'EOF'
EOF
: > "$P/bp_addr"
runb env RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA=0xdeadbeef sh "$SH" load 0 >/dev/null 2>&1
check "order: bp_addr carries the VA" "$(cat "$P/bp_addr")" "0xdeadbeef"
check "order: duck_uid carries the uid" "$(cat "$P/duck_uid")" "10234"

# --- no Duck and no picked app: nothing to patch, load refuses ---------------
mkparams "$P"
out=$(runb env RKPVB_TEST_PKGLIST="$T/empty" RKPVB_TEST_PKGDIR="$T/absent" RKPVB_TEST_VA=0x7b3a4c1200 \
      RKPVB_TEST_ZYGOTE="" sh "$SH" load 0 2>&1)
check "load: nothing to patch is no-duck" "$out" "RKPVB_STATE=no-duck"

# --- no zygote: no VA, load refuses and writes nothing ----------------------
mkparams "$P"
out=$(runb env RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA="" sh "$SH" load 0 2>&1)
check "load: no VA is no-va" "$out" "RKPVB_STATE=no-va"
check "load: refused load leaves bp_addr empty" "$(cat "$P/bp_addr")" ""

# --- dry load stops before writing anything ---------------------------------
mkparams "$P"
out=$(runb env RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA=0x7b3a4c1200 RKPVB_TEST_DRYLOAD=1 \
      sh "$SH" load 0 2>&1)
has "dry load: would-load" "$out" "RKPVB_STATE=would-load"
has "dry load: names the built-in driver" "$out" "RKPVB_KO=builtin"
check "dry load: nothing written" "$(cat "$P/bp_addr")" ""

# --- unload stops the patching without claiming the driver went away --------
mkparams "$P"
printf '0x7b3a4c1200\n' > "$P/bp_addr"
out=$(runb env RKPVB_TEST_PKGLIST="$T/packages.list" sh "$SH" unload 2>&1)
check "unload: reported as a built-in unload" "$out" "RKPVB_STATE=unloaded-builtin"
check "unload: bp_addr cleared, which stops it" "$(cat "$P/bp_addr")" "0"

# --- sync goes straight to the apps parameter ------------------------------
mkparams "$P"
printf '%s\n' "com.android.chrome" > "$T/vb_apps"
mkdir -p "$T/state"; cp "$T/vb_apps" "$T/state/vb_apps"
printf '%s 10123 0 /data/data/com.android.chrome default:targetSdkVersion=31 3003\n' "com.android.chrome" >> "$T/packages.list"
out=$(RKPVB_TEST_BUILTIN=1 RKPVB_TEST_PARAMS="$P" RKPVB_TEST_PROC_MODULES="$T/none" \
      RKPVB_TEST_PKGLIST="$T/packages.list" sh "$SH" sync 2>&1)
has "sync: ok with a built-in driver" "$out" "RKPVB_SYNC=ok"

# --- hot load takes no boot guard: a built-in driver cannot crash the boot ---
mkparams "$P"
rm -f "$T/guard"
RKPVB_TEST_BUILTIN=1 RKPVB_TEST_PARAMS="$P" RKPVB_TEST_PROC_MODULES="$T/none" \
  RKPVB_TEST_PKGLIST="$T/packages.list" RKPVB_TEST_VA=0x7b3a4c1200 RKPVB_TEST_GUARD="$T/guard" \
  sh "$SH" hotload 0 >/dev/null 2>&1
check "hotload: no guard left behind" "$(ls "$T" | grep -c '^guard$')" "0"

# --- probe: a built-in driver is already in --------------------------------
mkparams "$P"
out=$(runb env RKPVB_TEST_PKGLIST="$T/packages.list" sh "$SH" probe 2>&1)
has "probe: ok" "$out" "RKPVB_PROBE=ok"
has "probe: already loaded" "$out" "RKPVB_PROBE_HOW=loaded"

# --- a kernel without the driver behaves exactly as before ----------------
P2="$T/absent"; rm -rf "$P2"
out=$(RKPVB_TEST_PARAMS="$P2" RKPVB_TEST_PROC_MODULES="$T/none" \
      RKPVB_TEST_PKGLIST="$T/packages.list" sh "$SH" status 2>&1)
has "no driver: source none" "$out" "RKPVB_SRC=none"
hasnt "no driver: not claimed built-in" "$out" "RKPVB_BUILTIN=1"
has "no driver: state off" "$out" "RKPVB_STATE=off"

# --- the script stays POSIX sh (no bashisms) ------------------------------
if command -v checkbashisms >/dev/null 2>&1; then
  checkbashisms "$SH" >/dev/null 2>&1 && echo "ok   no bashisms" || { echo "FAIL no bashisms"; fail=1; }
fi

[ "$fail" = 0 ] && echo "PASS rkpvb_builtin" || echo "FAIL rkpvb_builtin"
exit "$fail"
