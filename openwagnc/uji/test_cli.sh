# shellcheck shell=bash
# Uji bin/openwa: perintah harian (status, info, key, start/stop/restart, logs, backup/restore, doctor, guard, uninstall)

# _cli_setup: instalasi nyata via install.sh (tiruan docker), lalu siap diuji
_cli_setup() {
  sandbox_new
  . "$REPO/lib/common.sh"; . "$REPO/lib/ops.sh"
  make_upstream; make_src
  bash "$SB/src/install.sh" >"$SB/install.out" 2>&1 || { tail -20 "$SB/install.out"; _fail "prasyarat: install.sh gagal"; }
  printf 'sesi-asli\n' >"$OW_APP/data/sesi.db"
  : >"$MOCK_STATE/calls"
  export OW_IPS="192.0.2.10"
}
_bin() { if [[ -x "$OW_BIN/openwa" ]]; then printf '%s' "$OW_BIN/openwa"; else printf '%s' "$REPO/bin/openwa"; fi; }
_openwa() { run_cap "$(_bin)" "$@"; }
_calls() { cat "$MOCK_STATE/calls"; }
_running() { [[ -e "$MOCK_STATE/running" ]]; }
_n_calls() { grep -c -- "$1" "$MOCK_STATE/calls" || true; }
_health_off() { rm -f "$SB/health"; }
_line() { grep -E "$2" <<<"$1" | head -n 1; }

# ---------------------------------------------------------------- status / info / key
t_status_fields() {
  _cli_setup
  mkdir -p "$SB/api"
  printf '[{"id":"a","name":"s1","status":"ready"},{"id":"b","name":"s2","status":"qr_ready"}]' >"$SB/api/sessions"
  _openwa status
  assert_rc 0 "$RC" "status saat sehat: $OUT"
  assert_contains "$OUT" "Versi terpasang" "label versi terpasang"
  assert_contains "$(_line "$OUT" '^Versi terpasang')" "v0.33.0" "versi terpasang"
  assert_contains "$(_line "$OUT" '^Versi stable')" "v0.33.0" "versi stable"
  assert_contains "$(_line "$OUT" '^Container')" "running" "container running"
  assert_contains "$(_line "$OUT" '^Siap')" "ya" "siap"
  assert_contains "$(_line "$OUT" '^Alamat')" "http://192.0.2.10:2785" "alamat"
  assert_contains "$(_line "$OUT" '^Sesi WhatsApp')" "2" "jumlah sesi"
  assert_contains "$(_line "$OUT" '^Sesi WhatsApp')" "1 siap" "sesi siap"
  assert_contains "$(_line "$OUT" '^Disk kosong')" "20000" "disk kosong"
  assert_contains "$(_line "$OUT" '^Backup terakhir')" "belum ada" "belum ada backup"
  assert_contains "$(_line "$OUT" '^Penjaga')" "aktif" "penjaga aktif"
  assert_not_contains "$OUT" "SECRETSECRET" "status tidak membocorkan API key"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "log tidak berisi API key"
}

t_status_sessions_dash_when_unavailable() {
  _cli_setup
  _openwa status
  assert_contains "$(_line "$OUT" '^Sesi WhatsApp')" "-" "tanpa data sesi -> -"
  printf 'bukan json' >"$SB/api/sessions" 2>/dev/null || { mkdir -p "$SB/api"; printf 'bukan json' >"$SB/api/sessions"; }
  _openwa status
  assert_rc 0 "$RC" "JSON rusak tidak membuat status gagal"
  assert_contains "$(_line "$OUT" '^Sesi WhatsApp')" "-" "JSON rusak -> -"
}

t_status_when_down() {
  _cli_setup
  _openwa stop; assert_rc 0 "$RC" "stop: $OUT"
  _openwa status
  assert_rc 1 "$RC" "status saat mati rc 1"
  assert_contains "$(_line "$OUT" '^Siap')" "tidak" "tidak siap"
  assert_contains "$(_line "$OUT" '^Container')" "exited" "container berhenti"
}

t_status_not_installed() {
  sandbox_new
  _openwa status
  assert_rc_nonzero "$RC" "status tanpa instalasi"
  assert_contains "$OUT" "belum terpasang" "pesan belum terpasang"
}

