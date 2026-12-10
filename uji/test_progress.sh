# shellcheck shell=bash
# Uji lib/progress.sh (mesin progress: mode polos dan mode terminal)

# _prog SNIPPET: jalankan potongan skrip dengan common+progress di bash baru (mode polos dari sandbox)
_prog() {
  run_cap bash -c ". '$REPO/lib/common.sh'; . '$REPO/lib/progress.sh'; $1"
}

t_plain_stage_lines() {
  sandbox_new
  _prog 'pr_plan "1 1" "Uji Judul"; pr_stage "Satu"; pr_ok "a"; pr_stage "Dua"; pr_ok "b"; pr_finish "Selesai semua"'
  assert_rc 0 "$RC" "rc 0"
  assert_contains "$OUT" "Uji Judul" "judul operasi"
  assert_contains "$OUT" "[1/2] Satu" "tahap 1"
  assert_contains "$OUT" "[2/2] Dua" "tahap 2"
  assert_contains "$OUT" "100%" "persen akhir"
  assert_contains "$OUT" "Selesai semua" "pesan akhir"
  [[ "$OUT" != *$'\e'* ]] || _fail "mode polos tidak boleh memuat kode escape"
}

t_plain_stage_percent_follows_weights() {
  sandbox_new
  _prog 'pr_plan "1 3" "Bobot"; pr_stage "A"; pr_ok "a"; pr_stage "B"; pr_ok "b"'
  assert_contains "$OUT" "[1/2] A  (total 0%" "tahap 1 mulai 0%"
  assert_contains "$OUT" "[2/2] B  (total 25%" "tahap 2 mulai 25% (bobot 1 dari 4)"
}

t_plain_heartbeat() {
  sandbox_new
  _prog 'pr_plan "1" "Hb"; pr_stage "Lama"; pr_run 5 "Menunggu sesuatu" sleep 3; pr_ok "ok"'
  assert_contains "$OUT" "Menunggu sesuatu" "status pr_run tampil"
  assert_contains "$OUT" "masih berjalan" "kabar berkala saat lama"
}

t_skip_shows_lewat() {
  sandbox_new
  _prog 'pr_plan "1" "Lewat"; pr_stage "Docker"; pr_skip "sudah ada"'
  assert_contains "$OUT" "[LEWAT] sudah ada" "tahap dilewati terlihat"
}

t_run_returns_rc() {
  sandbox_new
  _prog 'pr_plan "1" "Rc"; pr_stage "x"; pr_run 1 "gagal" false; echo "rc=$?"; pr_run 1 "bisa" true; echo "rc=$?"'
  assert_contains "$OUT" "rc=1" "rc perintah gagal diteruskan"
  assert_contains "$OUT" "rc=0" "rc perintah sukses diteruskan"
}

t_run_keeps_stdin_for_caller() {
  sandbox_new
  OUT=$(printf 'sisa-stdin\n' | bash -c ". '$REPO/lib/common.sh'; . '$REPO/lib/progress.sh'; pr_plan 1 x; pr_stage s; pr_run 1 'baca' bash -c 'cat >/dev/null; echo jalan >\"$SB/sudah-jalan\"'; cat" 2>&1)
  assert_file "$SB/sudah-jalan" "perintah pr_run benar-benar dijalankan"
  assert_contains "$OUT" "sisa-stdin" "pr_run tidak boleh menelan stdin pemanggil (penting untuk curl | bash)"
}

t_fail_shows_last_log_and_hint() {
  sandbox_new
  _prog 'pr_plan "1" "Gagal"; pr_stage "Build"; pr_run 1 "Membangun" bash -c "echo baris-awal; echo kesalahan XYZ >&2; exit 1" || pr_fail "Build gagal" "Coba: openwa doctor"'
  assert_contains "$OUT" "[GAGAL] Build gagal" "pesan gagal"
  assert_contains "$OUT" "kesalahan XYZ" "baris log terakhir ditampilkan"
  assert_contains "$OUT" "Log: $OW_LOG" "lokasi log"
  assert_contains "$OUT" "Saran: Coba: openwa doctor" "saran langkah berikutnya"
}

