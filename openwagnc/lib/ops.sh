#!/usr/bin/env bash
# lib/ops.sh — operasi bersama: versi, health, compose, backup/restore, unduh repo,
# pasang berkas, Docker, unit penjaga. Membutuhkan lib/common.sh.
# shellcheck shell=bash

# _ow_retry N DELAY CMD... : ulangi CMD sampai N kali (untuk GitHub yang kena rate limit)
_ow_retry() {
  local n="$1" delay="$2" i=1; shift 2
  while true; do
    if "$@"; then return 0; fi
    if (( i >= n )); then return 1; fi
    sleep "$delay"; i=$(( i + 1 ))
  done
}

_ow_jitter() {
  local j="${OW_JITTER:-0}"
  if [[ "$j" =~ ^[0-9]+$ ]] && (( j > 0 )); then sleep $(( RANDOM % (j + 1) )); fi
  return 0
}

# ow_free_mb: ruang disk kosong (MB) pada folder terdekat yang ada di atas OW_APP (OW_FREE_MB menimpa, untuk uji)
ow_free_mb() {
  if [[ -n "${OW_FREE_MB:-}" ]]; then printf '%s' "$OW_FREE_MB"; return 0; fi
  local d="$OW_APP"
  while [[ ! -d "$d" && "$d" != "/" ]]; do d="$(dirname "$d")"; done
  df -Pm "$d" 2>/dev/null | awk 'NR==2 {print $4}'
}

# ---- Docker Compose pada aplikasi ----
ow_compose() { ( cd "$OW_APP" && docker compose -f "$OW_COMPOSE" "$@" ); }

# ---- Versi ----
ow_installed_version() {
  [[ -d "$OW_APP/.git" ]] || return 0
  git -C "$OW_APP" describe --tags --match 'v[0-9]*' 2>/dev/null || true
}

# Isi berkas `stable`: dari OW_STABLE_FILE bila diset, selain itu dari repo (raw.githubusercontent.com)
# ow_stable_version [quick] : "quick" = satu percobaan, batas 4 detik (untuk status/doctor yang tidak boleh menggantung)
ow_stable_version() {
  local v retry=3 maxt=20
  if [[ "${1:-}" == quick ]]; then retry=0; maxt=4; fi
  if [[ -n "${OW_STABLE_FILE:-}" ]]; then
    v="$(cat "$OW_STABLE_FILE" 2>/dev/null)" || { errp "Berkas stable tidak terbaca: $OW_STABLE_FILE"; return 1; }
  else
    v="$(curl -fsSL --retry "$retry" --retry-delay 2 --max-time "$maxt" "$OW_RAW/$OW_REPO/$OW_BRANCH/stable" 2>/dev/null)" \
      || { errp "Tidak bisa mengambil berkas 'stable' dari $OW_RAW/$OW_REPO/$OW_BRANCH/stable"; return 1; }
  fi
  v="$(printf '%s' "$v" | tr -d '[:space:]')"
  valid_tag "$v" || { errp "Isi berkas 'stable' bukan tag versi yang valid (dapat: '${v:0:40}')"; return 1; }
  printf '%s' "$v"
}

# Tag rilis upstream terbaru (hanya vX.Y.Z; tag SDK diabaikan)
ow_latest_version() {
  local out="" v i
  for i in 1 2 3; do
    if out="$(git ls-remote --tags --refs "$OW_UPSTREAM" 2>/dev/null)" && [[ -n "$out" ]]; then break; fi
    out=""; (( i < 3 )) && sleep "${OW_RETRY_DELAY:-2}"
  done
  [[ -n "$out" ]] || { errp "Tidak bisa menghubungi $OW_UPSTREAM"; return 1; }
  v="$(printf '%s\n' "$out" | awk '{print $2}' | sed 's#^refs/tags/##' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)"
  [[ -n "$v" ]] || { errp "Tidak ada tag rilis di $OW_UPSTREAM"; return 1; }
  printf '%s' "$v"
}

# ow_resolve_target EXPLICIT LATEST_FLAG -> tag target
ow_resolve_target() {
  local ex="${1:-}" latest="${2:-0}"
  if [[ -n "$ex" ]]; then
    [[ "$ex" == v* ]] || ex="v$ex"
    valid_tag "$ex" || { errp "Versi tidak valid: '$1' (contoh: v0.36.0)"; return 1; }
    printf '%s' "$ex"
  elif [[ "$latest" == 1 ]]; then
    ow_latest_version
  else
    ow_stable_version
  fi
}

# ---- Health ----
ow_health_ok() { curl -fs --max-time 5 "$OW_HEALTH_URL" >/dev/null 2>&1; }

# ow_wait_ready TIMEOUT_DETIK : rc 0 bila siap sebelum batas
ow_wait_ready() {
  local timeout="${1:-$OW_READY_TIMEOUT}" start=$SECONDS
  while true; do
    if ow_health_ok; then return 0; fi
    if (( SECONDS - start >= timeout )); then return 1; fi
    sleep "$OW_POLL"
  done
}

