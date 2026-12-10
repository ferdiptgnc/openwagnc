#!/usr/bin/env bash
# openwagnc — pasang OpenWA (WhatsApp API gateway) + perintah kelola, satu perintah:
#
#   curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo bash
#
# Tanpa dialog, aman dijalankan ulang (idempoten), mengenali OpenWA yang sudah ada tanpa menyentuh datanya.
# Semua proses panjang menampilkan progress bar / status tahap. Lihat --help.
# Semua logika ada di dalam fungsi; baris terakhir `main "$@"` (aman untuk `curl | bash`).
set -uo pipefail

OW_BOOT_REPO_DEFAULT="ferdiptgnc/openwagnc"

usage() {
  cat <<'USAGE'
openwagnc installer — memasang OpenWA + perintah `openwa` dan `updateopenwa`

Pemakaian:
  curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo bash
  curl -fsSL .../install.sh | sudo bash -s -- --check        # lihat rencana tanpa mengubah apa pun

Opsi:
  --check            tampilkan rencana 10 tahap (mana yang dijalankan / dilewati); tidak mengubah apa pun
  --source DIR       pakai folder repo lokal (tanpa mengunduh)
  --repo OWNER/REPO  repo openwagnc (bawaan: ferdiptgnc/openwagnc)
  --branch NAMA      cabang repo (bawaan: main)
  --force            lewati pemeriksaan RAM/disk/OS (sama dengan OW_FORCE=1)
  --version          tampilkan versi installer
  --help             bantuan ini

Variabel lingkungan (semua opsional):
  OW_VERSION_PIN=vX.Y.Z   paksa versi OpenWA (mengalahkan berkas `stable` di repo)
  OW_PORT=2785            port API OpenWA
  OW_BIND=0.0.0.0         alamat bind (127.0.0.1 = hanya lokal)
  OW_TZ=Asia/Jakarta      zona waktu
  OW_JITTER=0             jeda acak 0..N detik sebelum mengunduh (meratakan beban saat banyak CT)
  OW_NO_PROGRESS=1        tampilan polos (tanpa bar), cocok untuk log/otomasi
  OW_FORCE=1              lewati pemeriksaan sumber daya
USAGE
}

_boot_die() { printf '[GAGAL] %s\n' "$*" >&2; exit 1; }

# Mode curl|bash: unduh repo ke folder sementara lalu jalankan ulang install.sh dari sana.
bootstrap() {
  local repo="${OW_REPO:-$OW_BOOT_REPO_DEFAULT}" branch="${OW_BRANCH:-main}" url tmp top j a prev=""
  for a in "$@"; do
    case "$prev" in --repo) repo="$a" ;; --branch) branch="$a" ;; esac
    prev="$a"
  done
  if [[ "${OW_NO_ROOT_CHECK:-0}" != 1 && "${EUID:-$(id -u)}" -ne 0 ]]; then
    _boot_die "Harus dijalankan sebagai root. Contoh: curl -fsSL https://raw.githubusercontent.com/$repo/$branch/install.sh | sudo bash"
  fi
  command -v tar >/dev/null 2>&1 || _boot_die "Perintah 'tar' tidak ditemukan. Pasang dulu: apt-get install -y tar"
  url="${OW_TARBALL_URL:-https://codeload.github.com/$repo/tar.gz/refs/heads/$branch}"
  j="${OW_JITTER:-0}"
  if [[ "$j" =~ ^[0-9]+$ ]] && (( j > 0 )); then sleep $(( RANDOM % (j + 1) )); fi
  tmp="$(mktemp -d /tmp/openwagnc.XXXXXX)" || _boot_die "Tidak bisa membuat folder sementara di /tmp"
  printf 'Mengunduh installer OpenWA GNC (%s, cabang %s)...\n' "$repo" "$branch"
  curl -fsSL --retry 5 --retry-delay 3 --retry-connrefused --max-time 120 -o "$tmp/repo.tar.gz" "$url" \
    || { rm -rf "$tmp"; _boot_die "Gagal mengunduh repo dari $url (cek koneksi internet / nama repo). Gagal mengunduh installer."; }
  tar xzf "$tmp/repo.tar.gz" -C "$tmp" --no-same-owner 2>/dev/null \
    || { rm -rf "$tmp"; _boot_die "Arsip repo rusak (bukan tar.gz yang valid)"; }
  rm -f "$tmp/repo.tar.gz"
  top="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  [[ -n "$top" && -f "$top/lib/common.sh" && -f "$top/install.sh" ]] \
    || { rm -rf "$tmp"; _boot_die "Isi repo tidak lengkap (lib/common.sh atau install.sh tidak ada)"; }
  printf 'Unduhan selesai. Memulai instalasi...\n'
  exec bash "$top/install.sh" --source "$top" --cleanup "$tmp" "$@"
}