t_info_masks_key_and_key_prints_full() {
  _cli_setup
  _openwa info
  assert_rc 0 "$RC" "info: $OUT"
  assert_contains "$OUT" "http://192.0.2.10:2785" "alamat"
  assert_contains "$OUT" "$OW_APP/data" "lokasi data"
  assert_contains "$OUT" "$OW_LOG" "lokasi log"
  assert_contains "$OUT" "$OW_BACKUP" "lokasi backup"
  assert_contains "$OUT" "owa_k1_" "awalan key tampil"
  assert_not_contains "$OUT" "SECRETSECRETSECRET" "key penuh tidak tampil di info"
  _openwa key
  assert_rc 0 "$RC" "key"
  assert_eq "$OUT" "owa_k1_SECRETSECRETSECRET" "key penuh hanya dari 'openwa key'"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "log tidak menyimpan key walau 'openwa key' dipakai"
}

# ---------------------------------------------------------------- start / stop / restart
t_restart_shows_stages_and_waits() {
  _cli_setup
  _openwa restart
  assert_rc 0 "$RC" "restart: $OUT"
  local n; for n in 1 2 3; do assert_contains "$OUT" "[$n/3]" "tahap $n tampil"; done
  assert_contains "$OUT" "100%" "persen akhir"
  _running || _fail "container harus berjalan setelah restart"
  [[ -e "$SB/health" ]] || _fail "harus sehat setelah restart"
  local c; c="$(_calls)"
  assert_contains "$c" " stop" "stop tercatat"
  assert_contains "$c" "up -d" "jalankan tercatat"
}

t_restart_fails_when_not_ready() {
  _cli_setup
  OW_READY_TIMEOUT=2 MOCK_UNHEALTHY=1 _openwa restart
  assert_rc_nonzero "$RC" "restart saat tak pernah sehat"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "openwa logs" "saran melihat log"
}

t_stop_then_start() {
  _cli_setup
  _openwa stop
  assert_rc 0 "$RC" "stop: $OUT"
  assert_contains "$OUT" "[1/1]" "stop satu tahap"
  _running && _fail "container harus berhenti setelah stop"
  _openwa start
  assert_rc 0 "$RC" "start: $OUT"
  assert_contains "$OUT" "[2/2]" "start dua tahap"
  _running || _fail "container harus jalan setelah start"
  [[ -e "$SB/health" ]] || _fail "harus sehat setelah start"
}

t_start_recreates_removed_container() {
  _cli_setup
  ( cd "$OW_APP" && docker compose -f "$OW_COMPOSE" down ) >/dev/null
  _openwa start
  assert_rc 0 "$RC" "start setelah container dihapus: $OUT"
  _running || _fail "container dibuat ulang"
}

t_mutating_commands_refuse_when_locked() {
  _cli_setup
  ( exec 9>"$OW_VAR/openwa.lock"; flock -x 9; sleep 4 ) &
  local pid=$! i
  for i in $(seq 50); do sleep 0.1; flock -n "$OW_VAR/openwa.lock" true 2>/dev/null || break; done
  _openwa restart
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  assert_rc_nonzero "$RC" "restart saat terkunci"
  assert_contains "$OUT" "Proses lain" "pesan proses lain"
  assert_eq "$(_n_calls ' stop')" "0" "tidak menyentuh docker saat terkunci"
}

# ---------------------------------------------------------------- logs
t_logs_passthrough() {
  _cli_setup
  _openwa logs
  assert_rc 0 "$RC" "logs: $OUT"
  assert_contains "$(_calls)" "logs --tail 50 openwa-api" "memanggil docker logs --tail 50 openwa-api"
  assert_contains "$OUT" "mock log" "isi log diteruskan"
  : >"$MOCK_STATE/calls"
  _openwa logs 120
  assert_contains "$(_calls)" "logs --tail 120 openwa-api" "jumlah baris kustom"
  : >"$MOCK_STATE/calls"
  _openwa logs -f 10
  assert_contains "$(_calls)" "logs --tail 10 -f openwa-api" "mode ikuti"
  _openwa logs abc
  assert_rc 2 "$RC" "argumen salah"
}

