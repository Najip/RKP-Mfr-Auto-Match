#!/bin/sh
# How a keystore module is named on Home, in the installer and on the module card (post-fs-data.sh ks_display_name):
# upstream as it is, a fork with its owner, and an unmodified Canary build of upstream (version "...-Canary", update
# link to the account that publishes it) credited to upstream's author, not to that account.
cd "$(dirname "$0")/.."
fail=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got='$2' want='$3'"; fail=1; fi; }
# the function alone, as post-fs-data.sh has it
sed -n '/^ks_display_name() {$/,/^}$/p' module/post-fs-data.sh > "$T/f.sh"
[ -s "$T/f.sh" ] || { echo "FAIL ks_display_name not found"; exit 1; }
. "$T/f.sh"
omk() {  # omk <version> <updateJson owner> [author]
  mkdir -p "$T/$2"
  printf 'id=oh_my_keymint\nname=Oh My Keymint\nversion=%s\nauthor=%s\nupdateJson=https://raw.githubusercontent.com/%s/OhMyKeymint/changelog/update.json\n' \
    "$1" "${3:-James Clef}" "$2" > "$T/$2/module.prop"
  ks_display_name OhMyKeymint "$T/$2"
}
check "upstream release: as it is" "$(omk v1.2.0 qwq233)" "Oh My Keymint"
check "Canary build of upstream: upstream's author" "$(omk v1.2.0-Canary Najip)" "Oh My Keymint (James Clef)"
check "a fork: its owner" "$(omk v1.2.0 someone)" "Oh My Keymint (someone)"
check "a fork with its own author: still its owner" "$(omk v1.2.0 other Foo)" "Oh My Keymint (other)"
check "a fork's own Canary with its own author: that author" "$(omk v1.2.0-Canary third Bar)" "Oh My Keymint (Bar)"
# omk_original: the original (and an unmodified Canary build of it) or a fork, by the same module.prop
sed -n '/^omk_original() {$/,/^}$/p' module/post-fs-data.sh > "$T/o.sh"
[ -s "$T/o.sh" ] || { echo "FAIL omk_original not found"; exit 1; }
. "$T/o.sh"
orig() { mkdir -p "$T/o"; printf "id=oh_my_keymint\n$1\n" > "$T/o/module.prop"; omk_original "$T/o" && echo original || echo fork; }
U=https://raw.githubusercontent.com
check "original: its module.prop" "$(orig "name=Oh My Keymint\nversion=v1.2.0\nauthor=James Clef\nupdateJson=$U/qwq233/OhMyKeymint/changelog/update.json")" original
check "original: CRLF" "$(orig "name=Oh My Keymint\r\nauthor=James Clef\r\nupdateJson=$U/qwq233/OhMyKeymint/changelog/update.json\r")" original
check "original: name only" "$(orig "name=Oh My Keymint")" original
check "original: James Clef (qwq233)" "$(orig "name=Oh My Keymint\nauthor=James Clef (qwq233)")" original
check "original: a Canary build published by another account" "$(orig "name=Oh My Keymint\nversion=v1.2.0-Canary\nauthor=James Clef\nupdateJson=$U/Najip/OhMyKeymint/canary/update.json")" original
check "fork: CustomMyKeymint" "$(orig "name=CustomMyKeymint\nversion=v1\nauthor=James Clef,ITxiao6666\nupdateJson=$U/ITxiao6666/CustomMyKeymint/changelog/update.json")" fork
check "fork: CustomMyKeymint, its own Canary" "$(orig "name=CustomMyKeymint\nversion=v1-Canary\nauthor=James Clef,ITxiao6666\nupdateJson=$U/ITxiao6666/CustomMyKeymint/canary/update.json")" fork
check "fork: only the update address differs" "$(orig "name=Oh My Keymint\nversion=v1.2.0\nauthor=James Clef\nupdateJson=$U/someone/OhMyKeymint/changelog/update.json")" fork
check "fork: only the author differs" "$(orig "name=Oh My Keymint\nversion=v1.2.0\nauthor=James Clef & Someone\nupdateJson=$U/qwq233/OhMyKeymint/changelog/update.json")" fork
check "no module.prop: not the original" "$(omk_original "$T/none" && echo original || echo no)" no
teeka() {  # teeka <updateJson owner> [author]
  mkdir -p "$T/tk_$1"
  printf 'id=teeka\nname=TeeKa\nversion=0.9.9\nauthor=%s\nupdateJson=https://raw.githubusercontent.com/%s/TeeKa/changelog/update.json\n' \
    "${2:-Najip Ali Munajat}" "$1" > "$T/tk_$1/module.prop"
  ks_display_name TeeKa "$T/tk_$1"
}
check "TeeKa itself: as it is" "$(teeka Najip)" "TeeKa"
check "a fork of TeeKa: its owner" "$(teeka someone Foo)" "TeeKa (someone)"
[ "$fail" = 0 ] && echo "PASS ks_label" || { echo "SOME FAILED"; exit 1; }
