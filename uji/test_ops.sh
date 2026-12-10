# shellcheck shell=bash
# Uji lib/ops.sh

_load_ops() {
  sandbox_new
  . "$REPO/lib/common.sh" || _fail "gagal memuat common.sh"
  . "$REPO/lib/ops.sh" || _fail "gagal memuat ops.sh"
}

t_stable_file_in_repo_is_valid_tag() {
  _load_ops
  local v; v=$(tr -d '[:space:]' <"$REPO/stable")
  valid_tag "$v" || _fail "berkas stable di repo harus berisi tag valid, dapat '$v'"
  assert_eq "$v" "v0.33.0" "stable awal = versi CT106"
}

t_installed_version() {
  _load_ops
  make_upstream
  assert_eq "$(ow_installed_version)" "" "belum terpasang -> kosong"
  make_installed_app v0.34.0
  assert_eq "$(ow_installed_version)" "v0.34.0" "versi dari tag git"
}

t_latest_ignores_sdk_tags() {
  _load_ops; make_upstream
  assert_eq "$(ow_latest_version)" "v0.36.0" "tag rilis terbaru, tag SDK diabaikan"
}

t_resolve_explicit_normalizes() {
  _load_ops; make_upstream
  assert_eq "$(ow_resolve_target 0.34.0 0)" "v0.34.0" "awalan v ditambahkan"
  assert_eq "$(ow_resolve_target v0.34.0 0)" "v0.34.0" "tag valid diteruskan"
  ow_resolve_target "sdk/go/v0.15.0" 0 >/dev/null 2>&1 && _fail "tag SDK harus ditolak"
  ow_resolve_target "bukan-tag" 0 >/dev/null 2>&1 && _fail "teks asal harus ditolak"
  return 0
}

t_resolve_latest_flag() {
  _load_ops; make_upstream
  assert_eq "$(ow_resolve_target '' 1)" "v0.36.0" "--latest -> tag upstream terbaru"
}

t_resolve_stable_from_file() {
  _load_ops
  printf 'v0.34.0\n' >"$OW_STABLE_FILE"
  assert_eq "$(ow_resolve_target '' 0)" "v0.34.0" "tanpa argumen -> isi stable"
  assert_eq "$(ow_resolve_target v0.36.0 0)" "v0.36.0" "versi eksplisit mengalahkan stable"
}

t_stable_unreachable_fails() {
  _load_ops
  unset OW_STABLE_FILE
  OW_RAW="file:///tidak-ada" ow_stable_version >/dev/null 2>&1 && _fail "stable tak terjangkau harus gagal"
  OW_STABLE_FILE=/tidak-ada ow_stable_version >/dev/null 2>&1 && _fail "berkas stable tidak ada harus gagal"
  return 0
}

t_stable_invalid_content_fails() {
  _load_ops
  printf 'bukan-tag\n' >"$OW_STABLE_FILE"
  ow_stable_version >/dev/null 2>&1 && _fail "isi bukan tag harus gagal"
  printf '<html>404</html>\n' >"$OW_STABLE_FILE"
  ow_stable_version >/dev/null 2>&1 && _fail "halaman HTML harus gagal"
  return 0
}

t_stable_fetched_from_raw_url() {
  _load_ops
  unset OW_STABLE_FILE
  mkdir -p "$SB/raw/ferdiptgnc/openwagnc/main"
  printf 'v0.35.0\n' >"$SB/raw/ferdiptgnc/openwagnc/main/stable"
  OW_RAW="file://$SB/raw"
  assert_eq "$(ow_stable_version)" "v0.35.0" "stable diambil dari \$OW_RAW/\$OW_REPO/\$OW_BRANCH/stable"
}