# ow_sync_port: ikuti API_PORT di .env aplikasi (URL bawaan ikut berubah, URL kustom tidak ditimpa)
ow_sync_port() {
  local p old="$OW_PORT"
  p="$(env_get "$OW_APP/.env" API_PORT)"
  valid_port "$p" || return 0
  if [[ "$p" == "$old" ]]; then return 0; fi
  if [[ "$OW_HEALTH_URL" == "http://127.0.0.1:${old}/api/health/ready" ]]; then OW_HEALTH_URL="http://127.0.0.1:${p}/api/health/ready"; fi
  if [[ "$OW_API_URL" == "http://127.0.0.1:${old}/api" ]]; then OW_API_URL="http://127.0.0.1:${p}/api"; fi
  OW_PORT="$p"
  export OW_PORT OW_HEALTH_URL OW_API_URL
  return 0
}

ow_api_key() { cat "$OW_APP/data/.api-key" 2>/dev/null || true; }

# ---- Backup (data/ + .env) ----
ow_backup_list() { ls -1 "$OW_BACKUP"/openwa-*.tgz 2>/dev/null | sort -r || true; }

ow_backup_rotate() {
  local keep="${OW_BACKUP_KEEP:-5}" f
  ow_backup_list | tail -n +$(( keep + 1 )) | while IFS= read -r f; do rm -f -- "$f"; done
  return 0
}

# ow_backup_create -> cetak path arsip
ow_backup_create() {
  [[ -d "$OW_APP/data" ]] || { errp "Folder data tidak ada: $OW_APP/data"; return 1; }
  [[ -f "$OW_APP/.env" ]] || { errp "Berkas .env tidak ada: $OW_APP/.env"; return 1; }
  local ver stamp f n=0
  ver="$(ow_installed_version)"; ver="${ver:-unknown}"
  ( umask 077; mkdir -p "$OW_BACKUP" ) || return 1
  chmod 700 "$OW_BACKUP" 2>/dev/null || true
  stamp="$(date +%Y%m%d-%H%M%S-%3N)"
  f="$OW_BACKUP/openwa-${stamp}-${ver}.tgz"
  while [[ -e "$f" ]]; do n=$(( n + 1 )); f="$OW_BACKUP/openwa-${stamp}${n}-${ver}.tgz"; done
  if ! ( umask 077; tar czf "$f" -C "$OW_APP" data .env ) 2>/dev/null; then
    rm -f "$f"; errp "Gagal membuat arsip backup"; return 1
  fi
  chmod 600 "$f"
  ow_backup_rotate
  printf '%s\n' "$f"
}

# ow_backup_valid FILE : arsip terbaca, hanya berisi data/ dan .env, tanpa jalur berbahaya
ow_backup_valid() {
  local f="${1:-}" list
  [[ -f "$f" ]] || return 1
  list="$(tar tzf "$f" 2>/dev/null)" || return 1
  [[ -n "$list" ]] || return 1
  printf '%s\n' "$list" | grep -qE '^data(/|$)' || return 1
  printf '%s\n' "$list" | grep -qxE '(\./)?\.env' || return 1
  if printf '%s\n' "$list" | grep -qvE '^(\./)?(data(/.*)?|\.env)$'; then return 1; fi
  if printf '%s\n' "$list" | grep -qE '(^|/)\.\.(/|$)'; then return 1; fi
  return 0
}

# ow_backup_restore FILE [TS] : data lama dipindah ke data.sebelum-restore-<ts>, .env lama disalin
ow_backup_restore() {
  local f="${1:-}" ts="${2:-}"
  ow_backup_valid "$f" || { errp "Arsip backup tidak valid: $f"; return 1; }
  [[ -n "$ts" ]] || ts="$(date +%Y%m%d-%H%M%S)"
  if [[ -d "$OW_APP/data" ]]; then mv "$OW_APP/data" "$OW_APP/data.sebelum-restore-$ts" || return 1; fi
  if [[ -f "$OW_APP/.env" ]]; then cp -p "$OW_APP/.env" "$OW_APP/.env.sebelum-restore-$ts" || return 1; fi
  tar xzf "$f" -C "$OW_APP" --no-same-owner || return 1
}

# ---- Unduh repo & pasang berkas ----
# ow_fetch_repo DESTDIR -> cetak path folder sumber (berisi lib/ dan bin/)
ow_fetch_repo() {
  local dest="$1" url tgz top
  url="${OW_TARBALL_URL:-https://codeload.github.com/$OW_REPO/tar.gz/refs/heads/$OW_BRANCH}"
  mkdir -p "$dest" || return 1
  tgz="$dest/repo.tar.gz"
  _ow_jitter
  _ow_retry 5 3 curl -fsSL --max-time 120 -o "$tgz" "$url" 2>/dev/null \
    || { errp "Gagal mengunduh repo dari $url"; return 1; }
  tar xzf "$tgz" -C "$dest" --no-same-owner 2>/dev/null || { errp "Arsip repo rusak (bukan tar.gz yang valid)"; return 1; }
  rm -f "$tgz"
  top="$(find "$dest" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  [[ -n "$top" && -f "$top/lib/common.sh" && -f "$top/bin/openwa" ]] \
    || { errp "Isi repo tidak lengkap (lib/common.sh atau bin/openwa tidak ada)"; return 1; }
  printf '%s\n' "$top"
}

