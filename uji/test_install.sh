# shellcheck shell=bash
# Uji install.sh (instalasi satu perintah)

_setup() { sandbox_new; . "$REPO/lib/common.sh"; make_upstream; make_src; }
_inst() { run_cap bash "$SB/src/install.sh" "$@"; }

t_fresh_install_all_stages() {
  _setup
  _inst
  assert_rc 0 "$RC" "install sukses: ${OUT: -600}"
  local n
  for n in 1 2 3 4 5 6 7 8 9 10; do assert_contains "$OUT" "[$n/10]" "tahap $n tampil"; done
  assert_contains "$OUT" "100%" "persen akhir 100%"
  assert_eq "$(git -C "$OW_APP" describe --tags)" "v0.33.0" "OpenWA di tag stable"
  [[ -x "$OW_BIN/openwa" ]] || _fail "openwa terpasang"
  [[ -x "$OW_BIN/updateopenwa" ]] || _fail "updateopenwa terpasang"
  local env; env=$(cat "$OW_APP/.env")
  assert_contains "$env" "BIND_HOST=0.0.0.0" ".env bind"
  assert_contains "$env" "API_PORT=2785" ".env port"
  assert_contains "$env" "TZ=Asia/Jakarta" ".env tz"
  assert_contains "$env" "AUTO_START_SESSIONS=true" ".env auto start"
  assert_eq "$(stat -c %a "$OW_APP/.env")" "600" ".env mode 600"
  assert_file "$OW_SYSTEMD/openwa-guard.timer" "timer penjaga"
  assert_contains "$(cat "$MOCK_STATE/calls")" "compose -f docker-compose.dev.yml up -d" "OpenWA dijalankan"
  assert_contains "$OUT" "http://" "ringkasan memuat URL (jika ada IP)" || true
}

t_install_never_leaks_key() {
  _setup
  _inst
  assert_rc 0 "$RC" "install sukses"
  assert_eq "$(cat "$OW_APP/data/.api-key")" "owa_k1_SECRETSECRETSECRET" "prasyarat: key palsu dibuat"
  assert_not_contains "$OUT" "SECRETSECRET" "key tidak di output"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "key tidak di log"
  assert_file "$OW_ETC/INSTALL-INFO.txt" "info instalasi ditulis"
  assert_not_contains "$(cat "$OW_ETC/INSTALL-INFO.txt")" "SECRETSECRET" "key tidak di INSTALL-INFO"
  assert_contains "$OUT" "owa_k1_…ET" "key hanya tampil tersensor"
}

t_install_writes_info_file() {
  _setup
  _inst
  local i; i=$(cat "$OW_ETC/INSTALL-INFO.txt")
  assert_contains "$i" "v0.33.0" "versi OpenWA"
  assert_contains "$i" "$OW_APP" "lokasi aplikasi"
  assert_eq "$(stat -c %a "$OW_ETC/INSTALL-INFO.txt")" "600" "mode 600"
}

t_second_run_is_idempotent() {
  _setup
  _inst; assert_rc 0 "$RC" "run 1"
  local ups1; ups1=$(grep -c "up -d" "$MOCK_STATE/calls")
  env_set "$OW_APP/.env" BIND_HOST 127.0.0.1
  printf 'penanda\n' >"$OW_APP/data/marker"
  _inst; assert_rc 0 "$RC" "run 2: ${OUT: -500}"
  assert_contains "$OUT" "[LEWAT] OpenWA sudah ada" "tahap kode dilewati"
  assert_contains "$OUT" "[LEWAT] image" "tahap build dilewati"
  assert_contains "$OUT" "[LEWAT] OpenWA sudah berjalan" "tahap start dilewati"
  assert_eq "$(grep -c "up -d" "$MOCK_STATE/calls")" "$ups1" "tidak ada up -d baru"
  assert_eq "$(env_get "$OW_APP/.env" BIND_HOST)" "127.0.0.1" ".env kustom utuh"
  assert_eq "$(cat "$OW_APP/data/marker")" "penanda" "data utuh"
}

t_check_changes_nothing() {
  _setup
  _inst --check
  assert_rc 0 "$RC" "--check sukses: $OUT"
  assert_contains "$OUT" "akan dijalankan" "rencana tampil"
  assert_contains "$OUT" "[10/10]" "kesepuluh tahap terdaftar"
  assert_contains "$OUT" "--check" "penanda mode check"
  assert_no_file "$OW_APP" "OW_APP tidak dibuat"
  assert_no_file "$OW_BIN/openwa" "openwa tidak dipasang"
  assert_no_file "$OW_LOG" "log tidak dibuat"
  assert_no_file "$OW_ETC" "etc tidak dibuat"
  assert_no_file "$OW_VAR" "var tidak dibuat"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_not_contains "$c" "apt-get" "tidak ada apt"
  assert_not_contains "$c" "systemctl" "tidak ada systemctl"
  assert_not_contains "$c" "up -d" "tidak ada up"
  assert_not_contains "$c" " build" "tidak ada build"
}