# ---------------------------------------------------------------- tahap-tahap
STAGE_NAMES=("Pemeriksaan sistem" "Paket dasar" "Docker" "Program openwagnc" "Kode OpenWA"
             "Konfigurasi .env" "Membangun image OpenWA" "Menjalankan OpenWA" "Penjaga otomatis" "Ringkasan")
STAGE_WEIGHTS="3 10 20 2 10 2 40 10 2 1"
nest_hint() {
  printf 'Bila ini CT Proxmox: aktifkan Options > Features > Nesting dan keyctl, restart CT, jalankan installer lagi. Cek juga: docker logs %s --tail 50' "$OW_CONTAINER"
}

# skip_* : cetak alasan bila tahap bisa dilewati (hanya membaca, tidak mengubah apa pun)
skip_packages() {
  local c
  for c in curl git jq tar flock; do command -v "$c" >/dev/null 2>&1 || return 0; done
  printf 'curl, git, jq, tar, flock sudah ada'
}
skip_docker() {
  if docker compose version >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    printf 'Docker + Compose sudah terpasang dan aktif'
  fi
}
skip_code() {
  if [[ -d "$OW_APP/.git" && -f "$OW_APP/$OW_COMPOSE" ]]; then
    printf 'OpenWA sudah ada di %s (versi %s); tidak diubah' "$OW_APP" "$(ow_installed_version)"
  fi
}
skip_env() { if [[ -f "$OW_APP/.env" ]]; then printf '.env sudah ada; tidak diubah'; fi; }
skip_build() {
  if docker inspect --type container "$OW_CONTAINER" >/dev/null 2>&1; then
    printf 'image OpenWA sudah dibangun (container %s sudah ada)' "$OW_CONTAINER"
  fi
}
skip_start() { if ow_health_ok; then printf 'OpenWA sudah berjalan dan sehat; tidak di-restart'; fi; }

stage_skip_reason() {  # stage_skip_reason N
  case "$1" in
    2) skip_packages ;; 3) skip_docker ;; 5) skip_code ;; 6) skip_env ;; 7) skip_build ;; 8) skip_start ;;
    *) : ;;
  esac
}

# ---- tahap 1: pemeriksaan sistem. Mengisi PROBLEMS/WARNINGS/INFO_LINE dan TARGET_VERSION ----
PROBLEMS=(); WARNINGS=(); INFO_LINE=""; TARGET_VERSION=""
_mem_mb()  { awk '/^MemTotal:/ {printf "%d", $2/1024}' "$OW_MEMINFO" 2>/dev/null; }
_free_mb() { ow_free_mb; }
_problem() { if [[ "${OW_FORCE:-0}" == 1 ]]; then WARNINGS+=("$1 (dilewati karena OW_FORCE=1)"); else PROBLEMS+=("$1"); fi; }

