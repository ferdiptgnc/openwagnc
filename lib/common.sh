#!/usr/bin/env bash
# lib/common.sh — dimuat dengan `source`, tidak dijalankan langsung.
# Isi: default OW_*, log (rahasia disensor), pesan berlabel, helper .env/conf,
# validator, kunci proses. Tidak memanggil `set -e`; skrip pemanggil yang mengatur.
# shellcheck shell=bash

_ow_self_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -r "$_ow_self_dir/VERSION" ]]; then
  OW_VERSION="$(tr -d '[:space:]' <"$_ow_self_dir/VERSION")"
elif [[ -r "$_ow_self_dir/../VERSION" ]]; then
  OW_VERSION="$(tr -d '[:space:]' <"$_ow_self_dir/../VERSION")"
else
  OW_VERSION="1.0.1"
fi

# ---- Default (semua bisa di-override lewat environment; uji memakainya) ----
: "${OW_REPO:=ferdiptgnc/openwagnc}"
: "${OW_BRANCH:=main}"
: "${OW_APP:=/opt/OpenWA}"
: "${OW_ETC:=/etc/openwa}"
: "${OW_CONF:=$OW_ETC/openwa.conf}"
: "${OW_VAR:=/var/lib/openwa}"
: "${OW_BACKUP:=/var/backups/openwa}"
: "${OW_BACKUP_KEEP:=5}"
: "${OW_LOG:=/var/log/openwa.log}"
: "${OW_LIB:=/usr/local/lib/openwa}"
: "${OW_BIN:=/usr/local/bin}"
: "${OW_SYSTEMD:=/etc/systemd/system}"
: "${OW_UPSTREAM:=https://github.com/rmyndharis/OpenWA}"
: "${OW_RAW:=https://raw.githubusercontent.com}"
: "${OW_COMPOSE:=docker-compose.dev.yml}"
: "${OW_CONTAINER:=openwa-api}"
: "${OW_PORT:=2785}"
: "${OW_BIND:=0.0.0.0}"
: "${OW_TZ:=Asia/Jakarta}"
: "${OW_HEALTH_URL:=http://127.0.0.1:${OW_PORT}/api/health/ready}"
: "${OW_API_URL:=http://127.0.0.1:${OW_PORT}/api}"
: "${OW_OS_RELEASE:=/etc/os-release}"
: "${OW_MEMINFO:=/proc/meminfo}"
: "${OW_KEYRING_DIR:=/etc/apt/keyrings}"
: "${OW_APT_DIR:=/etc/apt/sources.list.d}"
: "${OW_READY_TIMEOUT:=180}"
: "${OW_POLL:=2}"
: "${OW_JITTER:=0}"
export OW_VERSION OW_REPO OW_BRANCH OW_APP OW_ETC OW_CONF OW_VAR OW_BACKUP OW_BACKUP_KEEP \
  OW_LOG OW_LIB OW_BIN OW_SYSTEMD OW_UPSTREAM OW_RAW OW_COMPOSE OW_CONTAINER OW_PORT OW_BIND \
  OW_TZ OW_HEALTH_URL OW_API_URL OW_OS_RELEASE OW_MEMINFO OW_KEYRING_DIR OW_APT_DIR \
  OW_READY_TIMEOUT OW_POLL OW_JITTER

# ---- Warna: hanya bila stdout terminal ----
# shellcheck disable=SC2034  # C_CYN, C_BLD dipakai lib/progress.sh
if [[ -t 1 && -z "${NO_COLOR:-}" && "${OW_NO_COLOR:-0}" != 1 && "${OW_NO_PROGRESS:-0}" != 1 ]]; then
  C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_CYN=$'\e[36m'; C_DIM=$'\e[2m'; C_BLD=$'\e[1m'; C_RST=$'\e[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_CYN=''; C_DIM=''; C_BLD=''; C_RST=''
fi

# ---- Sensor rahasia: stdin -> stdout ----
ow_redact() {
  sed -u -E \
    -e 's/owa_k[0-9]+_[A-Za-z0-9_-]+/owa_k***/g' \
    -e 's/(([A-Za-z0-9_]*)(KEY|TOKEN|SECRET|PASSWORD)=)[^[:space:]]+/\1***/gI'
}

