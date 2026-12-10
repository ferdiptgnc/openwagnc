# shellcheck shell=bash
# Uji bin/openwa: update, check, self-update, updateopenwa

# _up_setup: instalasi nyata via install.sh (tiruan docker) lalu siap diuji
_up_setup() {
  sandbox_new
  . "$REPO/lib/common.sh"; . "$REPO/lib/ops.sh"
  make_upstream; make_src
  bash "$SB/src/install.sh" >"$SB/install.out" 2>&1 || { tail -20 "$SB/install.out"; _fail "prasyarat: install.sh gagal"; }
  : >"$MOCK_STATE/calls"
}
_openwa() { run_cap "$OW_BIN/openwa" "$@"; }
_tag() { git -C "$OW_APP" describe --tags --match 'v[0-9]*'; }
_count_backups() { ls "$OW_BACKUP"/openwa-*.tgz 2>/dev/null | wc -l; }

t_update_to_new_stable() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  _openwa update
  assert_rc 0 "$RC" "update sukses: ${OUT: -600}"
  assert_eq "$(_tag)" "v0.34.0" "kode di v0.34.0"
  assert_eq "$(_count_backups)" "1" "satu backup dibuat"
  ow_backup_valid "$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)" || _fail "backup harus valid (data/ + .env)"
  local n; for n in 1 2 3 4 5 6 7; do assert_contains "$OUT" "[$n/7]" "tahap $n tampil"; done
  assert_contains "$OUT" "SELESAI: v0.33.0 -> v0.34.0" "ringkasan selesai"
  assert_contains "$OUT" "100%" "persen akhir"
  assert_eq "$(cat "$OW_APP/data/.api-key")" "owa_k1_SECRETSECRETSECRET" "API key tidak berubah"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_contains "$c" " build" "image dibangun"
  assert_contains "$c" "up -d" "dijalankan ulang"
}

t_update_latest_flag() {
  _up_setup
  _openwa update --latest
  assert_rc 0 "$RC" "update --latest: ${OUT: -400}"
  assert_eq "$(_tag)" "v0.36.0" "tag upstream terbaru"
}

t_update_explicit_version() {
  _up_setup
  _openwa update 0.34.0
  assert_rc 0 "$RC" "update 0.34.0: ${OUT: -400}"
  assert_eq "$(_tag)" "v0.34.0" "versi eksplisit"
}

t_update_same_version_noop() {
  _up_setup
  _openwa update
  assert_rc 0 "$RC" "rc 0"
  assert_contains "$OUT" "Sudah di v0.33.0" "pesan sudah terbaru"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " build" "tidak ada build"
  assert_eq "$(_count_backups)" "0" "tidak ada backup"
}

t_update_force_rebuilds() {
  _up_setup
  _openwa update --force
  assert_rc 0 "$RC" "update --force: ${OUT: -400}"
  assert_contains "$(cat "$MOCK_STATE/calls")" " build" "build ulang"
  assert_contains "$OUT" "SELESAI: v0.33.0 -> v0.33.0" "selesai di versi yang sama"
}

t_update_stable_unreachable_changes_nothing() {
  _up_setup
  OW_STABLE_FILE=/tidak-ada _openwa update
  assert_rc_nonzero "$RC" "stable tak terbaca -> gagal"
  assert_contains "$OUT" "stable" "pesan menyebut stable"
  assert_eq "$(_tag)" "v0.33.0" "versi tidak berubah"
  assert_eq "$(_count_backups)" "0" "tidak ada backup baru"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_not_contains "$c" " build" "tidak ada build"
  assert_not_contains "$c" " stop" "tidak ada stop"
}

t_update_unknown_tag_fails_before_changes() {
  _up_setup
  _openwa update v0.99.0
  assert_rc_nonzero "$RC" "tag tidak ada -> gagal"
  assert_contains "$OUT" "v0.99.0" "pesan menyebut tag"
  assert_eq "$(_tag)" "v0.33.0" "versi tidak berubah"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " stop" "OpenWA tidak dihentikan"
}

t_update_build_failure_keeps_old() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  MOCK_BUILD_FAIL=1 _openwa update
  assert_rc_nonzero "$RC" "build gagal -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "Saran:" "saran"
  assert_eq "$(_tag)" "v0.33.0" "kode dikembalikan ke versi lama"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " stop" "OpenWA lama tidak dihentikan"
  [[ -e "$MOCK_STATE/running" ]] || _fail "container lama tetap berjalan"
}

t_update_unhealthy_prints_rollback() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  local sha; sha=$(git -C "$OW_APP" rev-parse HEAD)
  MOCK_UNHEALTHY=1 OW_READY_TIMEOUT=2 _openwa update
  assert_rc_nonzero "$RC" "tidak sehat -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  assert_contains "$OUT" "git checkout -q $sha" "perintah rollback kode memuat SHA lama"
  local b; b=$(basename "$(ls "$OW_BACKUP"/openwa-*.tgz | head -1)")
  assert_contains "$OUT" "$b" "perintah rollback menyebut berkas backup"
  assert_contains "$OUT" "up -d --build" "langkah menjalankan ulang"
}

t_update_refuses_dirty_tree() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  printf '# ubahan lokal\n' >>"$OW_APP/docker-compose.dev.yml"
  _openwa update
  assert_rc_nonzero "$RC" "tree kotor -> gagal"
  assert_contains "$OUT" "perubahan lokal" "pesan"
  assert_eq "$(_tag)" "v0.33.0" "versi tidak berubah"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " build" "tidak ada build"
}

