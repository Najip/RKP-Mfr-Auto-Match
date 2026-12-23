#!/bin/sh
# The switch from OhMyKeymint to TeeKa that the installer offers (customize.sh) and that post-fs-data.sh carries out:
# --omk-keys (can the app keys come along), --install-addon fetch (the checked zip) and --takeover (OMK off, TeeKa in).
cd "$(dirname "$0")/.."
fail=0
chk() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
A="$T/adb"; O="$T/omk"; M="$T/mod"; OFF="$A/modules/oh_my_keymint/disable"
mkdir -p "$A/modules/oh_my_keymint" "$A/omk_control" "$O/data" "$M" "$T/bin" "$T/web"
cp module/post-fs-data.sh module/paths.sh "$M/"
export RKP_TEST_ADB="$A" RKP_TEST_OMK="$O" RKP_TEST_DELAY=0 DL_JAR="$T/none.jar"
pf() { PATH="$T/bin:$PATH" sh "$M/post-fs-data.sh" "$@" 2>/dev/null; }

# --- can the keys come along
hex() { printf "$1%.0s" $(seq 64); }
good() { printf '[crypto]\nkak_seed = "%s"\nroot_kek_seed = "%s"\n' "$(hex a)" "$(hex 1)" > "$O/config.toml"; echo db > "$O/data/keymaster.db"; mkdir -p "$A/omk_control"; rm -f "$A/omk_control/reset_done"; }
good; chk "keys: addon, secrets and database are there" '[ "$(pf --omk-keys)" = OMK_KEYS=ok ]'
rm -r "$A/omk_control"; chk "keys: not without the OMK addon" '[ "$(pf --omk-keys)" = OMK_KEYS=no ]'
good; : > "$A/omk_control/reset_done"; chk "keys: not after a full reset" '[ "$(pf --omk-keys)" = OMK_KEYS=no ]'
good; rm "$O/data/keymaster.db"; chk "keys: not without the database" '[ "$(pf --omk-keys)" = OMK_KEYS=no ]'
good; sed -i 's/^kak_seed = .*/kak_seed = "abc"/' "$O/config.toml"; chk "keys: not with a damaged secret" '[ "$(pf --omk-keys)" = OMK_KEYS=no ]'
good; rm "$O/config.toml"; chk "keys: not without config.toml" '[ "$(pf --omk-keys)" = OMK_KEYS=no ]'