t_check_reports_skips_on_existing() {
  _setup
  make_installed_app v0.33.0 running
  : >"$MOCK_STATE/calls"
  _inst --check
  assert_rc 0 "$RC" "--check pada instalasi ada"
  assert_contains "$OUT" "dilewati" "tahap yang dilewati ditandai"
  assert_contains "$OUT" "OpenWA sudah ada" "alasan lewat tampil"
}

t_adopt_existing_openwa() {
  _setup
  make_installed_app v0.33.0 running
  : >"$MOCK_STATE/calls"
  local key; key=$(cat "$OW_APP/data/.api-key"); local envbefore; envbefore=$(cat "$OW_APP/.env")
  _inst
  assert_rc 0 "$RC" "adopsi sukses: ${OUT: -500}"
  assert_contains "$OUT" "[LEWAT] OpenWA sudah ada" "kode dilewati"
  assert_contains "$OUT" "[LEWAT] .env sudah ada" ".env dilewati"
  assert_contains "$OUT" "[LEWAT] image" "build dilewati"
  assert_contains "$OUT" "[LEWAT] OpenWA sudah berjalan" "start dilewati"
  assert_eq "$(cat "$OW_APP/data/.api-key")" "$key" "API key tidak berubah"
  assert_eq "$(cat "$OW_APP/.env")" "$envbefore" ".env tidak berubah"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_not_contains "$c" " build" "tidak ada build"
  assert_not_contains "$c" "up -d" "tidak ada up"
  [[ -x "$OW_BIN/openwa" ]] || _fail "perintah openwa tetap dipasang pada adopsi"
}

t_curl_pipe_mode() {
  _setup
  make_repo_tarball "$SB/src"
  OUT=$(cat "$SB/src/install.sh" | bash -s -- 2>&1); RC=$?
  assert_rc 0 "$RC" "curl|bash sukses: ${OUT: -500}"
  assert_contains "$OUT" "Mengunduh installer" "bootstrap menampilkan status unduhan"
  assert_contains "$OUT" "[10/10]" "install penuh berjalan"
  [[ -x "$OW_BIN/openwa" ]] || _fail "openwa terpasang lewat mode pipe"
}

t_curl_pipe_download_failure() {
  _setup
  export OW_TARBALL_URL="file://$SB/tidak-ada.tar.gz"
  OUT=$(cat "$SB/src/install.sh" | bash -s -- 2>&1); RC=$?
  assert_rc_nonzero "$RC" "unduhan gagal -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "mengunduh" "menyebut unduhan"
}

t_low_resources_fails_unless_forced() {
  _setup
  printf 'MemTotal:         1024000 kB\n' >"$OW_MEMINFO"
  _inst
  assert_rc_nonzero "$RC" "RAM 1 GB harus gagal"
  assert_contains "$OUT" "RAM" "pesan menyebut RAM"
  assert_no_file "$OW_APP" "tidak ada yang terpasang"
  OW_FORCE=1 _inst
  assert_rc 0 "$RC" "OW_FORCE=1 melewati: ${OUT: -400}"
  assert_contains "$OUT" "[WARN]" "peringatan tampil"
}

t_low_disk_fails() {
  _setup
  OW_FREE_MB=1000 _inst
  assert_rc_nonzero "$RC" "disk 1 GB harus gagal"
  assert_contains "$OUT" "disk" "pesan menyebut disk"
}

t_adopt_existing_needs_little_disk() {
  # CT yang sudah menjalankan OpenWA (Docker aktif, image sudah dibangun) tidak butuh 8 GB lagi
  _setup
  make_installed_app v0.33.0 running
  : >"$MOCK_STATE/calls"
  OW_FREE_MB=7258 _inst
  assert_rc 0 "$RC" "adopsi dengan disk 7258 MB harus lolos: ${OUT: -400}"
  assert_not_contains "$OUT" "[GAGAL]" "tidak ada kegagalan"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " build" "tidak ada build"
}

t_adopt_existing_still_needs_minimum_disk() {
  _setup
  make_installed_app v0.33.0 running
  OW_FREE_MB=500 _inst
  assert_rc_nonzero "$RC" "disk 500 MB tetap gagal walau adopsi"
  assert_contains "$OUT" "disk" "pesan menyebut disk"
  assert_contains "$OUT" "minimal 1000 MB" "batas adopsi disebut jelas"
}