preflight() {
  PROBLEMS=(); WARNINGS=(); INFO_LINE=""; TARGET_VERSION=""
  local os_id os_ver os_pretty arch mem free pin
  # opsi
  valid_port "$OW_PORT" || PROBLEMS+=("OW_PORT tidak valid: '$OW_PORT' (harus 1-65535)")
  valid_tz "$OW_TZ" || PROBLEMS+=("OW_TZ tidak valid: '$OW_TZ' (contoh: Asia/Jakarta)")
  [[ "$OW_BIND" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || PROBLEMS+=("OW_BIND tidak valid: '$OW_BIND' (alamat IPv4, mis. 0.0.0.0 atau 127.0.0.1)")
  pin="${OW_VERSION_PIN:-}"
  if [[ -n "$pin" ]]; then
    [[ "$pin" == v* ]] || pin="v$pin"
    valid_tag "$pin" || PROBLEMS+=("OW_VERSION_PIN tidak valid: '${OW_VERSION_PIN}' (contoh: v0.36.0)")
  fi
  # OS & arsitektur
  # shellcheck disable=SC1090
  os_id="$( . "$OW_OS_RELEASE" 2>/dev/null; printf '%s' "${ID:-}" )"
  # shellcheck disable=SC1090
  os_ver="$( . "$OW_OS_RELEASE" 2>/dev/null; printf '%s' "${VERSION_ID:-0}" )"
  # shellcheck disable=SC1090
  os_pretty="$( . "$OW_OS_RELEASE" 2>/dev/null; printf '%s' "${PRETTY_NAME:-$os_id $os_ver}" )"
  case "$os_id" in
    debian) (( ${os_ver%%.*} >= 12 )) || _problem "Debian $os_ver terlalu lama (butuh Debian 12 atau lebih baru)" ;;
    ubuntu) (( ${os_ver%%.*} >= 22 )) || _problem "Ubuntu $os_ver terlalu lama (butuh Ubuntu 22.04 atau lebih baru)" ;;
    *) _problem "OS '${os_id:-tidak diketahui}' belum didukung (butuh Debian atau Ubuntu)" ;;
  esac
  arch="$(uname -m)"
  case "$arch" in x86_64|aarch64) ;; *) _problem "Arsitektur $arch belum didukung (butuh x86_64 atau aarch64)" ;; esac
  # sumber daya
  mem="$(_mem_mb)"; mem="${mem:-0}"
  (( mem >= 1800 )) || _problem "RAM hanya ${mem} MB (minimal 2 GB; OpenWA menjalankan Chromium)"
  free="$(_free_mb)"; free="${free:-0}"
  # instalasi baru butuh ±8 GB (Docker + build image); CT yang sudah punya Docker aktif dan image
  # OpenWA (adopsi) tidak membangun apa pun, jadi cukup ruang untuk berkas kecil dan backup
  local need_disk=8000
  if [[ -n "$(skip_docker)" && -n "$(skip_build)" ]]; then need_disk=1000; fi
  (( free >= need_disk )) || _problem "Ruang disk kosong hanya ${free} MB (minimal ${need_disk} MB) di $(dirname "$OW_APP")"
  [[ -d "${OW_SYSTEMD_RUNDIR:-/run/systemd/system}" ]] || _problem "systemd tidak aktif (dibutuhkan untuk penjaga otomatis)"
  if [[ "${OW_SKIP_NET_CHECK:-0}" != 1 ]]; then
    getent hosts github.com >/dev/null 2>&1 || PROBLEMS+=("Tidak bisa menjangkau github.com (cek DNS/internet)")
  fi
  # folder aplikasi: harus kosong/tidak ada, atau instalasi OpenWA yang sudah ada
  if [[ -e "$OW_APP" ]]; then
    if [[ -d "$OW_APP/.git" && -f "$OW_APP/$OW_COMPOSE" ]]; then :
    elif [[ -d "$OW_APP" && -z "$(ls -A "$OW_APP" 2>/dev/null)" ]]; then :
    else PROBLEMS+=("$OW_APP sudah ada tetapi bukan instalasi OpenWA (tidak ada .git dan $OW_COMPOSE). Tidak akan disentuh.")
    fi
  fi
  # versi target (hanya bila OpenWA akan diunduh)
  if [[ -z "$(skip_code)" ]]; then
    if [[ -n "$pin" ]] && valid_tag "$pin"; then
      TARGET_VERSION="$pin"
    elif [[ -z "$pin" ]]; then
      TARGET_VERSION="$(ow_stable_version)" || PROBLEMS+=("Tidak bisa menentukan versi OpenWA dari berkas 'stable' di repo (lihat pesan di atas)")
    fi
  fi
  INFO_LINE="$os_pretty · RAM ${mem} MB · disk bebas ${free} MB${TARGET_VERSION:+ · OpenWA $TARGET_VERSION}"
}