t_logs_redacts_key() {
  _cli_setup
  MOCK_LOG_LINE='seed key owa_k1_SECRETSECRETSECRET dibuat' _openwa logs
  assert_not_contains "$OUT" "SECRETSECRET" "log container disensor"
  assert_contains "$OUT" "owa_k***" "ditandai tersensor"
}

# ---------------------------------------------------------------- backup / restore
t_backup_creates_archive_and_restarts() {
  _cli_setup
  _openwa backup
  assert_rc 0 "$RC" "backup: $OUT"
  local f; f="$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)"
  [[ -n "$f" ]] || _fail "arsip backup harus ada"
  ow_backup_valid "$f" || _fail "arsip harus valid"
  assert_contains "$OUT" "$f" "path arsip dicetak"
  local n; for n in 1 2 3; do assert_contains "$OUT" "[$n/3]" "tahap $n tampil"; done
  _running || _fail "container harus berjalan lagi setelah backup"
  [[ -e "$SB/health" ]] || _fail "harus sehat lagi setelah backup"
  assert_contains "$(_calls)" " stop" "dihentikan sementara"
}

t_backup_live_skips_stop() {
  _cli_setup
  _openwa backup --live
  assert_rc 0 "$RC" "backup --live: $OUT"
  ow_backup_valid "$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)" || _fail "arsip valid"
  assert_eq "$(_n_calls ' stop')" "0" "tidak ada stop"
  assert_eq "$(_n_calls 'up -d')" "0" "tidak ada start"
  assert_contains "$OUT" "tidak konsisten" "peringatan konsistensi"
}

t_backups_lists_newest_first() {
  _cli_setup
  _openwa backup; assert_rc 0 "$RC" "backup 1"
  sleep 0.05
  _openwa backup --live; assert_rc 0 "$RC" "backup 2"
  _openwa backups
  assert_rc 0 "$RC" "backups"
  local a b; a="$(ls "$OW_BACKUP"/openwa-*.tgz | sort | head -1)"; b="$(ls "$OW_BACKUP"/openwa-*.tgz | sort | tail -1)"
  assert_contains "$OUT" "$(basename "$a")" "arsip lama tampil"
  assert_contains "$OUT" "$(basename "$b")" "arsip baru tampil"
  [[ "$(grep -n "$(basename "$b")" <<<"$OUT" | head -1 | cut -d: -f1)" -lt "$(grep -n "$(basename "$a")" <<<"$OUT" | head -1 | cut -d: -f1)" ]] || _fail "terbaru harus di atas"
}

t_restore_roundtrip() {
  _cli_setup
  _openwa backup; assert_rc 0 "$RC" "backup"
  local f; f="$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)"
  printf 'data-rusak\n' >"$OW_APP/data/sesi.db"
  : >"$MOCK_STATE/calls"
  _openwa restore "$f"
  assert_rc 0 "$RC" "restore: $OUT"
  local n; for n in 1 2 3 4; do assert_contains "$OUT" "[$n/4]" "tahap $n tampil"; done
  assert_eq "$(cat "$OW_APP/data/sesi.db")" "sesi-asli" "data kembali"
  assert_eq "$(cat "$OW_APP"/data.sebelum-restore-*/sesi.db)" "data-rusak" "data lama disimpan"
  _running || _fail "container harus berjalan setelah restore"
  [[ -e "$SB/health" ]] || _fail "harus sehat setelah restore"
}