t_fresh_install_reports_8000_minimum() {
  _setup
  OW_FREE_MB=7258 _inst
  assert_rc_nonzero "$RC" "instalasi baru dengan 7258 MB gagal"
  assert_contains "$OUT" "minimal 8000 MB" "batas instalasi baru disebut jelas"
}

t_unsupported_os_fails() {
  _setup
  printf 'ID=centos\nVERSION_ID="9"\n' >"$OW_OS_RELEASE"
  _inst
  assert_rc_nonzero "$RC" "OS tak didukung harus gagal"
  assert_contains "$OUT" "Debian atau Ubuntu" "pesan OS"
}

t_rejects_bad_options() {
  _setup
  OW_PORT=abc _inst
  assert_rc_nonzero "$RC" "port salah"
  assert_contains "$OUT" "OW_PORT" "pesan menyebut OW_PORT"
  OW_TZ='Asia/Jak arta' _inst
  assert_rc_nonzero "$RC" "tz salah"
  OW_VERSION_PIN=bukan-tag _inst
  assert_rc_nonzero "$RC" "versi salah"
  _inst --tidak-dikenal
  assert_rc_nonzero "$RC" "opsi tidak dikenal"
  assert_no_file "$OW_APP" "tidak ada yang terpasang setelah semua penolakan"
}

t_build_failure_message() {
  _setup
  MOCK_BUILD_FAIL=1 _inst
  assert_rc_nonzero "$RC" "build gagal -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "Log: $OW_LOG" "lokasi log"
  assert_contains "$OUT" "Saran:" "saran langkah berikutnya"
  assert_contains "$OUT" "build gagal (tiruan)" "baris log terakhir tampil"
}

t_unhealthy_after_start() {
  _setup
  MOCK_UNHEALTHY=1 OW_READY_TIMEOUT=2 _inst
  assert_rc_nonzero "$RC" "tidak sehat -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "docker logs openwa-api" "saran melihat log container"
}

t_nesting_hint_on_compose_failure() {
  _setup
  MOCK_UP_FAIL=1 _inst
  assert_rc_nonzero "$RC" "up gagal -> rc != 0"
  assert_contains "$OUT" "Nesting" "saran menyebut Nesting Proxmox"
}

t_lock_blocks_second_install() {
  _setup
  ( . "$REPO/lib/common.sh"; ow_lock; for _ in $(seq 1 40); do sleep 0.1; done ) &
  local holder=$! i
  for i in $(seq 1 30); do [[ -e "$OW_VAR/openwa.lock" ]] && break; sleep 0.1; done
  sleep 0.3
  _inst
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
  assert_rc_nonzero "$RC" "instalasi kedua harus ditolak"
  assert_contains "$OUT" "Proses lain" "pesan kunci"
}

t_install_pins_version() {
  _setup
  OW_VERSION_PIN=v0.34.0 _inst
  assert_rc 0 "$RC" "install dengan pin: ${OUT: -400}"
  assert_eq "$(git -C "$OW_APP" describe --tags)" "v0.34.0" "OW_VERSION_PIN mengalahkan stable"
}

t_stable_unreachable_stops_install() {
  _setup
  OW_STABLE_FILE=/tidak-ada _inst
  assert_rc_nonzero "$RC" "stable tak terbaca -> berhenti"
  assert_contains "$OUT" "stable" "pesan menyebut stable"
  assert_no_file "$OW_APP" "tidak ada yang terpasang"
}

t_install_docker_when_missing() {
  _setup
  MOCK_DOCKER_MISSING=1 _inst
  assert_rc 0 "$RC" "install dengan Docker belum ada: ${OUT: -500}"
  assert_not_contains "$OUT" "[LEWAT] Docker" "Docker tidak dilewati"
  assert_contains "$(cat "$MOCK_STATE/calls")" "docker-compose-plugin" "paket Docker dipasang"
  assert_file "$OW_APT_DIR/docker.list" "sumber apt Docker ditulis"
}

t_refuses_nonempty_non_git_app_dir() {
  _setup
  mkdir -p "$OW_APP"; printf 'milik-orang-lain\n' >"$OW_APP/berkas.txt"
  _inst
  assert_rc_nonzero "$RC" "folder asing harus ditolak"
  assert_contains "$OUT" "$OW_APP" "pesan menyebut folder"
  assert_eq "$(cat "$OW_APP/berkas.txt")" "milik-orang-lain" "isi folder tidak disentuh"
}

t_help_and_version() {
  _setup
  _inst --help
  assert_rc 0 "$RC" "--help rc 0"
  assert_contains "$OUT" "--check" "help menyebut --check"
  assert_contains "$OUT" "curl" "help menampilkan perintah curl"
  _inst --version
  assert_rc 0 "$RC" "--version rc 0"
  assert_contains "$OUT" "$(tr -d '[:space:]' <"$REPO/VERSION")" "versi tampil"
}