report_preflight_failure() {
  local p
  for p in "${PROBLEMS[@]}"; do errp " - $p"; done
}

# ---- tahap 5 ----
_clone_openwa() {
  local tag="$1"
  _ow_retry 3 5 git clone --quiet "$OW_UPSTREAM" "$OW_APP" || return 1
  git -C "$OW_APP" checkout -q "$tag"
}

# ---- tahap 10 ----
print_summary() {
  local key urls u ver
  ver="$(ow_installed_version)"; key="$(ow_api_key)"; urls="$(ow_url_list)"
  say ""
  say "OpenWA siap dipakai."
  if [[ -n "$urls" ]]; then
    while IFS= read -r u; do say "  Alamat   : $u   (buka dari komputer lain di jaringan yang sama)"; done <<<"$urls"
  else
    say "  Alamat   : http://IP-CT:$OW_PORT"
  fi
  say "  Versi    : ${ver:-?}"
  say "  API key  : $(ow_mask_key "$key")   (tampilkan penuh: openwa key)"
  say "  Log      : $OW_LOG"
  say ""
  say "Perintah harian:"
  say "  openwa status      cek kondisi      | openwa restart   mulai ulang"
  say "  openwa logs        lihat log        | openwa backup    cadangkan data"
  say "  updateopenwa       perbarui OpenWA (otomatis backup + rollback bila gagal)"
  say "  openwa help        daftar lengkap"
  say ""
}

write_info_file() {
  mkdir -p "$OW_ETC" || return 0
  {
    printf 'Dipasang oleh openwagnc %s pada %s\n' "$OW_VERSION" "$(date '+%F %T')"
    printf 'Versi OpenWA : %s\n' "$(ow_installed_version)"
    printf 'Aplikasi     : %s\n' "$OW_APP"
    printf 'Port         : %s\n' "$OW_PORT"
    printf 'Log          : %s\n' "$OW_LOG"
    printf 'Backup       : %s\n' "$OW_BACKUP"
    printf '(API key tidak disimpan di sini; tampilkan dengan: openwa key)\n'
  } >"$OW_ETC/INSTALL-INFO.txt"
  chmod 600 "$OW_ETC/INSTALL-INFO.txt"
}