t_restore_rejects_garbage_before_stop() {
  _cli_setup
  printf 'bukan arsip' >"$SB/sampah.tgz"
  _openwa restore "$SB/sampah.tgz"
  assert_rc_nonzero "$RC" "arsip sampah ditolak"
  assert_contains "$OUT" "tidak valid" "alasan: arsip tidak valid"
  assert_eq "$(_n_calls ' stop')" "0" "tidak ada stop"
  _running || _fail "OpenWA tetap berjalan"
  assert_eq "$(cat "$OW_APP/data/sesi.db")" "sesi-asli" "data tidak berubah"
  # arsip dengan jalur berbahaya
  local d="$SB/trav"; mkdir -p "$d/data"; : >"$d/data/x"; : >"$d/.env"
  tar czf "$SB/trav.tgz" -C "$d" data .env --transform 's|^data/x$|../../keluar|' 2>/dev/null
  _openwa restore "$SB/trav.tgz"
  assert_rc_nonzero "$RC" "arsip berjalur .. ditolak"
  assert_contains "$OUT" "tidak valid" "alasan: arsip tidak valid (traversal)"
  assert_eq "$(_n_calls ' stop')" "0" "tidak ada stop (traversal)"
  _openwa restore "$SB/tidak-ada.tgz"
  assert_rc_nonzero "$RC" "berkas tidak ada"
  assert_contains "$OUT" "tidak ada" "alasan: berkas tidak ada"
  _openwa restore
  assert_rc 2 "$RC" "tanpa argumen"
  assert_contains "$OUT" "Pemakaian" "petunjuk pemakaian"
}

t_restore_failure_puts_old_data_back() {
  _cli_setup
  _openwa backup; assert_rc 0 "$RC" "backup"
  local f; f="$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)"
  printf 'data-terbaru\n' >"$OW_APP/data/sesi.db"
  mkdir -p "$SB/tarmock"
  printf '#!/usr/bin/env bash\n[[ "${MOCK_TAR_FAIL:-0}" == 1 && "$1" == xzf ]] && exit 1\nexec /usr/bin/tar "$@"\n' >"$SB/tarmock/tar"
  chmod +x "$SB/tarmock/tar"
  PATH="$SB/tarmock:$PATH" MOCK_TAR_FAIL=1 _openwa restore "$f"
  assert_rc_nonzero "$RC" "restore gagal"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_eq "$(cat "$OW_APP/data/sesi.db")" "data-terbaru" "data lama dikembalikan"
  _running || _fail "OpenWA dijalankan lagi"
}

# ---------------------------------------------------------------- doctor
t_doctor_all_ok_and_counts_failures() {
  _cli_setup
  _openwa doctor
  assert_rc 0 "$RC" "doctor sehat: $OUT"
  assert_contains "$OUT" "[ OK ]" "ada baris OK"
  assert_not_contains "$OUT" "[GAGAL]" "tidak ada gagal"
  rm -f "$MOCK_STATE/running" "$SB/health"
  _openwa doctor
  assert_rc_nonzero "$RC" "doctor saat mati"
  assert_contains "$OUT" "[GAGAL]" "ada gagal"
  assert_eq "$RC" "$(grep -c '\[GAGAL\]' <<<"$OUT")" "rc = jumlah [GAGAL]"
}

t_doctor_flags_dirty_tree_and_missing_guard() {
  _cli_setup
  printf 'x\n' >>"$OW_APP/VERSION"
  rm -f "$OW_SYSTEMD/openwa-guard.timer"
  _openwa doctor
  assert_contains "$OUT" "[WARN]" "peringatan"
  assert_contains "$OUT" "perubahan lokal" "tree kotor"
  assert_contains "$OUT" "penjaga" "penjaga"
  assert_rc 0 "$RC" "peringatan bukan kegagalan"
}

# ---------------------------------------------------------------- guard
t_guard_restarts_after_three_failures() {
  _cli_setup
  _health_off
  run_cap "$OW_BIN/openwa" guard; assert_rc 0 "$RC" "guard 1"
  run_cap "$OW_BIN/openwa" guard; assert_rc 0 "$RC" "guard 2"
  assert_eq "$(_n_calls ' restart')" "0" "belum restart sebelum kegagalan ke-3"
  run_cap "$OW_BIN/openwa" guard; assert_rc 0 "$RC" "guard 3"
  assert_eq "$(_n_calls ' restart')" "1" "restart tepat sekali"
  assert_contains "$(cat "$OW_LOG")" "guard" "tercatat di log"
  run_cap "$OW_BIN/openwa" guard
  assert_eq "$(_n_calls ' restart')" "1" "sehat lagi -> tidak restart lagi"
  assert_eq "$(cat "$OW_VAR/guard.fail" 2>/dev/null || echo 0)" "0" "penghitung kembali 0"
}