t_secret_never_in_output() {
  sandbox_new
  _prog 'pr_plan "1" "Rahasia"; pr_stage "Cetak"; pr_run 1 "Mencetak" bash -c "echo kunci=owa_k1_SECRETSECRETSECRET; echo API_KEY=abc123xyz; exit 1" || pr_fail "gagal"'
  assert_contains "$OUT" "[GAGAL] gagal" "pr_fail berjalan"
  assert_contains "$(cat "$OW_LOG")" "owa_k***" "log memuat versi tersensor"
  assert_not_contains "$OUT" "SECRETSECRET" "key tidak di output"
  assert_not_contains "$OUT" "abc123xyz" "nilai *_KEY tidak di output"
  assert_not_contains "$(cat "$OW_LOG")" "SECRETSECRET" "key tidak di log"
  assert_not_contains "$(cat "$OW_LOG")" "abc123xyz" "nilai *_KEY tidak di log"
}

t_tty_mode_draws_bar() {
  command -v script >/dev/null || { echo "script tidak ada, dilewati"; return 0; }
  sandbox_new
  local out
  out=$(OW_NO_PROGRESS=0 COLUMNS=80 TERM=xterm script -qec "bash -c \". '$REPO/lib/common.sh'; . '$REPO/lib/progress.sh'; pr_plan '1 3' 'Judul TTY'; pr_stage 'Tahap satu'; pr_run 2 'Sedang bekerja' bash -c 'echo baris-log-terakhir; sleep 1.2'; pr_ok 'beres'; pr_finish 'Semua selesai'\"" /dev/null 2>&1)
  assert_contains "$out" "█" "bar terisi tergambar"
  assert_contains "$out" "░" "bar kosong tergambar"
  assert_contains "$out" "%" "persen tampil"
  assert_contains "$out" "Sedang bekerja" "status tampil"
  assert_contains "$out" "baris-log-terakhir" "baris log terakhir tampil"
  assert_contains "$out" $'\e[?25l' "kursor disembunyikan saat menggambar"
  assert_contains "$out" $'\e[?25h' "kursor dipulihkan di akhir"
  assert_contains "$out" "100%" "100% di akhir"
}

t_tty_fail_restores_cursor() {
  command -v script >/dev/null || { echo "script tidak ada, dilewati"; return 0; }
  sandbox_new
  local out
  out=$(OW_NO_PROGRESS=0 COLUMNS=80 TERM=xterm script -qec "bash -c \". '$REPO/lib/common.sh'; . '$REPO/lib/progress.sh'; pr_plan '1' 'TTY gagal'; pr_stage 'Tahap'; pr_run 2 'Bekerja' bash -c 'sleep 0.5; echo penyebab-rusak; exit 3' || pr_fail 'Tahap rusak' 'Cek log'\"" /dev/null 2>&1)
  assert_contains "$out" "[GAGAL]" "gagal ditampilkan"
  assert_contains "$out" "penyebab-rusak" "log terakhir ditampilkan"
  assert_contains "$out" $'\e[?25h' "kursor dipulihkan setelah gagal"
}

t_lastline_visible_while_running() {
  sandbox_new
  # baris log harus tampil SAAT perintah masih jalan (bukan baru setelah selesai):
  # kabar berkala pada detik ke-1 harus sudah memuat baris yang dicetak di awal.
  _prog 'pr_plan "1" "Live"; pr_stage "Lama"; pr_run 5 "Bekerja" bash -c "echo baris-awal-live; sleep 2.6"; pr_ok "ok"'
  local first_hb; first_hb=$(grep -m1 "masih berjalan" <<<"$OUT")
  assert_contains "$first_hb" "baris-awal-live" "kabar berkala pertama memuat baris log terbaru"
}