t_stable_quick_uses_short_timeout() {
  _load_ops
  unset OW_STABLE_FILE
  mkdir -p "$SB/curlmock"
  cat >"$SB/curlmock/curl" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"${MOCK_STATE:?}/curl-args"
echo "v0.35.0"
SH
  chmod +x "$SB/curlmock/curl"
  PATH="$SB/curlmock:$PATH" ow_stable_version >/dev/null || _fail "mode biasa harus berhasil"
  assert_contains "$(tail -1 "$MOCK_STATE/curl-args")" "--max-time 20" "mode biasa: batas 20 dtk"
  assert_contains "$(tail -1 "$MOCK_STATE/curl-args")" "--retry 3" "mode biasa: 3 kali coba"
  assert_eq "$(PATH="$SB/curlmock:$PATH" ow_stable_version quick)" "v0.35.0" "mode cepat tetap membaca versi"
  assert_contains "$(tail -1 "$MOCK_STATE/curl-args")" "--max-time 4" "mode cepat: batas 4 dtk"
  assert_contains "$(tail -1 "$MOCK_STATE/curl-args")" "--retry 0" "mode cepat: tanpa ulang"
}

t_health_and_wait() {
  _load_ops
  ow_health_ok && _fail "tanpa file health harus tidak sehat"
  ow_wait_ready 1 && _fail "ow_wait_ready 1 tanpa health harus gagal"
  : >"$SB/health"
  ow_health_ok || _fail "dengan file health harus sehat"
  ow_wait_ready 1 || _fail "ow_wait_ready harus lolos bila sehat"
  rm -f "$SB/health"
  ( sleep 0.5; : >"$SB/health" ) &
  ow_wait_ready 5 || _fail "ow_wait_ready harus menunggu sampai sehat"
  wait
}

t_compose_wrapper_runs_in_app_dir() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  ow_compose up -d >/dev/null
  assert_contains "$(cat "$MOCK_STATE/calls")" "compose -f docker-compose.dev.yml up -d" "dipanggil dengan compose file dev"
  assert_file "$MOCK_STATE/running" "container berjalan"
}

t_api_key_read() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  assert_eq "$(ow_api_key)" "owa_k1_SECRETSECRETSECRET" "key dibaca dari data/.api-key"
  rm -f "$OW_APP/data/.api-key"
  assert_eq "$(ow_api_key)" "" "tanpa berkas -> kosong"
}

t_backup_roundtrip() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  local f; f=$(ow_backup_create)
  assert_file "$f" "arsip dibuat"
  assert_eq "$(stat -c %a "$f")" "600" "arsip mode 600"
  assert_contains "$f" "v0.33.0" "nama memuat versi"
  printf 'rusak\n' >"$OW_APP/data/sesi.db"
  printf 'BIND_HOST=127.0.0.1\n' >"$OW_APP/.env"
  ow_backup_restore "$f" || _fail "restore harus sukses"
  assert_eq "$(cat "$OW_APP/data/sesi.db")" "sesi-asli" "data kembali"
  assert_contains "$(cat "$OW_APP/.env")" "BIND_HOST=0.0.0.0" ".env kembali"
  local moved; moved=$(ls -d "$OW_APP"/data.sebelum-restore-* 2>/dev/null | head -1)
  [[ -n "$moved" ]] || _fail "data lama harus disimpan di data.sebelum-restore-*"
  assert_eq "$(cat "$moved/sesi.db")" "rusak" "data lama utuh di folder cadangan"
}

t_backup_restore_uses_given_timestamp() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  local f; f=$(ow_backup_create)
  printf 'rusak\n' >"$OW_APP/data/sesi.db"
  ow_backup_restore "$f" "20990101-000000" || _fail "restore harus sukses"
  assert_eq "$(cat "$OW_APP/data.sebelum-restore-20990101-000000/sesi.db")" "rusak" "folder cadangan memakai timestamp yang diberikan"
  assert_file "$OW_APP/.env.sebelum-restore-20990101-000000" ".env lama disalin dengan timestamp yang sama"
}

t_backup_rotation_keeps_5() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  local i
  for i in 1 2 3 4 5 6 7; do ow_backup_create >/dev/null; done
  assert_eq "$(ow_backup_list | wc -l)" "5" "hanya 5 backup tersisa"
  local newest; newest=$(ow_backup_list | head -1)
  local oldest; oldest=$(ow_backup_list | tail -1)
  [[ "$newest" > "$oldest" ]] || _fail "daftar harus terbaru dulu"
}

t_backup_fails_without_env() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  rm -f "$OW_APP/.env"
  ow_backup_create >/dev/null 2>&1 && _fail "tanpa .env backup harus gagal"
  return 0
}

