#!/bin/sh
# Fixture tests for OMK config.toml and TeeKa engine.conf parsing, StrongBox keybox
# conflict detection, and Zygisk detector precedence in whitelist mode.
cd "$(dirname "$0")/.."
fail=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

check() {
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: got='$2' want='$3'"
    fail=1
  fi
}

# Syntax check on both POSIX sh and Android mksh (when present)
if sh -n module/post-fs-data.sh; then
  echo "ok   post-fs-data.sh sh -n"
else
  echo "FAIL post-fs-data.sh sh -n"
  fail=1
fi
if [ -x /system/bin/sh ]; then
  if /system/bin/sh -n module/post-fs-data.sh; then
    echo "ok   post-fs-data.sh /system/bin/sh -n"
  else
    echo "FAIL post-fs-data.sh /system/bin/sh -n"
    fail=1
  fi
fi

# Extract OMK/keybox helpers from module/post-fs-data.sh with /data/ redirected to $T/data/
awk '
  /^warn\(\)/ { p = 1 }
  /^ks_tricky_variant\(\)/ { p = 0 }
  /^add_mfr_variant\(\)/ { p = 1 }
  /^scan_ks_dirs$/ { exit }
  p { print }
' module/post-fs-data.sh | sed "s|/data/|$T/data/|g" > "$T/helpers.sh"

dlog() { :; }
parse_keybox() {
  cat "$1" 2>/dev/null
}
. "$T/helpers.sh"
# the two places of OMK's config, as post-fs-data.sh passes them
omk_attest_manufacturer() { engine_attest_manufacturer "$T/data/misc/keystore/omk/config.toml" "$T/data/adb/omk/config.toml"; }

# 1. omk_attest_manufacturer: CRLF + comments + other sections
mkdir -p "$T/data/misc/keystore/omk" "$T/data/adb/omk"
printf '[other]\r\nmanufacturer = "IgnoreMe"\r\n[device]\r\nbrand = "Xiaomi"\r\nmanufacturer = "Xiaomi" # inline\r\n' \
  > "$T/data/misc/keystore/omk/config.toml"
check "omk config CRLF + quotes" "$(omk_attest_manufacturer)" "Xiaomi"

# 2. omk_attest_manufacturer: single quotes and unquoted with comment
printf "[device]\nmanufacturer = 'OnePlus'\n" > "$T/data/misc/keystore/omk/config.toml"
check "omk config single quotes" "$(omk_attest_manufacturer)" "OnePlus"

printf "[device]\nmanufacturer = Google   # comment\n" > "$T/data/misc/keystore/omk/config.toml"
check "omk config unquoted" "$(omk_attest_manufacturer)" "Google"

# 3. omk_attest_manufacturer: fallback to /data/adb/omk/config.toml
rm -f "$T/data/misc/keystore/omk/config.toml"
printf '[device]\r\nmanufacturer = "Samsung"\r\n' > "$T/data/adb/omk/config.toml"
check "omk config /data/adb fallback" "$(omk_attest_manufacturer)" "Samsung"

# 4. valid_mfr rejects unsafe values from config.toml
valid_mfr "Xiaomi" && echo "ok   valid_mfr accepts Xiaomi" || { echo "FAIL valid_mfr Xiaomi"; fail=1; }
if valid_mfr 'Bad;Value'; then
  echo "FAIL valid_mfr accepted unsafe value"
  fail=1
else
  echo "ok   valid_mfr rejects unsafe value"
fi

# 4b. teeka_attest_manufacturer: identity.manufacturer from TeeKa's engine.conf, read as TeeKa reads it
mkdir -p "$T/data/misc/keystore/teeka"
TKC="$T/data/misc/keystore/teeka/engine.conf"
tk() { printf "$1" > "$TKC"; teeka_attest_manufacturer "$TKC"; }
check "teeka plain" "$(tk 'schema=1\nidentity.brand=Redmi\nidentity.manufacturer=Xiaomi\n')" "Xiaomi"
check "teeka spaces around key and value" "$(tk '  identity.manufacturer =  OnePlus \n')" "OnePlus"
check "teeka CRLF" "$(tk '# a\r\nidentity.manufacturer=Google\r\n\r\n')" "Google"
check "teeka BOM on the first line" "$(tk '\357\273\277identity.manufacturer=Sony\n')" "Sony"
check "teeka no newline at the end" "$(tk 'identity.manufacturer=Nokia')" "Nokia"
check "teeka commented out" "$(tk '# identity.manufacturer=Nope\nschema=1\n')" ""
check "teeka blank value" "$(tk 'identity.manufacturer=\nidentity.model=X\n')" ""
check "teeka a longer key is another key" "$(tk 'identity.manufacturer_x=Nope\n')" ""
check "teeka value keeps its own =" "$(tk 'identity.manufacturer=A=B\n')" "A=B"
check "teeka key given twice: refused" "$(tk 'identity.manufacturer=A\nidentity.manufacturer=B\n'; echo "rc=$?")" "rc=2"
check "teeka line without =: refused" "$(tk 'identity.manufacturer=A\nbroken\n'; echo "rc=$?")" "rc=2"
rm -f "$TKC"
check "teeka no file" "$(teeka_attest_manufacturer "$TKC"; echo "rc=$?")" "rc=1"

