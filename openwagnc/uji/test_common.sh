# shellcheck shell=bash
# Uji lib/common.sh

_load_common() { sandbox_new; . "$REPO/lib/common.sh" || _fail "gagal memuat lib/common.sh"; }

t_redact_masks_api_key() {
  _load_common
  local out; out=$(printf 'key=owa_k1_SECRETSECRETSECRET\nX-API-Key: owa_k12_AbC-d_9zzzzzz\nAPI_KEY=abc123xyz\nbiasa=ok\n' | ow_redact)
  assert_not_contains "$out" "SECRETSECRET" "key owa_k disensor"
  assert_not_contains "$out" "AbC-d_9zzzzzz" "key header disensor"
  assert_not_contains "$out" "abc123xyz" "nilai *_KEY= disensor"
  assert_contains "$out" "biasa=ok" "teks biasa tidak diubah"
}

t_mask_key_shape() {
  _load_common
  local m; m=$(ow_mask_key owa_k1_SECRETSECRETSECRET)
  assert_eq "$m" "owa_k1_…ET" "bentuk: awalan owa_kN_ + … + 2 akhir"
  assert_eq "$(printf '%s' "$m" | ow_redact)" "$m" "bentuk tersensor tidak diubah lagi oleh ow_redact"
  assert_eq "$(ow_mask_key abcdefghijklmnop)" "abc…op" "key tanpa awalan owa_: 3 awal + … + 2 akhir"
  assert_not_contains "$m" "SECRETSECRET" "tidak memuat key penuh"
  assert_eq "$(ow_mask_key '')" "-" "key kosong -> -"
}

t_env_set_idempotent() {
  _load_common
  local f="$SB/x.env"
  printf 'API_PORT=2785\nTZ=UTC\n' >"$f"
  env_set "$f" BIND_HOST 0.0.0.0
  env_set "$f" BIND_HOST 0.0.0.0
  assert_eq "$(grep -c '^BIND_HOST=' "$f")" "1" "satu baris BIND_HOST"
  assert_eq "$(env_get "$f" API_PORT)" "2785" "nilai lain terjaga"
  env_set "$f" TZ Asia/Jakarta
  assert_eq "$(env_get "$f" TZ)" "Asia/Jakarta" "nilai diganti"
  assert_eq "$(stat -c %a "$f")" "600" "mode 600"
}

t_env_set_special_chars() {
  _load_common
  local f="$SB/y.env"
  env_set "$f" K 'a&b/c\d'
  assert_eq "$(env_get "$f" K)" 'a&b/c\d' "karakter khusus utuh"
  env_set "$f" K 'x'
  assert_eq "$(env_get "$f" K)" "x" "diganti tanpa sisa"
}

t_env_get_missing_empty() {
  _load_common
  assert_eq "$(env_get "$SB/tidak-ada.env" ANY)" "" "berkas tidak ada -> kosong"
  printf 'A=1\n' >"$SB/z.env"
  assert_eq "$(env_get "$SB/z.env" B)" "" "kunci tidak ada -> kosong"
}

t_conf_roundtrip_and_default() {
  _load_common
  assert_eq "$(conf_get BRANCH main)" "main" "default dipakai"
  conf_set BRANCH dev
  assert_eq "$(conf_get BRANCH main)" "dev" "nilai tersimpan"
  assert_file "$OW_CONF" "berkas conf dibuat"
}

t_valid_tag() {
  _load_common
  valid_tag v0.33.0 || _fail "v0.33.0 harus valid"
  valid_tag v10.2.13 || _fail "v10.2.13 harus valid"
  local bad
  for bad in 0.33.0 sdk/go/v0.15.0 v1.2 py-sdk-v0.15.0 "v0.33.0 " "v0.33.0-rc1" ""; do
    valid_tag "$bad" && _fail "'$bad' harus ditolak"
  done
  return 0
}

t_valid_port_and_tz() {
  _load_common
  valid_port 2785 || _fail "2785 valid"
  valid_port 65535 || _fail "65535 valid"
  valid_port 0 && _fail "0 ditolak"
  valid_port 65536 && _fail "65536 ditolak"
  valid_port abc && _fail "abc ditolak"
  valid_tz Asia/Jakarta || _fail "Asia/Jakarta valid"
  valid_tz UTC || _fail "UTC valid"
  valid_tz 'Asia/Jak arta;rm' && _fail "tz berbahaya ditolak"
  return 0
}