t_backup_valid_rejects_garbage() {
  _load_ops
  printf 'bukan arsip' >"$SB/sampah.tgz"
  ow_backup_valid "$SB/sampah.tgz" && _fail "sampah harus ditolak"
  ow_backup_valid "$SB/tidak-ada.tgz" && _fail "berkas tidak ada harus ditolak"
  mkdir -p "$SB/x/lain"; printf 'a' >"$SB/x/lain/f"
  tar czf "$SB/bukan-backup.tgz" -C "$SB/x" lain
  ow_backup_valid "$SB/bukan-backup.tgz" && _fail "arsip tanpa data/ dan .env harus ditolak"
  return 0
}

t_backup_valid_rejects_traversal() {
  _load_ops
  # arsip dengan anggota berjalur ".." (dibuat dengan python agar tar tidak membuangnya)
  python3 - "$SB/jahat.tgz" <<'PY'
import sys, tarfile, io
t = tarfile.open(sys.argv[1], "w:gz")
for name, data in (("data/f", b"x"), (".env", b"E=1\n"), ("data/../../evil", b"evil")):
    i = tarfile.TarInfo(name); i.size = len(data); t.addfile(i, io.BytesIO(data))
t.close()
PY
  tar tzf "$SB/jahat.tgz" | grep -q '\.\./' || _fail "prasyarat uji: arsip harus memuat jalur .."
  ow_backup_valid "$SB/jahat.tgz" && _fail "arsip dengan jalur .. harus ditolak"
  make_upstream; make_installed_app v0.33.0
  local f; f=$(ow_backup_create)
  ow_backup_valid "$f" || _fail "backup buatan sendiri harus valid"
}