# ow_install_files SRC : pasang lib/bin dari folder sumber
ow_install_files() {
  local src="$1" f
  [[ -f "$src/lib/common.sh" && -f "$src/bin/openwa" ]] || { errp "Folder sumber tidak lengkap: $src"; return 1; }
  mkdir -p "$OW_LIB" "$OW_BIN" || return 1
  for f in "$src"/lib/*.sh; do install -m 644 "$f" "$OW_LIB/$(basename "$f")" || return 1; done
  if [[ -f "$src/VERSION" ]]; then install -m 644 "$src/VERSION" "$OW_LIB/VERSION" || return 1; fi
  install -m 755 "$src/bin/openwa" "$OW_BIN/openwa" || return 1
  if [[ -f "$src/bin/updateopenwa" ]]; then install -m 755 "$src/bin/updateopenwa" "$OW_BIN/updateopenwa" || return 1; fi
  conf_set REPO "$OW_REPO"
  conf_set BRANCH "$OW_BRANCH"
}

# ---- Docker (repo apt resmi) ----
ow_install_docker() {
  local distro codename arch url
  # shellcheck disable=SC1090
  distro="$( . "$OW_OS_RELEASE" 2>/dev/null; printf '%s' "${ID:-}" )"
  # shellcheck disable=SC1090
  codename="$( . "$OW_OS_RELEASE" 2>/dev/null; printf '%s' "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}" )"
  case "$distro" in debian|ubuntu) ;; *) errp "OS tidak didukung untuk pemasangan Docker otomatis: '${distro:-?}' (butuh Debian atau Ubuntu)"; return 1 ;; esac
  [[ -n "$codename" ]] || { errp "Codename rilis OS tidak terbaca dari $OW_OS_RELEASE"; return 1; }
  arch="$(dpkg --print-architecture 2>/dev/null || true)"
  if [[ -z "$arch" ]]; then case "$(uname -m)" in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; *) arch="$(uname -m)" ;; esac; fi
  url="${OW_DOCKER_GPG_URL:-https://download.docker.com/linux/$distro/gpg}"

  mkdir -p "$OW_KEYRING_DIR" "$OW_APT_DIR" || return 1
  chmod 0755 "$OW_KEYRING_DIR" 2>/dev/null || true
  _ow_retry 3 3 curl -fsSL --max-time 60 -o "$OW_KEYRING_DIR/docker.asc" "$url" 2>/dev/null \
    || { errp "Gagal mengunduh kunci GPG Docker dari $url"; return 1; }
  chmod a+r "$OW_KEYRING_DIR/docker.asc"
  printf 'deb [arch=%s signed-by=%s/docker.asc] https://download.docker.com/linux/%s %s stable\n' \
    "$arch" "$OW_KEYRING_DIR" "$distro" "$codename" >"$OW_APT_DIR/docker.list"

  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq || return 1
  apt-get install -y -qq -o Dpkg::Options::=--force-confold \
    docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || return 1
  systemctl enable --now docker
}

# ---- Penjaga (timer systemd) ----
ow_write_guard_units() {
  mkdir -p "$OW_SYSTEMD" || return 1
  cat >"$OW_SYSTEMD/openwa-guard.service" <<UNIT
[Unit]
Description=OpenWA guard (cek kesehatan, restart bila macet)
After=docker.service

[Service]
Type=oneshot
ExecStart=$OW_BIN/openwa guard
UNIT
  cat >"$OW_SYSTEMD/openwa-guard.timer" <<UNIT
[Unit]
Description=Jalankan OpenWA guard tiap 2 menit

[Timer]
OnBootSec=2min
OnUnitActiveSec=2min
Unit=openwa-guard.service

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload || return 1
  systemctl enable --now openwa-guard.timer
}

# ---- URL akses ----
# ow_url_list: satu http://IP:PORT per alamat IPv4 non-loopback (OW_IPS untuk uji)
ow_url_list() {
  local ips ip
  if [[ -n "${OW_IPS:-}" ]]; then
    ips="$OW_IPS"
  else
    ips="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | tr '\n' ' ')"
    [[ -n "${ips// /}" ]] || ips="$(hostname -I 2>/dev/null || true)"
  fi
  for ip in $ips; do
    [[ "$ip" == 127.* ]] && continue
    printf 'http://%s:%s\n' "$ip" "$OW_PORT"
  done
  return 0
}