t_guard_limit_three_per_hour() {
  _cli_setup
  local i
  for _ in 1 2 3 4; do
    _health_off
    for i in 1 2 3; do run_cap "$OW_BIN/openwa" guard; done
  done
  assert_eq "$(_n_calls ' restart')" "3" "maksimal 3 restart per jam"
  assert_contains "$(cat "$OW_LOG")" "batas" "alasan tidak restart dicatat"
}

t_guard_resets_counter_on_success() {
  _cli_setup
  _health_off
  run_cap "$OW_BIN/openwa" guard; run_cap "$OW_BIN/openwa" guard
  assert_eq "$(cat "$OW_VAR/guard.fail")" "2" "dua kegagalan tercatat"
  : >"$SB/health"
  run_cap "$OW_BIN/openwa" guard
  assert_eq "$(cat "$OW_VAR/guard.fail" 2>/dev/null || echo 0)" "0" "reset saat sehat"
  _health_off
  run_cap "$OW_BIN/openwa" guard; run_cap "$OW_BIN/openwa" guard
  assert_eq "$(_n_calls ' restart')" "0" "kegagalan harus berturut-turut"
}

t_guard_skips_when_locked() {
  _cli_setup
  _health_off
  echo 2 >"$OW_VAR/guard.fail"
  ( exec 9>"$OW_VAR/openwa.lock"; flock -x 9; sleep 4 ) &
  local pid=$! i
  for i in $(seq 50); do sleep 0.1; flock -n "$OW_VAR/openwa.lock" true 2>/dev/null || break; done
  run_cap "$OW_BIN/openwa" guard
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  assert_rc 0 "$RC" "guard saat terkunci rc 0"
  assert_eq "$OUT" "" "guard saat terkunci diam"
  assert_eq "$(_n_calls ' restart')" "0" "tidak restart"
  assert_eq "$(cat "$OW_VAR/guard.fail")" "2" "penghitung tidak berubah"
}

t_guard_respects_deliberate_stop() {
  _cli_setup
  _openwa stop; assert_rc 0 "$RC" "stop"
  : >"$MOCK_STATE/calls"
  local i; for i in 1 2 3 4; do run_cap "$OW_BIN/openwa" guard; done
  assert_eq "$(_n_calls ' restart')" "0" "tidak restart setelah stop sengaja"
  assert_eq "$(_n_calls 'up -d')" "0" "tidak menyalakan setelah stop sengaja"
  _openwa start; assert_rc 0 "$RC" "start"
  _health_off
  for i in 1 2 3; do run_cap "$OW_BIN/openwa" guard; done
  assert_eq "$(_n_calls ' restart')" "1" "penjaga aktif lagi setelah start"
}

t_guard_silent_when_not_installed() {
  sandbox_new
  run_cap "$(_bin)" guard
  assert_rc 0 "$RC" "guard tanpa instalasi"
  assert_eq "$OUT" "" "diam"
}

# ---------------------------------------------------------------- uninstall
t_uninstall_keeps_data() {
  _cli_setup
  _openwa backup; assert_rc 0 "$RC" "backup"
  _openwa uninstall --yes
  assert_rc 0 "$RC" "uninstall: $OUT"
  assert_no_file "$OW_BIN/openwa" "openwa dihapus"
  assert_no_file "$OW_BIN/updateopenwa" "updateopenwa dihapus"
  assert_no_file "$OW_LIB" "pustaka dihapus"
  assert_no_file "$OW_ETC" "konfigurasi dihapus"
  assert_no_file "$OW_SYSTEMD/openwa-guard.timer" "unit timer dihapus"
  assert_no_file "$OW_SYSTEMD/openwa-guard.service" "unit service dihapus"
  assert_file "$OW_APP/data/sesi.db" "data tetap ada"
  assert_file "$OW_APP/data/.api-key" "key tetap ada"
  [[ -n "$(ls "$OW_BACKUP"/openwa-*.tgz 2>/dev/null)" ]] || _fail "backup tetap ada"
  assert_contains "$(_calls)" " down" "container dihentikan dan dilepas"
  assert_contains "$(_calls)" "disable --now openwa-guard.timer" "timer dimatikan"
  assert_contains "$OUT" "$OW_APP" "memberi tahu lokasi data yang tersisa"
}