t_fetch_repo_and_install_files() {
  _load_ops
  # repo palsu: lib asli + bin sederhana (bin/openwa asli dibuat & diuji di Task 6)
  mkdir -p "$SB/fake/lib" "$SB/fake/bin"
  cp "$REPO"/lib/*.sh "$SB/fake/lib/"; cp "$REPO/VERSION" "$SB/fake/"
  printf '#!/usr/bin/env bash\necho openwa palsu\n' >"$SB/fake/bin/openwa"
  printf '#!/usr/bin/env bash\nexec openwa update "$@"\n' >"$SB/fake/bin/updateopenwa"
  make_repo_tarball "$SB/fake"
  local d="$SB/dl" src
  mkdir -p "$d"
  src=$(ow_fetch_repo "$d") || _fail "ow_fetch_repo gagal"
  assert_file "$src/lib/common.sh" "lib ada di hasil unduhan"
  ow_install_files "$src" || _fail "ow_install_files gagal"
  [[ -x "$OW_BIN/openwa" ]] || _fail "openwa harus executable"
  [[ -x "$OW_BIN/updateopenwa" ]] || _fail "updateopenwa harus executable"
  assert_file "$OW_LIB/common.sh" "common.sh terpasang"
  assert_file "$OW_LIB/progress.sh" "progress.sh terpasang"
  assert_file "$OW_LIB/ops.sh" "ops.sh terpasang"
  assert_eq "$(tr -d '[:space:]' <"$OW_LIB/VERSION")" "$(tr -d '[:space:]' <"$REPO/VERSION")" "VERSION terpasang"
  assert_eq "$(conf_get REPO)" "ferdiptgnc/openwagnc" "conf mencatat repo"
}

t_fetch_repo_bad_tarball_fails() {
  _load_ops
  printf 'bukan tar' >"$SB/rusak.tar.gz"
  OW_TARBALL_URL="file://$SB/rusak.tar.gz"
  mkdir -p "$SB/dl"
  ow_fetch_repo "$SB/dl" >/dev/null 2>&1 && _fail "tarball rusak harus gagal"
  OW_TARBALL_URL="file://$SB/tidak-ada.tar.gz"
  ow_fetch_repo "$SB/dl" >/dev/null 2>&1 && _fail "URL tidak ada harus gagal"
  return 0
}

t_install_docker_writes_apt_source() {
  _load_ops
  ow_install_docker || _fail "ow_install_docker gagal"
  assert_file "$OW_KEYRING_DIR/docker.asc" "kunci GPG tersimpan"
  assert_file "$OW_APT_DIR/docker.list" "sumber apt ditulis"
  local l; l=$(cat "$OW_APT_DIR/docker.list")
  assert_contains "$l" "download.docker.com/linux/debian" "URL repo sesuai distro"
  assert_contains "$l" "trixie" "codename dari os-release"
  assert_contains "$l" "signed-by=$OW_KEYRING_DIR/docker.asc" "memakai keyring"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_contains "$c" "apt-get update" "apt update"
  assert_contains "$c" "docker-compose-plugin" "paket compose plugin dipasang"
  assert_contains "$c" "docker-ce" "paket docker-ce dipasang"
  assert_contains "$c" "systemctl enable --now docker" "layanan diaktifkan"
}

t_install_docker_ubuntu_codename() {
  _load_ops
  printf 'ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' >"$OW_OS_RELEASE"
  ow_install_docker || _fail "gagal"
  assert_contains "$(cat "$OW_APT_DIR/docker.list")" "download.docker.com/linux/ubuntu noble" "Ubuntu memakai codename noble"
}

t_install_docker_unsupported_os_fails() {
  _load_ops
  printf 'ID=alpine\nVERSION_ID=3.20\n' >"$OW_OS_RELEASE"
  ow_install_docker >/dev/null 2>&1 && _fail "OS tak didukung harus gagal"
  return 0
}

t_guard_units_written() {
  _load_ops
  ow_write_guard_units || _fail "ow_write_guard_units gagal"
  local t; t=$(cat "$OW_SYSTEMD/openwa-guard.timer")
  assert_contains "$t" "OnUnitActiveSec=2min" "interval 2 menit"
  assert_contains "$t" "OnBootSec=2min" "mulai 2 menit setelah boot"
  assert_contains "$(cat "$OW_SYSTEMD/openwa-guard.service")" "ExecStart=$OW_BIN/openwa guard" "service memanggil openwa guard"
  local c; c=$(cat "$MOCK_STATE/calls")
  assert_contains "$c" "systemctl daemon-reload" "daemon-reload"
  assert_contains "$c" "systemctl enable --now openwa-guard.timer" "timer diaktifkan"
}

t_url_list() {
  _load_ops
  OW_IPS="10.0.0.5 192.168.1.9" OW_PORT=2785 bash -c ". '$REPO/lib/common.sh'; . '$REPO/lib/ops.sh'; ow_url_list" >"$SB/urls"
  assert_contains "$(cat "$SB/urls")" "http://10.0.0.5:2785" "URL pertama"
  assert_contains "$(cat "$SB/urls")" "http://192.168.1.9:2785" "URL kedua"
  assert_not_contains "$(cat "$SB/urls")" "127.0.0.1" "tanpa loopback"
}

t_sync_port_follows_env() {
  _load_ops
  make_upstream; make_installed_app v0.33.0
  printf 'API_PORT=2999\n' >>"$OW_APP/.env"; env_set "$OW_APP/.env" API_PORT 2999
  # URL kustom (uji) tidak boleh ditimpa; URL bawaan harus mengikuti port
  ow_sync_port
  assert_eq "$OW_PORT" "2999" "port mengikuti .env"
  assert_contains "$OW_HEALTH_URL" "file://" "URL kustom tidak ditimpa"
  local r; r=$(env -i PATH="$PATH" OW_APP="$OW_APP" bash -c ". '$REPO/lib/common.sh'; . '$REPO/lib/ops.sh'; ow_sync_port; printf '%s %s' \"\$OW_HEALTH_URL\" \"\$OW_API_URL\"")
  assert_eq "$r" "http://127.0.0.1:2999/api/health/ready http://127.0.0.1:2999/api" "URL bawaan ikut port .env"
}

t_free_mb_real_df() {
  _load_ops
  local v; v=$(unset OW_FREE_MB; ow_free_mb)
  [[ "$v" =~ ^[0-9]+$ ]] && (( v > 0 )) || _fail "ow_free_mb harus mengembalikan angka MB > 0, dapat '$v'"
  assert_eq "$(OW_FREE_MB=1234 ow_free_mb)" "1234" "OW_FREE_MB menimpa (hook uji)"
}