# ow_mask_key KEY -> awalan "owa_kN_" + … + 2 karakter akhir ("-" bila kosong).
# Bentuk ini tidak ikut disensor lagi oleh ow_redact (setelah "_" tidak ada karakter key).
ow_mask_key() {
  local k="${1:-}"
  if [[ -z "$k" ]]; then printf -- '-'; return 0; fi
  if (( ${#k} <= 12 )); then printf '%s…' "${k:0:3}"; return 0; fi
  if [[ "$k" =~ ^(owa_k[0-9]+_) ]]; then
    printf '%s…%s' "${BASH_REMATCH[1]}" "${k: -2}"
  else
    printf '%s…%s' "${k:0:3}" "${k: -2}"
  fi
}

# ---- Log (chmod 600, rahasia disensor); OW_NO_LOG=1 mematikan ----
ow_log() {
  [[ "${OW_NO_LOG:-0}" == 1 ]] && return 0
  local d; d="$(dirname "$OW_LOG")"
  { [[ -d "$d" ]] || mkdir -p "$d"; } 2>/dev/null || return 0
  if [[ ! -e "$OW_LOG" ]]; then ( umask 077; : >"$OW_LOG" ) 2>/dev/null || return 0; fi
  printf '[%s] %s\n' "$(date '+%F %T')" "$*" | ow_redact >>"$OW_LOG" 2>/dev/null || true
}

_ow_clean() { printf '%s' "$*" | ow_redact; }
say()   { local m; m="$(_ow_clean "$*")"; printf '%s\n' "$m"; ow_log "$m"; }
okp()   { local m; m="$(_ow_clean "$*")"; printf '%s[ OK ]%s %s\n' "$C_GRN" "$C_RST" "$m"; ow_log "OK: $m"; }
skipp() { local m; m="$(_ow_clean "$*")"; printf '%s[LEWAT]%s %s\n' "$C_YEL" "$C_RST" "$m"; ow_log "LEWAT: $m"; }
warnp() { local m; m="$(_ow_clean "$*")"; printf '%s[WARN]%s %s\n' "$C_YEL" "$C_RST" "$m" >&2; ow_log "WARN: $m"; }
errp()  { local m; m="$(_ow_clean "$*")"; printf '%s[GAGAL]%s %s\n' "$C_RED" "$C_RST" "$m" >&2; ow_log "GAGAL: $m"; }
die()   { errp "$*"; exit 1; }

# ---- Konfigurasi: berkas KEY=VALUE ----
# env_get FILE KEY -> nilai (kosong bila tidak ada)
env_get() {
  local f="$1" k="$2" v
  [[ -r "$f" ]] || return 0
  v="$(grep -m1 "^${k}=" "$f" 2>/dev/null || true)"
  [[ -n "$v" ]] || return 0
  v="${v#*=}"
  v="${v%$'\r'}"
  if [[ "$v" == \"*\" || "$v" == \'*\' ]] && (( ${#v} >= 2 )); then v="${v:1:${#v}-2}"; fi
  printf '%s' "$v"
}

# env_set FILE KEY VALUE -> ganti baris KEY= atau tambahkan; berkas dibuat chmod 600
env_set() {
  local f="$1" k="$2" v="$3" tmp
  mkdir -p "$(dirname "$f")" || return 1
  [[ -e "$f" ]] || ( umask 077; : >"$f" ) || return 1
  tmp="$(mktemp "${f}.XXXXXX")" || return 1
  if EK="$k" EV="$v" awk '
      BEGIN { k = ENVIRON["EK"]; v = ENVIRON["EV"]; done = 0 }
      index($0, k "=") == 1 { if (!done) { print k "=" v; done = 1 } ; next }
      { print }
      END { if (!done) print k "=" v }' "$f" >"$tmp"; then
    chmod 600 "$tmp" && mv -f "$tmp" "$f"
  else
    rm -f "$tmp"; return 1
  fi
}

conf_get() { local v; v="$(env_get "$OW_CONF" "$1")"; printf '%s' "${v:-${2:-}}"; }
conf_set() { env_set "$OW_CONF" "$1" "$2"; }

# ---- Validator ----
valid_port() { [[ "${1:-}" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 )); }
valid_tag()  { [[ "${1:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; }
valid_tz()   { [[ "${1:-}" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$ ]]; }

fmt_dur() { local s="${1:-0}"; printf '%02d:%02d' $(( s / 60 )) $(( s % 60 )); }

# ---- Hak akses & kunci proses ----
ow_need_root() {
  [[ "${OW_NO_ROOT_CHECK:-0}" == 1 ]] && return 0
  local e="${OW_EUID:-$EUID}"
  (( e == 0 )) || die "Harus dijalankan sebagai root (gunakan sudo atau login sebagai root)."
}

# ow_lock: kunci eksklusif non-blocking di fd 9, dilepas saat proses selesai
ow_lock() {
  mkdir -p "$OW_VAR" 2>/dev/null || true
  exec 9>"$OW_VAR/openwa.lock" || die "Tidak bisa membuat berkas kunci di $OW_VAR"
  flock -n 9 || die "Proses lain sedang berjalan (update/backup/restart). Coba lagi sebentar lagi."
}