t_update_refuses_implicit_downgrade() {
  _up_setup
  _openwa update v0.36.0
  assert_rc 0 "$RC" "prasyarat: naik ke v0.36.0"
  : >"$MOCK_STATE/calls"
  _openwa update
  assert_rc_nonzero "$RC" "stable (v0.33.0) lebih lama -> ditolak"
  assert_contains "$OUT" "lebih lama" "pesan"
  assert_eq "$(_tag)" "v0.36.0" "versi tidak berubah"
  _openwa update v0.33.0
  assert_rc 0 "$RC" "turun versi eksplisit diizinkan: ${OUT: -300}"
  assert_eq "$(_tag)" "v0.33.0" "turun ke versi yang diminta"
}

t_update_not_installed() {
  sandbox_new
  . "$REPO/lib/common.sh"
  make_upstream; make_src
  bash "$SB/src/install.sh" >/dev/null 2>&1
  rm -rf "$OW_APP"
  _openwa update
  assert_rc_nonzero "$RC" "OpenWA tidak ada -> gagal"
  assert_contains "$OUT" "belum terpasang" "pesan"
}

t_update_check_changes_nothing() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  _openwa update --check
  assert_rc 0 "$RC" "--check rc 0"
  assert_contains "$OUT" "Terpasang" "baris terpasang"
  assert_contains "$OUT" "v0.33.0" "versi terpasang"
  assert_contains "$OUT" "v0.34.0" "versi stable"
  assert_contains "$OUT" "v0.36.0" "versi terbaru upstream"
  assert_contains "$OUT" "updateopenwa" "petunjuk menjalankan update"
  assert_eq "$(_tag)" "v0.33.0" "versi tidak berubah"
  assert_eq "$(_count_backups)" "0" "tidak ada backup"
  assert_not_contains "$(cat "$MOCK_STATE/calls")" " build" "tidak ada build"
  _openwa check
  assert_contains "$OUT" "v0.36.0" "openwa check sama dengan update --check"
}

t_update_lock() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  ( . "$REPO/lib/common.sh"; ow_lock; for _ in $(seq 1 40); do sleep 0.1; done ) &
  local holder=$! i
  for i in $(seq 1 30); do [[ -e "$OW_VAR/openwa.lock" ]] && break; sleep 0.1; done
  sleep 0.3
  _openwa update
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
  assert_rc_nonzero "$RC" "update kedua ditolak"
  assert_contains "$OUT" "Proses lain" "pesan kunci"
  assert_eq "$(_tag)" "v0.33.0" "versi tidak berubah"
}

t_update_never_leaks_key() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  _openwa update
  assert_rc 0 "$RC" "update sukses"
  assert_eq "$(_tag)" "v0.34.0" "prasyarat: update benar-benar berjalan"
  assert_not_contains "$OUT" "SECRETSECRET" "key tidak di output"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "key tidak di log"
  MOCK_UNHEALTHY=1 OW_READY_TIMEOUT=2 _openwa update --force
  assert_not_contains "$OUT" "SECRETSECRET" "key tidak di output walau gagal"
}

t_updateopenwa_wrapper_equals_update() {
  _up_setup
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  run_cap "$OW_BIN/updateopenwa" --check
  assert_rc 0 "$RC" "updateopenwa --check rc 0"
  assert_contains "$OUT" "v0.36.0" "sama dengan openwa update --check"
  run_cap "$OW_BIN/updateopenwa"
  assert_rc 0 "$RC" "updateopenwa menjalankan update: ${OUT: -300}"
  assert_eq "$(_tag)" "v0.34.0" "versi naik lewat updateopenwa"
}

t_self_update_reinstalls_files() {
  _up_setup
  printf '1.0.1\n' >"$SB/src/VERSION"
  make_repo_tarball "$SB/src"
  _openwa self-update
  assert_rc 0 "$RC" "self-update sukses: ${OUT: -400}"
  assert_contains "$OUT" "[3/3]" "tiga tahap tampil"
  _openwa version
  assert_contains "$OUT" "1.0.1" "versi openwagnc baru"
  assert_eq "$(tr -d '[:space:]' <"$OW_LIB/VERSION")" "1.0.1" "VERSION terpasang"
}

t_self_update_failure_keeps_installed() {
  _up_setup
  OW_TARBALL_URL="file://$SB/tidak-ada.tar.gz" _openwa self-update
  assert_rc_nonzero "$RC" "unduhan gagal -> rc != 0"
  assert_contains "$OUT" "[GAGAL]" "pesan gagal"
  _openwa version
  assert_contains "$OUT" "$(tr -d '[:space:]' <"$REPO/VERSION")" "versi lama tetap bekerja"
}

t_version_and_help() {
  _up_setup
  _openwa version
  assert_rc 0 "$RC" "version rc 0"
  assert_contains "$OUT" "openwagnc" "nama"
  assert_contains "$OUT" "v0.33.0" "versi OpenWA terpasang"
  _openwa help
  assert_rc 0 "$RC" "help rc 0"
  assert_contains "$OUT" "update" "help menyebut update"
  assert_contains "$OUT" "self-update" "help menyebut self-update"
  _openwa perintah-ngawur
  assert_rc 2 "$RC" "perintah tak dikenal -> rc 2"
  assert_contains "$OUT" "openwa help" "menunjuk ke help"
}