t_fmt_dur() {
  _load_common
  assert_eq "$(fmt_dur 75)" "01:15" "75 dtk"
  assert_eq "$(fmt_dur 0)" "00:00" "nol"
  assert_eq "$(fmt_dur 3725)" "62:05" "lebih dari satu jam"
}

t_version_matches_version_file() {
  _load_common
  assert_eq "$OW_VERSION" "$(tr -d '[:space:]' <"$REPO/VERSION")" "OW_VERSION dari berkas VERSION"
}

t_defaults_overridable() {
  _load_common
  assert_eq "$OW_PORT" "2785" "port bawaan"
  assert_eq "$OW_COMPOSE" "docker-compose.dev.yml" "compose bawaan"
  assert_eq "$OW_CONTAINER" "openwa-api" "container bawaan"
  assert_eq "$OW_BIND" "0.0.0.0" "bind bawaan"
  assert_eq "$OW_TZ" "Asia/Jakarta" "tz bawaan"
  assert_eq "$OW_BACKUP_KEEP" "5" "backup disimpan 5"
  assert_contains "$OW_HEALTH_URL" "file://" "OW_HEALTH_URL dari sandbox menang"
  local d; d=$(env -i PATH="$PATH" bash -c ". '$REPO/lib/common.sh'; printf '%s' \"\$OW_HEALTH_URL\"")
  assert_eq "$d" "http://127.0.0.1:2785/api/health/ready" "health URL bawaan"
}

t_need_root() {
  _load_common
  run_cap bash -c ". '$REPO/lib/common.sh'; OW_NO_ROOT_CHECK=0 OW_EUID=1000 ow_need_root"
  assert_rc 1 "$RC" "bukan root -> keluar 1"
  assert_contains "$OUT" "root" "pesan menyebut root"
  run_cap bash -c ". '$REPO/lib/common.sh'; OW_NO_ROOT_CHECK=0 OW_EUID=0 ow_need_root"
  assert_rc 0 "$RC" "root lolos"
}

t_log_redacts_and_is_private() {
  _load_common
  ow_log "memakai owa_k1_SECRETSECRETSECRET sekarang"
  assert_file "$OW_LOG" "log dibuat"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "log tanpa key"
  assert_contains "$(cat "$OW_LOG")" "memakai" "isi pesan ada"
  assert_eq "$(stat -c %a "$OW_LOG")" "600" "log mode 600"
  rm -f "$OW_LOG"
  OW_NO_LOG=1 ow_log "tidak ditulis"
  assert_no_file "$OW_LOG" "OW_NO_LOG=1 tidak membuat log"
}

t_messages_have_labels() {
  _load_common
  assert_contains "$(okp "baik")" "[ OK ]" "okp"
  assert_contains "$(skipp "sudah ada")" "[LEWAT]" "skipp"
  assert_contains "$(warnp "hati-hati" 2>&1)" "[WARN]" "warnp"
  assert_contains "$(errp "rusak" 2>&1)" "[GAGAL]" "errp"
  run_cap bash -c ". '$REPO/lib/common.sh'; die 'mati disini'"
  assert_rc 1 "$RC" "die -> 1"
  assert_contains "$OUT" "mati disini" "die mencetak pesan"
}

t_lock_second_instance_dies() {
  _load_common
  ( ow_lock; for _ in $(seq 1 40); do sleep 0.1; done ) &
  local holder=$!
  for _ in $(seq 1 30); do [[ -e "$OW_VAR/openwa.lock" ]] && break; sleep 0.1; done
  sleep 0.3
  run_cap bash -c ". '$REPO/lib/common.sh'; ow_lock"
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; sleep 0.3
  assert_rc_nonzero "$RC" "proses kedua harus gagal"
  assert_contains "$OUT" "Proses lain" "pesan kunci"
  run_cap bash -c ". '$REPO/lib/common.sh'; ow_lock"
  assert_rc 0 "$RC" "lock bebas lagi setelah pemegang selesai"
}
