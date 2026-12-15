#!/usr/bin/env bash
# Regression test: values from --key=value overrides, prompts and defaults must be stored as
# literal text, never run as shell code, and helper variable names must be plain identifiers.
# Runs without root and changes nothing on the system: it only loads the get_val/get_yn helpers.
set -u
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
fail=0
payloads=('$(touch "$CANARY")' '`touch "$CANARY"`' '"; touch "$CANARY"; "' "a b'c\"d" '\"; touch "$CANARY"; #')

for script in install-magento2.sh install-existing.sh install-openmage.sh restore.sh services.sh; do
  helpers="$(sed -n '/^get_val() {/,/^}/p;/^get_yn() {/,/^}/p' "$script")"
  if grep -q 'eval ' <<<"$helpers"; then echo "FAIL $script: helpers still use eval"; fail=1; fi
  for p in "${payloads[@]}"; do
    out="$(CANARY="$work/ran" bash -c '
      declare -A OVERRIDES; NON_INTERACTIVE=true; eval "$1"
      OVERRIDES[value]="$2"; get_val value "" "v" secret >/dev/null
      get_val dflt "$2" "d" >/dev/null
      printf "%s\n%s" "$value" "$dflt"' _ "$helpers" "$p")"
    if [ "$out" != "$p"$'\n'"$p" ]; then echo "FAIL $script: value changed: $p"; fail=1; fi
    if [ -e "$work/ran" ]; then echo "FAIL $script: payload executed: $p"; fail=1; rm -f -- "$work/ran"; fi
  done
  if bash -c 'declare -A OVERRIDES; NON_INTERACTIVE=true; eval "$1"; get_val "x;true" a b' _ "$helpers" >/dev/null 2>&1; then
    echo "FAIL $script: accepted an invalid variable name"; fail=1
  fi
done

[ "$fail" = 0 ] && echo "PASS: overrides, defaults and names are handled safely in all scripts"
exit "$fail"