# ---------------------------------------------------------------- mode --check
run_check() {
  local i reason failed=0
  say "openwagnc $OW_VERSION — rencana instalasi (--check: tidak ada yang diubah)"
  preflight
  say "[1/10] ${STAGE_NAMES[0]} — $INFO_LINE"
  local w; for w in "${WARNINGS[@]}"; do warnp "$w"; done
  if (( ${#PROBLEMS[@]} > 0 )); then failed=1; report_preflight_failure; fi
  for i in 2 3 4 5 6 7 8 9 10; do
    reason="$(stage_skip_reason "$i")"
    if [[ -n "$reason" ]]; then
      say "[$i/10] ${STAGE_NAMES[$((i-1))]} — dilewati ($reason)"
    else
      say "[$i/10] ${STAGE_NAMES[$((i-1))]} — akan dijalankan"
    fi
  done
  say "(--check: tidak ada yang diubah)"
  return "$failed"
}

# ---------------------------------------------------------------- mode pasang
run_install() {
  local reason t="$OW_READY_TIMEOUT" w
  pr_plan "$STAGE_WEIGHTS" "Memasang OpenWA GNC (openwagnc $OW_VERSION)"
  ow_log "install dimulai: app=$OW_APP port=$OW_PORT bind=$OW_BIND tz=$OW_TZ"

  # 1. pemeriksaan sistem
  pr_stage "${STAGE_NAMES[0]}"
  preflight
  for w in "${WARNINGS[@]}"; do warnp "$w"; done
  if (( ${#PROBLEMS[@]} > 0 )); then
    report_preflight_failure
    pr_fail "Pemeriksaan sistem gagal" "Perbaiki hal di atas lalu jalankan lagi. (Untuk melewati pemeriksaan sumber daya: OW_FORCE=1)"
    exit 1
  fi
  pr_ok "$INFO_LINE"

  # 2. paket dasar
  pr_stage "${STAGE_NAMES[1]}"
  reason="$(skip_packages)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    export DEBIAN_FRONTEND=noninteractive
    pr_run 40 "Memperbarui daftar paket dan memasang curl, git, jq, tar, util-linux" \
      bash -c 'apt-get update -qq && apt-get install -y -qq ca-certificates curl git jq tar util-linux' \
      || { pr_fail "Gagal memasang paket dasar" "Cek koneksi internet dan repo apt, lalu jalankan installer lagi"; exit 1; }
    pr_ok "Paket dasar terpasang"
  fi

  # 3. Docker
  pr_stage "${STAGE_NAMES[2]}"
  reason="$(skip_docker)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    if docker compose version >/dev/null 2>&1; then
      pr_run 20 "Mengaktifkan layanan Docker" systemctl enable --now docker \
        || { pr_fail "Docker terpasang tetapi tidak bisa diaktifkan" "$(nest_hint)"; exit 1; }
    else
      pr_run 150 "Memasang Docker Engine + Compose dari repo resmi Docker" ow_install_docker \
        || { pr_fail "Gagal memasang Docker" "Cek koneksi ke download.docker.com dan versi OS; lalu jalankan installer lagi"; exit 1; }
    fi
    pr_ok "Docker siap"
  fi

  # 4. program openwagnc
  pr_stage "${STAGE_NAMES[3]}"
  ow_install_files "$SRC" || { pr_fail "Gagal memasang perintah openwa/updateopenwa ke $OW_BIN"; exit 1; }
  pr_ok "Perintah openwa dan updateopenwa terpasang (openwagnc $OW_VERSION)"

  # 5. kode OpenWA
  pr_stage "${STAGE_NAMES[4]}"
  reason="$(skip_code)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    pr_run 60 "Mengunduh OpenWA $TARGET_VERSION dari GitHub" _clone_openwa "$TARGET_VERSION" \
      || { pr_fail "Gagal mengunduh OpenWA $TARGET_VERSION" "Cek koneksi ke github.com dan apakah tag $TARGET_VERSION ada di $OW_UPSTREAM"; exit 1; }
    pr_ok "OpenWA $(ow_installed_version) siap di $OW_APP"
  fi

  # 6. .env
  pr_stage "${STAGE_NAMES[5]}"
  reason="$(skip_env)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    env_set "$OW_APP/.env" BIND_HOST "$OW_BIND" && env_set "$OW_APP/.env" API_PORT "$OW_PORT" \
      && env_set "$OW_APP/.env" TZ "$OW_TZ" && env_set "$OW_APP/.env" AUTO_START_SESSIONS true \
      || { pr_fail "Gagal menulis $OW_APP/.env"; exit 1; }
    pr_ok ".env dibuat (bind $OW_BIND, port $OW_PORT, zona waktu $OW_TZ)"
  fi
  ow_sync_port
  t="$OW_READY_TIMEOUT"

  # 7. build image
  pr_stage "${STAGE_NAMES[6]}"
  reason="$(skip_build)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    pr_run 600 "Membangun image OpenWA (tahap terlama, bisa 3-15 menit)" ow_compose build \
      || { pr_fail "Build image OpenWA gagal" "Biasanya karena koneksi internet putus atau disk penuh. Cek log lalu jalankan installer lagi (aman diulang)."; exit 1; }
    pr_ok "Image OpenWA siap"
  fi

  # 8. jalankan + tunggu siap
  pr_stage "${STAGE_NAMES[7]}"
  reason="$(skip_start)"
  if [[ -n "$reason" ]]; then pr_skip "$reason"; else
    pr_run 60 "Menjalankan container OpenWA" ow_compose up -d \
      || { pr_fail "Gagal menjalankan container OpenWA" "$(nest_hint)"; exit 1; }
    pr_run 60 "Menunggu OpenWA siap (maks ${t} detik)" ow_wait_ready "$t" \
      || { pr_fail "OpenWA belum siap dalam ${t} detik" "Lihat log: docker logs $OW_CONTAINER --tail 50   (atau: openwa doctor)"; exit 1; }
    pr_ok "OpenWA berjalan dan sehat"
  fi

  # 9. penjaga
  pr_stage "${STAGE_NAMES[8]}"
  if ow_write_guard_units; then pr_ok "Penjaga aktif (cek kesehatan tiap 2 menit, restart otomatis bila macet)"
  else pr_fail "Penjaga otomatis gagal diaktifkan (OpenWA tetap berjalan)" "Cek: systemctl status openwa-guard.timer"; fi

  # 10. ringkasan
  pr_stage "${STAGE_NAMES[9]}"
  write_info_file
  print_summary
  pr_finish "Instalasi selesai"
}

# ---------------------------------------------------------------- main
main() {
  local src="" check=0 cleanup=""
  while (( $# > 0 )); do
    case "$1" in
      --help|-h) usage; exit 0 ;;
      --check) check=1 ;;
      --force) export OW_FORCE=1 ;;
      --source) src="${2:-}"; shift ;;
      --cleanup) cleanup="${2:-}"; shift ;;
      --repo) export OW_REPO="${2:-}"; shift ;;
      --branch) export OW_BRANCH="${2:-}"; shift ;;
      --version) SHOW_VERSION=1 ;;
      *) printf '[GAGAL] Opsi tidak dikenal: %s (lihat --help)\n' "$1" >&2; exit 2 ;;
    esac
    shift
  done

  if [[ -z "$src" ]]; then
    local self="${BASH_SOURCE[0]:-}"
    if [[ -n "$self" && -f "$self" && -f "$(dirname "$self")/lib/common.sh" ]]; then
      src="$(cd "$(dirname "$self")" && pwd)"
    else
      # semua argumen asli diteruskan ke instalasi hasil unduhan
      bootstrap "${BOOT_ARGS[@]}"
    fi
  fi

  SRC="$src"
  [[ -f "$SRC/lib/common.sh" && -f "$SRC/lib/progress.sh" && -f "$SRC/lib/ops.sh" ]] \
    || { printf '[GAGAL] Folder sumber tidak lengkap: %s\n' "$SRC" >&2; exit 1; }
  # shellcheck disable=SC1091
  . "$SRC/lib/common.sh"; . "$SRC/lib/progress.sh"; . "$SRC/lib/ops.sh"

  CLEANUP_DIR="$cleanup"
  trap '_install_cleanup' EXIT

  if [[ "${SHOW_VERSION:-0}" == 1 ]]; then printf 'openwagnc %s\n' "$OW_VERSION"; exit 0; fi

  if (( check )); then
    export OW_NO_LOG=1
    run_check
    exit $?
  fi
  ow_need_root
  ow_lock
  run_install
}

_install_cleanup() {
  if declare -F _pr_tty_restore >/dev/null 2>&1; then _pr_tty_restore; fi
  if [[ -n "${CLEANUP_DIR:-}" && "$CLEANUP_DIR" == /tmp/openwagnc.* ]]; then rm -rf "$CLEANUP_DIR"; fi
  return 0
}

BOOT_ARGS=("$@")
SHOW_VERSION=0
main "$@"
