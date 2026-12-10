#!/usr/bin/env bash
# Penjalan uji: bash uji/run.sh [pola-nama-berkas] [pola-nama-fungsi]
# Setiap fungsi t_* di test_*.sh dijalankan di subshell sendiri dengan sandbox sendiri.
set -u
UJI_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$UJI_DIR")
export UJI_DIR REPO

pass=0; fail=0; failed=()
tmp=$(mktemp -d /tmp/ow-uji-run.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

for f in "$UJI_DIR"/test_*.sh; do
  [[ -e "$f" ]] || continue
  if [[ -n "${1:-}" && "$f" != *"$1"* ]]; then continue; fi
  mapfile -t fns < <(grep -oE '^t_[A-Za-z0-9_]+' "$f")
  for fn in "${fns[@]}"; do
    if [[ -n "${2:-}" && "$fn" != *"$2"* ]]; then continue; fi
    out="$tmp/out"
    # shellcheck disable=SC1090  # berkas uji dimuat dinamis
    if ( set -u; . "$UJI_DIR/lib.sh"; . "$f"; "$fn" ) >"$out" 2>&1; then
      pass=$((pass+1))
      printf '  ok   %s::%s\n' "$(basename "$f" .sh)" "$fn"
    else
      fail=$((fail+1)); failed+=("$(basename "$f" .sh)::$fn")
      printf '  GAGAL %s::%s\n' "$(basename "$f" .sh)" "$fn"
      tail -n 12 "$out" | sed 's/^/        | /'
    fi
  done
done

printf '\n%d lulus, %d gagal\n' "$pass" "$fail"
if (( fail > 0 )); then printf 'Gagal: %s\n' "${failed[*]}"; exit 1; fi
exit 0