# 5. OhMyKeymint keybox discovery: TEE + StrongBox matching -> no conflict
reset_state() {
  KB=""; KB_OWNER=""; MFR=""; IS_RKP=0; CHOSEN=0; RKP_MFRS=""; WARNINGS=""
  SEEN_FILE="$T/seen"
  : > "$SEEN_FILE"
}

reset_state
printf 'RKP:Google\n' > "$T/data/misc/keystore/omk/keybox.xml"
printf 'RKP:Google\n' > "$T/data/misc/keystore/omk/keybox_strongbox.xml"
discover_module_keyboxes OhMyKeymint "Oh My Keymint" 1
check "omk TEE+SB match MFR" "$MFR" "Google"
check "omk TEE+SB match RKP_MFRS" "$RKP_MFRS" "Google"

# 6. OhMyKeymint keybox discovery: TEE != StrongBox -> keeps TEE primary, records both in RKP_MFRS
reset_state
printf 'RKP:Google\n' > "$T/data/misc/keystore/omk/keybox.xml"
printf 'RKP:Xiaomi\n' > "$T/data/misc/keystore/omk/keybox_strongbox.xml"
discover_module_keyboxes OhMyKeymint "Oh My Keymint" 1
check "omk TEE!=SB primary stays TEE" "$MFR" "Google"
check "omk TEE!=SB primary path" "$KB" "$T/data/misc/keystore/omk/keybox.xml"
check "omk TEE!=SB conflict variants" "$RKP_MFRS" "Google;Xiaomi"

# 7. OhMyKeymint keybox discovery: non-RKP TEE + RKP StrongBox -> falls back cleanly
reset_state
printf 'NONE\n' > "$T/data/misc/keystore/omk/keybox.xml"
printf 'RKP:Google\n' > "$T/data/misc/keystore/omk/keybox_strongbox.xml"
discover_module_keyboxes OhMyKeymint "Oh My Keymint" 1
check "omk non-RKP TEE falls back to SB" "$MFR" "Google"
check "omk fallback path is SB" "$KB" "$T/data/misc/keystore/omk/keybox_strongbox.xml"

# 8. Zygisk main.cpp keeps detector apps out of is_wl in both list modes and matches *_zygote
if grep -q 'is_blacklist_mode() ? (!listed && !is_detector && !is_cam && !is_hardcoded_package(proc_name)) : (listed && !is_detector);' zygisk/jni/main.cpp; then
  echo "ok   zygisk detector excluded from is_wl in whitelist mode"
else
  echo "FAIL zygisk detector guard missing"
  fail=1
fi
if grep -q 'strcmp(proc_name + plen, "_zygote") == 0' zygisk/jni/main.cpp && \
   grep -q 'strcmp(proc_name + n, "_zygote") == 0' zygisk/jni/main.cpp; then
  echo "ok   zygisk matches app zygote (*_zygote) processes"
else
  echo "FAIL zygisk *_zygote matching missing"
  fail=1
fi
if grep -q 'errno == EINTR' zygisk/jni/main.cpp; then
  echo "ok   zygisk IPC retries on EINTR"
else
  echo "FAIL zygisk IPC EINTR handling missing"
  fail=1
fi

# 9. WebUI: no direct getElementById("...").addEventListener on a missing HTML id
missing_listeners=$(awk '
  {
    s = $0
    while (match(s, /id="[^"]+"/)) {
      ids[substr(s, RSTART + 4, RLENGTH - 5)] = 1
      s = substr(s, RSTART + RLENGTH)
    }
    s = $0
    while (match(s, /document\.getElementById\("[^"]+"\)\.addEventListener/)) {
      id = substr(s, RSTART + 25, RLENGTH - 44)
      refs[id] = NR
      s = substr(s, RSTART + RLENGTH)
    }
  }
  END {
    for (id in refs) if (!(id in ids)) printf "%s:%d ", id, refs[id]
  }
' module/webroot/index.html)
check "webui no unguarded missing-id listeners" "$missing_listeners" ""

# 10. SEEN_FILE signal trap exits cleanly on SIGTERM and removes temp file
if grep -q "trap 'exit 143' TERM" module/post-fs-data.sh && \
   grep -q 'trap '\''rc=\$?; rm -f "\$SEEN_FILE"' module/post-fs-data.sh; then
  echo "ok   post-fs-data.sh SEEN_FILE trap exits and cleans up on signal"
else
  echo "FAIL post-fs-data.sh SEEN_FILE signal trap missing"
  fail=1
fi

# 11. Zygisk hardening: thread-safe log mutex, O_CLOEXEC fopen, no-op skip when props match
if grep -q 'pthread_mutex_lock(&g_log_mu)' zygisk/jni/main.cpp && \
   grep -q 'props_already_match(' zygisk/jni/main.cpp && \
   ! grep -qE 'fopen\([^,]+,[[:space:]]*"[raw]"' zygisk/jni/main.cpp; then
  echo "ok   zygisk hardened (mutex, props_already_match, O_CLOEXEC)"
else
  echo "FAIL zygisk hardening checks failed"
  fail=1
fi

# 12. No runtime files created under world-searchable /dev or /data/local/tmp
if ! grep -qE '>[[:space:]]*/dev/\.rkp|ZIP_FILE = "/data/local/tmp/' module/post-fs-data.sh module/webroot/index.html; then
  echo "ok   no runtime files written to /dev or /data/local/tmp"
else
  echo "FAIL runtime file leak to /dev or /data/local/tmp found"
  fail=1
fi

exit "$fail"