t_uninstall_purge_removes_data() {
  _cli_setup
  _openwa backup; assert_rc 0 "$RC" "backup"
  _openwa uninstall --yes --purge
  assert_rc 0 "$RC" "uninstall --purge: $OUT"
  assert_no_file "$OW_APP" "folder aplikasi dihapus"
  assert_no_file "$OW_BACKUP" "folder backup dihapus"
  assert_no_file "$OW_BIN/openwa" "openwa dihapus"
}

t_uninstall_requires_confirmation() {
  _cli_setup
  run_cap bash -c 'printf "tidak\n" | "$0" uninstall' "$OW_BIN/openwa"
  assert_rc_nonzero "$RC" "jawaban selain 'ya' membatalkan"
  assert_file "$OW_BIN/openwa" "openwa tetap ada"
  assert_eq "$(_n_calls ' down')" "0" "tidak menyentuh container"
  run_cap bash -c 'printf "ya\n" | "$0" uninstall' "$OW_BIN/openwa"
  assert_rc 0 "$RC" "jawaban 'ya': $OUT"
  assert_no_file "$OW_BIN/openwa" "openwa dihapus setelah konfirmasi"
  assert_file "$OW_APP/data/sesi.db" "data tetap ada"
}

t_uninstall_purge_refuses_foreign_folder() {
  _cli_setup
  rm -rf "$OW_APP/.git"
  _openwa uninstall --yes --purge
  assert_rc_nonzero "$RC" "folder bukan instalasi OpenWA tidak dihapus"
  assert_contains "$OUT" "bukan instalasi OpenWA" "alasan penolakan"
  assert_file "$OW_APP/data/sesi.db" "isi tidak tersentuh"
  assert_file "$OW_BIN/openwa" "belum ada yang dihapus (ditolak sebelum mulai)"
}

t_commands_refuse_when_not_installed() {
  sandbox_new
  local c
  for c in restart stop start backup "restore x" info doctor; do
    # shellcheck disable=SC2086
    _openwa $c
    assert_rc_nonzero "$RC" "$c tanpa instalasi"
    assert_contains "$OUT" "belum terpasang" "$c: pesan belum terpasang"
  done
}

# ---------------------------------------------------------------- tambahan (perilaku yang tidak boleh diam-diam hilang)
t_backup_when_stopped_stays_stopped() {
  _cli_setup
  _openwa stop; assert_rc 0 "$RC" "stop"
  : >"$MOCK_STATE/calls"
  _openwa backup
  assert_rc 0 "$RC" "backup saat berhenti: $OUT"
  ow_backup_valid "$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)" || _fail "arsip valid"
  _running && _fail "OpenWA yang sengaja dihentikan tidak boleh dinyalakan oleh backup"
  assert_eq "$(_n_calls 'up -d')" "0" "tidak ada start"
}

t_status_key_not_in_curl_argv() {
  _cli_setup
  mkdir -p "$SB/curlmock" "$SB/api"
  printf '[]' >"$SB/api/sessions"
  cat >"$SB/curlmock/curl" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"${MOCK_STATE:?}/curl-args"
if [[ " $* " == *" -K "* ]]; then tee -a "$MOCK_STATE/curl-stdin" | /usr/bin/curl "$@"; else exec /usr/bin/curl "$@"; fi
SH
  chmod +x "$SB/curlmock/curl"
  PATH="$SB/curlmock:$PATH" _openwa status
  assert_rc 0 "$RC" "status: $OUT"
  assert_not_contains "$(cat "$MOCK_STATE/curl-args")" "SECRETSECRET" "key tidak ada di argumen curl (tampak di ps)"
  assert_contains "$(cat "$MOCK_STATE/curl-stdin")" "X-API-Key: owa_k1_SECRETSECRETSECRET" "key dikirim lewat stdin curl"
}

t_update_clears_deliberate_stop_marker() {
  _cli_setup
  _openwa stop; assert_rc 0 "$RC" "stop"
  assert_file "$OW_VAR/stopped" "penanda stop sengaja dibuat"
  _openwa update --force
  assert_rc 0 "$RC" "update --force: ${OUT: -300}"
  assert_no_file "$OW_VAR/stopped" "update menyalakan lagi, penanda dihapus"
}