# --- the download: GitHub is a stand-in, wget and busybox never reach the network
D="https://github.com/Najip/TeeKa/releases/download"
mkz() { rm -rf "$T/z"; mkdir -p "$T/z"; printf 'id=%s\nversion=v1\n' "$1" > "$T/z/module.prop"; [ -n "$2" ] && : > "$T/z/$2"; rm -f "$T/web/t.zip"; ( cd "$T/z" && zip -q -X -r "$T/web/t.zip" . ); }
cat > "$T/bin/curl" <<FAKE
#!/bin/sh
out=""; url=""
while [ \$# -gt 0 ]; do case "\$1" in -o) out=\$2; shift ;; -H|--connect-timeout|--max-time) shift ;; -*) ;; *) url=\$1 ;; esac; shift; done
case "\$url" in */releases/latest) echo '{"browser_download_url": "$D/v1.0.0/TeeKa.zip"}' > "\$out" ;; */download/*) cp "$T/web/t.zip" "\$out" ;; *) exit 22 ;; esac
FAKE
printf '#!/bin/sh\nexit 1\n' > "$T/bin/wget"; cp "$T/bin/wget" "$T/bin/busybox"
Z="$A/rkp_mfr_auto/tmp/teeka_takeover.zip"
printf '#!/bin/sh\necho "$1" >> "%s/installed"; [ -f "%s" ] && echo off-first >> "%s/installed"; exit $(cat "%s/rc" 2>/dev/null || echo 0)\n' "$T" "$OFF" "$T" "$T" > "$T/bin/mgr"
chmod +x "$T"/bin/*; export RKP_TEST_MANAGER="$T/bin/mgr"
mkz teeka import_omk.sh; r=$(pf --install-addon fetch)
chk "fetch: keeps the checked zip and installs nothing" '[ "$r" = ADDON_RESULT=ok ] && [ -s "$Z" ] && [ ! -e "$T/installed" ] && [ ! -e "$OFF" ]'
rm -f "$Z"; mkz teeka; r=$(pf --install-addon fetch)
chk "fetch: a TeeKa that cannot take over is not used" '[ "$r" = ADDON_RESULT=notakeover ] && [ ! -e "$Z" ]'
mkz other import_omk.sh; r=$(pf --install-addon fetch)
chk "fetch: another module is not used" '[ "$r" = ADDON_RESULT=badzip ] && [ ! -e "$Z" ]'

# --- the switch
L="$A/rkp_mfr_auto/logs/takeover.log"; R="$A/post-fs-data.d/rkp_takeover.sh"; good
mkz teeka import_omk.sh; pf --install-addon fetch >/dev/null; pf --takeover 999999
chk "switch: OMK goes off first, then TeeKa goes in" 'grep -q off-first "$T/installed" && [ -e "$OFF" ] && grep -qx TAKEOVER=ok "$L" && [ ! -e "$Z" ] && [ ! -e "$R" ]'
rm -f "$OFF" "$T/installed"; echo 1 > "$T/rc"; pf --install-addon fetch >/dev/null; pf --takeover 999999
chk "switch: TeeKa does not go in, OMK is on again" '[ -e "$T/installed" ] && [ ! -e "$OFF" ] && grep -qx TAKEOVER=failed "$L" && [ ! -e "$Z" ] && [ ! -e "$R" ]'
rm -f "$T/installed" "$T/rc"; pf --takeover 999999
chk "switch: without a zip OMK stays on" '[ ! -e "$T/installed" ] && [ ! -e "$OFF" ] && grep -qx TAKEOVER=nothing "$L"'
pf --install-addon fetch >/dev/null; sleep 3 & P=$!; s=$(date +%s); pf --takeover $P; e=$(date +%s)
chk "switch: waits for the running installer to end" '[ $((e - s)) -ge 2 ] && grep -qx TAKEOVER=ok "$L"'
rm -f "$T/installed"; pf --install-addon fetch >/dev/null; pf --takeover 999999
chk "switch: an OMK the user switched off is left alone" '[ -e "$OFF" ] && [ ! -e "$T/installed" ] && grep -qx TAKEOVER=nothing "$L"'
rm -f "$OFF"; mkdir -p "$A/modules/teeka"; echo id=teeka > "$A/modules/teeka/module.prop"; pf --install-addon fetch >/dev/null; pf --takeover 999999
chk "switch: not when TeeKa came by another way" '[ ! -e "$OFF" ] && [ ! -e "$T/installed" ] && [ -e "$A/modules/teeka" ]'
rm -r "$A/modules/teeka"; good; rm "$O/data/keymaster.db"; pf --install-addon fetch >/dev/null; pf --takeover 999999
chk "switch: not when the keys can no longer be read" '[ ! -e "$OFF" ] && [ ! -e "$T/installed" ]'

# --- the phone restarts in the middle: the installer and everything around it is gone at once
good; cp "$T/bin/mgr" "$T/mgr.ok"
printf '#!/bin/sh\nmkdir -p "%s/modules_update/teeka" "%s/modules/teeka"; echo id=teeka > "%s/modules_update/teeka/module.prop"; kill -9 $PPID\n' "$A" "$A" "$A" > "$T/bin/mgr"
pf --install-addon fetch >/dev/null; pf --takeover 999999 2>/dev/null
chk "restart: the way back is ready while TeeKa goes in" '[ -e "$OFF" ] && [ -x "$R" ] && [ -s "$Z" ]'
sh "$R"
chk "restart: OMK is on again, the half TeeKa is gone" '[ ! -e "$OFF" ] && [ ! -e "$R" ] && [ ! -e "$A/modules/teeka" ] && [ ! -e "$A/modules_update/teeka" ] && [ -d "$A/modules/oh_my_keymint" ]'
cp "$T/mgr.ok" "$T/bin/mgr"; cp "$Z" "$T/zip.keep"; pf --takeover resume
chk "restart: the switch is taken up again" '[ -e "$OFF" ] && grep -qx TAKEOVER=ok "$L" && [ ! -e "$Z" ] && [ ! -e "$Z.again" ]'
rm -f "$OFF" "$T/installed"; cp "$T/zip.keep" "$Z"; : > "$Z.again"; pf --takeover resume
chk "restart: but only once" '[ ! -e "$OFF" ] && [ ! -e "$T/installed" ] && [ ! -e "$Z" ] && [ ! -e "$Z.again" ]'
chk "restart: service.sh does it" 'grep -q "teeka_takeover.zip.*--takeover resume" module/service.sh'

# --- the question, cut out of customize.sh with everything around it replaced
sed -n '/^SWITCH_WAIT=15 /,/^if has_module teeka; then$/p' module/customize.sh | sed '$d' | sed "s/^SWITCH_WAIT=15 .*/SWITCH_WAIT=${WAIT:-3}/; s#/proc/#$T/proc/#" > "$T/ask.sh"
chk "ask: every line fits the install screen (44 characters)" '! sed -n "/^SWITCH_WAIT=15 /,/^if has_module teeka; then$/p" module/customize.sh | grep -qE "ui_print \"[^\"]{45,}\""'
ask() {  # ask <key line or ""> <OMK_KEYS> <fetch result> [cmdline of another process]
  rm -rf "$T/proc"; mkdir -p "$T/proc/7"; printf '%s' "$4" > "$T/proc/7/cmdline"
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"; exec sleep 9\n' "$1" > "$T/bin/getevent"; chmod +x "$T/bin/getevent"
  out=$(PATH="$T/bin:$PATH" MODPATH="$M" RKP_TMP="$T" OMK_ORIGINAL="${ORIG:-1}" K="$2" F="$3" TK="$TK" sh -c '
    ui_print() { echo "$1"; }; has_module() { [ -n "$TK" ]; }
    call_script() { case "$2" in --omk-keys) echo "OMK_KEYS=$K" ;; --install-addon) echo "ADDON_RESULT=$F" ;; esac; }
    . "$0"; echo "TAKEOVER=$TAKEOVER"' "$T/ask.sh")
}
asked() { printf '%s\n' "$out" | grep -q 'Switch from OhMyKeymint'; }
res() { printf '%s\n' "$out" | sed -n 's/^TAKEOVER=//p'; }
ask "" ok ok; chk "ask: no key goes ahead" 'asked && [ "$(res)" = 1 ]'
# wall time is measured under sh/bash (date +%s%N); busybox's date has no %N, so there it only checks the countdown
cp "$T/ask.sh" "$T/ask3.sh"; sed -i 's/^SWITCH_WAIT=.*/SWITCH_WAIT=15/' "$T/ask.sh"
s=$(date +%s%N 2>/dev/null); ask "" ok ok; e=$(date +%s%N 2>/dev/null); mv "$T/ask3.sh" "$T/ask.sh"
case "$s$e" in *[!0-9]*|'') ms=skip ;; *) ms=$(( (e - s) / 1000000 )) ;; esac
chk "ask: 7.5 seconds (${ms} ms)" '{ [ "$ms" = skip ] || { [ "$ms" -ge 7300 ] && [ "$ms" -lt 9500 ]; }; } && printf "%s\n" "$out" | grep -q "no key in 7.5 seconds" && [ "$(printf "%s\n" "$out" | grep -cE "^     (7.5|5|2.5) [.]{3}$")" = 3 ]'
ask "EV_KEY KEY_VOLUMEDOWN DOWN" ok ok; chk "ask: Volume DOWN goes ahead" 'asked && [ "$(res)" = 1 ]'
ask "EV_KEY       KEY_VOLUMEUP         DOWN" ok ok; chk "ask: Volume UP keeps OMK" 'asked && [ "$(res)" = 0 ]'
ask "" ok noapi; chk "ask: a failed download changes nothing" 'asked && [ "$(res)" = 0 ] && printf "%s\n" "$out" | grep -q "nothing changed"'
ask "" no ok; chk "ask: not when the app keys cannot come along" '! asked && [ "$(res)" = 0 ]'
ask "" ok ok "sh post-fs-data.sh --self-update install"; chk "ask: not during an update from the WebUI" '! asked && [ "$(res)" = 0 ]'
TK=1; ask "" ok ok; TK=""; chk "ask: not when TeeKa is there" '! asked'
ORIG=0; ask "" ok ok; ORIG=1; chk "ask: not beside another engine" '! asked'
exit $fail
