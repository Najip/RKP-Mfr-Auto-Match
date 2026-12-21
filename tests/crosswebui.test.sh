#!/bin/sh
# Fixture tests for module/crosswebui.sh (opening the companion module's WebUI in the app in front)
cd "$(dirname "$0")/.."
fail=0
T=$(mktemp -d); export OMK_TEST_ADB="$T/adb"; mkdir -p "$T/bin" "$T/adb/modules/rkp_mfr_auto/webroot"
: > "$T/adb/modules/rkp_mfr_auto/webroot/index.html"; printf 'id=rkp_mfr_auto\nversion=v1.0.0\n' > "$T/adb/modules/rkp_mfr_auto/module.prop"
echo '⬆️ Update: v1.1.0 (Release)' > "$T/adb/rkp.note"
# dumpsys answers with $T/focus, am records its arguments
cat > "$T/bin/dumpsys" <<X
#!/bin/sh
[ "\$1" = window ] && cat "$T/focus" 2>/dev/null; true
X
cat > "$T/bin/am" <<X
#!/bin/sh
echo "\$@" > "$T/am.args"; cat "$T/am.out" 2>/dev/null; true
X
chmod +x "$T/bin/"*; export PATH="$T/bin:$PATH"
C=module/crosswebui.sh
check() { case "$2" in *"$3"*) echo "ok   $1";; *) echo "FAIL $1: $2"; fail=1;; esac; }
nocheck() { case "$2" in *"$3"*) echo "FAIL $1: $2"; fail=1;; *) echo "ok   $1";; esac; }
for comp in me.weishu.kernelsu/.ui.webui.WebUIActivity com.rifsxd.ksunext/com.rifsxd.ksunext.ui.webui.WebUIActivity \
  com.sukisu.nova/.ui.webui.WebUIActivity com.resukisu.resukisu/.ui.webui.WebUIActivity me.bmax.apatch/.ui.WebUIActivity \
  com.dergoogler.mmrl.wx/com.dergoogler.mmrl.wx.ui.webui.activity.NewProcessWebUIActivity io.github.a13e300.ksuwebui/.WebUIActivity; do
  echo "  mCurrentFocus=Window{1a2b u0 $comp}" > "$T/focus"
  check "probe host ${comp%%/*}" "$(sh $C probe rkp_mfr_auto "$T/adb/rkp.note" rkp_mfr_auto)" "HOST=$comp"
done
o=$(sh $C probe rkp_mfr_auto "$T/adb/rkp.note" rkp_mfr_auto)
check "probe version" "$o" "VER=v1.0.0"; check "probe open id" "$o" "OPEN=rkp_mfr_auto"; check "probe note" "$o" "NOTE=⬆️ Update: v1.1.0 (Release)"
check "open" "$(sh $C open rkp_mfr_auto RKP)" "OPENED"
a=$(cat "$T/am.args"); check "am component" "$a" "-n io.github.a13e300.ksuwebui/.WebUIActivity"
check "am data" "$a" "-d ksu://webui?id=rkp_mfr_auto"; check "am extras" "$a" "--es id rkp_mfr_auto --es name RKP --es MODULE_ID rkp_mfr_auto --es MOD_ID rkp_mfr_auto"
echo "Error: Activity class does not exist." > "$T/am.out"; check "am error" "$(sh $C open rkp_mfr_auto RKP)" "FAILED"; rm "$T/am.out"
echo "  mCurrentFocus=Window{1a2b u0 com.android.settings/.Settings}" > "$T/focus"
check "not a WebUI app: no host" "$(sh $C probe rkp_mfr_auto "$T/adb/rkp.note" rkp_mfr_auto)" "HOST=
"
check "not a WebUI app: open refused" "$(sh $C open rkp_mfr_auto RKP)" "FAILED no WebUI"
echo "  mCurrentFocus=Window{1a2b u0 me.weishu.kernelsu/.ui.webui.WebUIActivity}" > "$T/focus"
check "bad id refused" "$(sh $C open 'a;b' RKP)" "FAILED bad id"
: > "$T/adb/modules/rkp_mfr_auto/disable"; nocheck "disabled: nothing to open" "$(sh $C probe rkp_mfr_auto "$T/adb/rkp.note" rkp_mfr_auto)" "OPEN="; rm "$T/adb/modules/rkp_mfr_auto/disable"
# the addon while linked to the OMK card: its own folder has webui/, the OMK card has the webroot
mkdir -p "$T/adb/modules/teeka/webroot"; printf 'version=v0.2.0\n' > "$T/adb/modules/teeka/module.prop"; : > "$T/adb/modules/teeka/webroot/index.html"
o=$(sh $C probe teeka "$T/none" teeka); check "linked: open the TeeKa card" "$o" "OPEN=teeka"; check "linked: version" "$o" "VER=v0.2.0"
rm -rf "$T"
[ $fail = 0 ] && echo "crosswebui ok" || { echo "crosswebui FAILED"; exit 1; }
