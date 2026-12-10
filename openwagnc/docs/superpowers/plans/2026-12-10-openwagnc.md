# openwagnc Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Repo bash yang memasang OpenWA di CT mana pun dengan satu `curl | bash` dan memberi perintah `openwa`/`updateopenwa`, dengan progress bar/status tahap di setiap proses panjang.

**Architecture:** `install.sh` (titik masuk) dan `bin/openwa` (CLI) memakai tiga library bash: `lib/common.sh` (path, log, helper), `lib/progress.sh` (mesin tahap + progress), `lib/ops.sh` (versi, health, backup, Docker, pemasangan berkas). Semua path dan URL bisa di-override lewat variabel `OW_*` sehingga seluruh alur diuji di sandbox dengan tiruan `docker`/`apt-get`/`systemctl` dan upstream git lokal.

**Tech Stack:** bash 5, git, curl, jq, tar, flock, systemd timer, Docker Compose v2; uji: skrip bash sendiri + shellcheck.

**Spec:** `docs/superpowers/specs/2026-12-10-openwagnc-design.md`

## Global Constraints

- Bahasa pesan untuk pengguna: Indonesia. Tanpa whiptail/dialog.
- Debian 12/13, Ubuntu 22.04/24.04, systemd, x86_64/aarch64, root. RAM minimal 2 GB (batas uji: < 1800 MB gagal), disk kosong minimal 8 GB (< 8000 MB gagal); `OW_FORCE=1` melewati.
- Pola OpenWA: `/opt/OpenWA`, `docker-compose.dev.yml`, container `openwa-api`, port 2785, `.env` memakai `BIND_HOST`, `API_PORT`, `TZ`; API key di `data/.api-key`.
- Health: `GET /api/health/ready` (bukan `/health`). Batas tunggu siap 180 detik.
- Bawaan: `BIND_HOST=0.0.0.0`, `TZ=Asia/Jakarta`; versi dari file `stable` (awal `v0.33.0`).
- Tag rilis valid hanya `^v[0-9]+\.[0-9]+\.[0-9]+$` (abaikan `sdk/go/v0.15.0`, `py-sdk-v0.15.0`).
- Backup: `$OW_BACKUP/openwa-<YYYYmmdd-HHMMSS>-<versi>.tgz` (isi `data/` dan `.env`), chmod 600, simpan 5 terakhir.
- Log `/var/log/openwa.log` (chmod 600); API key (`owa_k<digit>_...`) selalu disensor di log dan output.
- Tidak ada kode escape ANSI bila stdout bukan terminal atau `OW_NO_PROGRESS=1`.
- Penjaga: timer 2 menit, 3 kegagalan berturut-turut, maks 3 restart per jam.
- Semua skrip lolos `shellcheck -S warning`.

## Review Focus

1. API key bocor ke log/output progress/ringkasan (dites di Task 3 dan Task 5: key palsu `owa_k1_SECRETSECRETSECRET` tidak boleh muncul di `$OW_LOG` atau output kecuali `openwa key`).
2. File `stable` tidak terjangkau/ isinya bukan tag: update berhenti dengan pesan jelas dan tidak mengubah apa pun (Task 6).
3. Sumber daya di bawah minimum pada instalasi tanpa dialog: gagal cepat, kecuali `OW_FORCE=1` (Task 5).
4. Dua proses jalan bersamaan (update + update, atau guard saat update): yang kedua menolak; guard diam-diam melewati (Task 2, 5, 6, 7).
5. `restore` dengan arsip rusak/bukan backup openwa: ditolak sebelum OpenWA dihentikan (Task 7).

---

## File Structure

| Berkas | Tanggung jawab |
|---|---|
| `lib/common.sh` | default `OW_*`, log + sensor, pesan berwarna, helper `.env`/conf, validator, kunci (flock) |
| `lib/progress.sh` | mesin tahap bernomor + progress bar (TTY) / baris polos (non-TTY) |
| `lib/ops.sh` | versi, health, compose, backup/restore, unduh repo, pasang berkas, Docker, unit penjaga |
| `install.sh` | titik masuk curl, pra-cek, 10 tahap instalasi, `--check`, `--source` |
| `bin/openwa` | CLI subperintah |
| `bin/updateopenwa` | `exec openwa update "$@"` |
| `stable` | tag OpenWA yang diuji (`v0.33.0`) |
| `uji/run.sh`, `uji/lib.sh`, `uji/mocks/*`, `uji/test_*.sh` | harness, tiruan, uji |
| `README.md` | pasang, perintah, naikkan `stable`, keamanan |

---

### Task 1: Harness uji dan tiruan

**Files:**
- Create: `uji/run.sh`, `uji/lib.sh`, `uji/mocks/docker`, `uji/mocks/apt-get`, `uji/mocks/systemctl`, `uji/test_harness.sh`

**Interfaces:**
- Produces (`uji/lib.sh`): `sandbox_new` (buat folder sementara `$SB`, ekspor semua `OW_*` ke dalamnya, `PATH=uji/mocks:$PATH`, `OW_NO_PROGRESS=1`, `OW_SKIP_NET_CHECK=1`, `OW_HEALTH_URL=file://$SB/health`, `MOCK_STATE=$SB/mock`); `make_upstream` (repo git bare di `$SB/upstream.git` dengan `docker-compose.dev.yml`, `Dockerfile`, tag `v0.33.0 v0.34.0 v0.36.0 sdk/go/v0.15.0`, ekspor `OW_UPSTREAM`); `make_repo_tarball` (tarball repo openwagnc dengan satu folder teratas seperti codeload, ekspor `OW_TARBALL_URL=file://...`); `assert_eq A B msg`, `assert_contains HAYSTACK NEEDLE msg`, `assert_not_contains`, `assert_file PATH msg`, `assert_no_file`, `assert_rc EXPECT ACTUAL msg`, `run_cap CMD...` (isi `$OUT` dan `$RC`).
- Mock `docker`: `info`, `compose version` sukses; `compose ... build` (cetak 3 baris, exit 1 bila `MOCK_BUILD_FAIL=1`); `up -d` (buat `$MOCK_STATE/running`, tulis `data/.api-key` berisi `owa_k1_SECRETSECRETSECRET` jika belum ada, buat file health kecuali `MOCK_UNHEALTHY=1`); `stop`/`down` (hapus running + health); `start`/`restart` (pulihkan); `ps`; `logs`; `image prune`; `inspect`; tiap panggilan dicatat ke `$MOCK_STATE/calls`.
- Mock `apt-get`, `systemctl`: catat argumen ke `$MOCK_STATE/calls`, exit 0.

- [ ] **Step 1: Tulis uji harness** `uji/test_harness.sh` dengan `t_sandbox_isolated` (setelah `sandbox_new`, `$OW_APP` ada di bawah `$SB`, `which docker` menunjuk ke mock) dan `t_upstream_tags` (`git ls-remote --tags --refs "$OW_UPSTREAM"` memuat `v0.36.0`) dan `t_mock_docker_up_creates_health_and_key`.
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: GAGAL (berkas belum ada).
- [ ] **Step 3: Implementasikan** `uji/run.sh` (jalankan tiap `uji/test_*.sh`; tiap fungsi `t_*` di subshell, ringkasan `N lulus, M gagal`, exit ≠ 0 bila ada gagal), `uji/lib.sh`, dan tiga tiruan sesuai Interfaces.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: `3 lulus, 0 gagal`.
- [ ] **Step 5: Commit** `git add uji && git commit -m "uji: harness dan tiruan docker/apt-get/systemctl"`

### Task 2: lib/common.sh

**Files:**
- Create: `lib/common.sh`, `uji/test_common.sh`

**Interfaces:**
- Produces: variabel `OW_VERSION="1.0.0"` dan default (semua `: "${OW_X:=...}"`): `OW_REPO=ferdiptgnc/openwagnc`, `OW_BRANCH=main`, `OW_APP=/opt/OpenWA`, `OW_ETC=/etc/openwa`, `OW_CONF=$OW_ETC/openwa.conf`, `OW_VAR=/var/lib/openwa`, `OW_BACKUP=/var/backups/openwa`, `OW_BACKUP_KEEP=5`, `OW_LOG=/var/log/openwa.log`, `OW_LIB=/usr/local/lib/openwa`, `OW_BIN=/usr/local/bin`, `OW_SYSTEMD=/etc/systemd/system`, `OW_UPSTREAM=https://github.com/rmyndharis/OpenWA`, `OW_RAW=https://raw.githubusercontent.com`, `OW_COMPOSE=docker-compose.dev.yml`, `OW_CONTAINER=openwa-api`, `OW_PORT=2785`, `OW_BIND=0.0.0.0`, `OW_TZ=Asia/Jakarta`, `OW_HEALTH_URL=http://127.0.0.1:$OW_PORT/api/health/ready`, `OW_OS_RELEASE=/etc/os-release`.
- Produces: `ow_log MSG`, `say MSG`, `okp MSG`, `warnp MSG`, `errp MSG`, `skipp MSG` (awalan `[LEWAT]`), `die MSG` (exit 1), `ow_redact` (stdin→stdout, ganti `owa_k[0-9]+_[A-Za-z0-9_-]+` dengan `owa_k***` dan nilai `*KEY=`/`*TOKEN=`/`*SECRET=`), `ow_mask_key KEY` (→ `owa_k1_SE…ET` : 8 awal + `…` + 2 akhir), `env_get FILE KEY`, `env_set FILE KEY VALUE` (ganti baris `KEY=` atau tambah; buat file chmod 600), `conf_get KEY [DEFAULT]`, `conf_set KEY VALUE` (pada `$OW_CONF`), `valid_port N`, `valid_tag T`, `valid_tz TZ`, `fmt_dur SECONDS` (→ `MM:SS`), `ow_need_root`, `ow_lock` (flock non-blocking pada `$OW_VAR/openwa.lock` di fd 9; gagal → `die "Proses lain sedang berjalan (update/backup/restart). Coba lagi sebentar lagi."`).

- [ ] **Step 1: Tulis uji** `t_redact_masks_api_key` (input `key=owa_k1_SECRETSECRETSECRET` → output tidak memuat `SECRETSECRET`), `t_mask_key_shape`, `t_env_set_idempotent` (dua kali `env_set f BIND_HOST 0.0.0.0` → satu baris; nilai lain terjaga; mode 600), `t_env_get_missing_empty`, `t_valid_tag` (`v0.33.0` ok; `0.33.0`, `sdk/go/v0.15.0`, `v1.2` ditolak), `t_fmt_dur` (`75`→`01:15`), `t_lock_second_instance_dies` (proses kedua `ow_lock` saat pertama memegang → rc≠0 dengan pesan "Proses lain").
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: tujuh gagal baru.
- [ ] **Step 3: Implementasikan** `lib/common.sh` sesuai Interfaces; `ow_log` menulis `[YYYY-mm-dd HH:MM:SS] pesan` ke `$OW_LOG` lewat `ow_redact`; warna hanya bila `[[ -t 1 ]]`.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus.
- [ ] **Step 5: Commit** `git add lib/common.sh uji && git commit -m "lib: common.sh (path, log, sensor, env, lock)"`

### Task 3: lib/progress.sh (mesin progress)

**Files:**
- Create: `lib/progress.sh`, `uji/test_progress.sh`

**Interfaces:**
- Consumes: `fmt_dur`, `ow_log`, `ow_redact`, `okp`, `skipp`, `errp` dari Task 2.
- Produces: `pr_plan "W1 W2 ... WN" "Judul operasi"` (set jumlah tahap dan bobot, cetak judul, mulai waktu; mode TTY bila `[[ -t 1 ]]` dan `OW_NO_PROGRESS!=1`), `pr_stage "Judul"` (maju satu tahap; cetak `[n/N] Judul  (total P% · MM:SS)`), `pr_run EXPECT_DETIK "Status" CMD...` (jalankan CMD di latar, output ke `$OW_LOG`; kembalikan rc CMD; satu `pr_run` per tahap), `pr_ok "Pesan"`, `pr_skip "Alasan"` (cetak `[LEWAT] alasan`, persen total maju), `pr_fail "Pesan" ["Saran"]` (cetak `[GAGAL] pesan`, tiga baris log terakhir yang disensor, `Log: $OW_LOG`, saran; tidak exit), `pr_finish "Pesan"` (100% + total waktu). Kenop uji: `OW_PROGRESS_TICK` (detik antar redraw; bawaan 0.2 TTY/1 polos), `OW_HEARTBEAT` (bawaan 30).
- Mode TTY: tiga baris yang digambar ulang (`█░` bar + persen + `MM:SS` + spinner; status tahap; `› baris log terakhir`), kurva `p = from + (to-from)*t/(t+EXPECT)` tidak pernah mencapai `to` sebelum selesai; kursor disembunyikan dan dipulihkan, juga saat INT/TERM.
- Mode polos: tanpa ESC; `  ... Status` saat mulai; `  masih berjalan MM:SS · <log terakhir>` tiap `OW_HEARTBEAT` detik.

- [ ] **Step 1: Tulis uji** (semua dengan `OW_PROGRESS_TICK=0.05`, `OW_HEARTBEAT=1`): `t_plain_stage_lines` (`pr_plan "1 1" "Uji"`, dua `pr_stage`; output memuat `[1/2]`, `[2/2]`, `100%`, tanpa karakter ESC `\x1b`), `t_plain_heartbeat` (`pr_run 5 "Tidur" sleep 3` → output memuat `masih berjalan`), `t_skip_shows_lewat` (output memuat `[LEWAT] sudah ada`), `t_run_returns_rc` (`pr_run 1 x false` → rc 1), `t_fail_shows_last_log_and_hint` (perintah menulis `kesalahan XYZ` lalu exit 1; `pr_fail` memuat `kesalahan XYZ`, `Log:` dan saran), `t_secret_never_in_output` (perintah mencetak `owa_k1_SECRETSECRETSECRET`; `$OUT` dan isi `$OW_LOG` tidak memuat `SECRETSECRET`), `t_tty_mode_draws_bar` (jalankan lewat `script -qec` agar pty; output memuat `█`, `%`, dan `\x1b[?25h` di akhir).
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: tujuh gagal.
- [ ] **Step 3: Implementasikan** `lib/progress.sh`; bobot tahap menentukan jendela persen `[from,to]` tiap tahap; log terakhir dibaca dari offset `$OW_LOG` saat `pr_run` mulai.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus. Lihat juga tampilan nyata: `script -qec 'bash -c ". lib/common.sh; . lib/progress.sh; ..."' /dev/null` dan periksa bar.
- [ ] **Step 5: Commit** `git add lib/progress.sh uji && git commit -m "lib: mesin progress (TTY + polos), sensor rahasia"`

### Task 4: lib/ops.sh

**Files:**
- Create: `lib/ops.sh`, `stable` (isi `v0.33.0`), `uji/test_ops.sh`

**Interfaces:**
- Consumes: Task 2 (path, `env_*`, `valid_tag`, `ow_redact`, `ow_lock`), tiruan Task 1.
- Produces:
  - `ow_compose ARGS...` → `(cd "$OW_APP" && docker compose -f "$OW_COMPOSE" ARGS...)`
  - `ow_installed_version` → tag (`git -C "$OW_APP" describe --tags --match 'v[0-9]*'`) atau kosong
  - `ow_stable_version` → isi `$OW_STABLE_FILE` bila diset, selain itu `curl -fsSL --retry 3 "$OW_RAW/$OW_REPO/$OW_BRANCH/stable"`; rc≠0 bila gagal atau bukan `valid_tag`
  - `ow_latest_version` → tag rilis terbaru dari `git ls-remote --tags --refs "$OW_UPSTREAM"` (filter `^refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$`, urut `sort -V`)
  - `ow_resolve_target EXPLICIT LATEST_FLAG` → `EXPLICIT` (setelah normalisasi awalan `v` + `valid_tag`) | `ow_latest_version` bila `LATEST_FLAG=1` | `ow_stable_version`
  - `ow_health_ok` → rc 0 bila `curl -fs --max-time 5 "$OW_HEALTH_URL"` sukses
  - `ow_wait_ready TIMEOUT_DETIK` → rc 0 bila siap sebelum batas, polling tiap 2 detik (`OW_POLL` untuk uji)
  - `ow_api_key` → isi `$OW_APP/data/.api-key` (kosong bila tidak ada)
  - `ow_backup_create` → cetak path berkas; arsip `data/` + `.env` dengan `tar czf`, chmod 600, lalu `ow_backup_rotate`
  - `ow_backup_rotate` → sisakan `$OW_BACKUP_KEEP` terbaru (nama `openwa-*.tgz`)
  - `ow_backup_list` → path terurut terbaru dulu
  - `ow_backup_valid FILE` → rc 0 bila arsip terbaca dan memuat `data/` serta `.env`
  - `ow_backup_restore FILE` → pindahkan `data` ke `data.sebelum-restore-<ts>`, ekstrak arsip ke `$OW_APP`
  - `ow_fetch_repo DESTDIR` → unduh `${OW_TARBALL_URL:-https://codeload.github.com/$OW_REPO/tar.gz/refs/heads/$OW_BRANCH}` (retry 5 kali, jeda acak `0..OW_JITTER` detik), ekstrak, cetak path folder hasil
  - `ow_install_files SRC` → salin `lib/*.sh` ke `$OW_LIB`, `bin/openwa` dan `bin/updateopenwa` ke `$OW_BIN` (mode 755), tulis `$OW_LIB/VERSION`, `conf_set REPO/BRANCH`
  - `ow_install_docker` → metode apt repo resmi Docker memakai `$OW_OS_RELEASE`, kunci ke `$OW_KEYRING_DIR/docker.asc` dan sumber ke `$OW_APT_DIR/docker.list` (keduanya bisa di-override), paket `docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin`, `systemctl enable --now docker`
  - `ow_write_guard_units` → tulis `openwa-guard.service` dan `openwa-guard.timer` (`OnBootSec=2min`, `OnUnitActiveSec=2min`) ke `$OW_SYSTEMD`, `systemctl daemon-reload`, `systemctl enable --now openwa-guard.timer`
  - `ow_url_list` → satu URL `http://IP:PORT` per alamat IPv4 non-loopback

- [ ] **Step 1: Tulis uji** (`sandbox_new`, `make_upstream`): `t_latest_ignores_sdk_tags` (→ `v0.36.0`), `t_resolve_explicit_normalizes` (`0.34.0` → `v0.34.0`), `t_resolve_stable_from_file` (`OW_STABLE_FILE` berisi `v0.33.0`), `t_stable_unreachable_fails` (`OW_RAW=file:///tidak-ada` → rc≠0), `t_stable_invalid_content_fails` (isi `bukan-tag` → rc≠0), `t_health_and_wait` (tanpa file health `ow_wait_ready 1` rc≠0; dengan file rc 0), `t_backup_roundtrip` (buat `data/x` dan `.env`; backup; ubah; restore; isi kembali; `data.sebelum-restore-*` ada), `t_backup_rotation_keeps_5` (7 backup → 5), `t_backup_valid_rejects_garbage`, `t_fetch_repo_and_install_files` (tarball Task 1 → `openwa` dan `updateopenwa` executable di `$OW_BIN`, `VERSION` ada), `t_install_docker_writes_apt_source` (os-release palsu debian/bookworm → `docker.list` memuat `download.docker.com/linux/debian` dan `bookworm`; log tiruan memuat `docker-compose-plugin`), `t_guard_units_written` (`openwa-guard.timer` memuat `OnUnitActiveSec=2min`).
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: gagal baru.
- [ ] **Step 3: Implementasikan** `lib/ops.sh` sesuai Interfaces; tulis `stable`.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus.
- [ ] **Step 5: Commit** `git add lib/ops.sh stable uji && git commit -m "lib: ops.sh (versi, health, backup, docker, unit penjaga)"`

### Task 5: install.sh

**Files:**
- Create: `install.sh`, `uji/test_install.sh`

**Interfaces:**
- Consumes: semua fungsi Task 2-4.
- Produces: skrip yang bisa dijalankan via `curl | bash` (semua logika dalam fungsi, `main "$@"` di baris terakhir). Opsi: `--check`, `--source DIR`, `--repo OWNER/REPO`, `--branch B`, `--version`, `--help`. Variabel: `OW_VERSION_PIN` (paksa tag, mengalahkan `stable`), `OW_PORT`, `OW_BIND`, `OW_TZ`, `OW_FORCE`, `OW_NO_PROGRESS`, `OW_JITTER`, `OW_SKIP_NET_CHECK`.
- Sepuluh tahap, bobot `"3 10 20 2 10 2 40 10 2 1"`: 1 Pemeriksaan sistem, 2 Paket dasar, 3 Docker, 4 Program openwagnc, 5 Unduh OpenWA, 6 Konfigurasi `.env`, 7 Build image, 8 Jalankan dan tunggu siap, 9 Penjaga, 10 Ringkasan.
- Aturan lewati (idempoten): tahap 2 bila `curl git jq tar flock` ada; tahap 3 bila `docker compose version` sukses; tahap 5 bila `$OW_APP/.git` dan `$OW_APP/$OW_COMPOSE` ada (versi terpasang dicantumkan); tahap 6 hanya menambah kunci yang belum ada (nilai `.env` yang ada tidak ditimpa); tahap 7 bila container `$OW_CONTAINER` sudah ada; tahap 8 bila `ow_health_ok` sudah sukses (tidak di-restart).
- Ringkasan: URL, versi, lokasi log, `API key: ` dalam bentuk tersensor (`ow_mask_key`) dan petunjuk `openwa key`, daftar perintah; menulis `$OW_ETC/INSTALL-INFO.txt` (chmod 600, tanpa key).
- `--check`: cetak sepuluh tahap dengan `akan dijalankan` atau `dilewati (alasan)`, `(--check: tidak ada yang diubah)`, tanpa membuat berkas apa pun.

- [ ] **Step 1: Tulis uji** (`OW_STABLE_FILE=$SB/stable` berisi `v0.33.0`, `make_upstream`, `make_repo_tarball`; jalankan `bash install.sh --source "$REPO"` kecuali dinyatakan lain): `t_fresh_install_all_stages` (rc 0; output memuat `[1/10]` … `[10/10]` dan `100%`; `git -C $OW_APP describe --tags` = `v0.33.0`; `$OW_BIN/openwa` dan `updateopenwa` ada; `.env` memuat `BIND_HOST=0.0.0.0`, `API_PORT=2785`, `TZ=Asia/Jakarta`; `openwa-guard.timer` ada; `$MOCK_STATE/calls` memuat `compose -f docker-compose.dev.yml up -d`), `t_install_never_leaks_key` (`SECRETSECRET` tidak ada di `$OUT`, `$OW_LOG`, `INSTALL-INFO.txt`), `t_second_run_is_idempotent` (jalankan dua kali; kali kedua output memuat `[LEWAT]` untuk tahap 5, 7, 8; tidak ada panggilan `up` baru; `.env` kustom `BIND_HOST=127.0.0.1` yang ditulis sebelum run kedua tetap utuh; `data/` tidak berubah), `t_check_changes_nothing` (`--check` pada sandbox kosong: rc 0, `$OW_APP`, `$OW_BIN/openwa`, `$OW_LOG` tidak dibuat; output memuat `akan dijalankan`), `t_adopt_existing_openwa` (buat `$OW_APP` hasil clone + container tiruan berjalan + health; install → tahap 5/7/8 `[LEWAT]`, data/.api-key tidak berubah, tak ada `build`/`up`), `t_curl_pipe_mode` (`cat install.sh | bash -s --` dengan `OW_TARBALL_URL`; rc 0), `t_low_resources_fails_unless_forced` (`OW_MEMINFO` palsu 1 GB → rc≠0 pesan memuat `RAM`; dengan `OW_FORCE=1` rc 0), `t_build_failure_message` (`MOCK_BUILD_FAIL=1` → rc≠0, output memuat `[GAGAL]`, `Log:`, dan saran), `t_unhealthy_after_start` (`MOCK_UNHEALTHY=1` dan `OW_READY_TIMEOUT=2` → rc≠0 dengan saran `docker logs openwa-api`), `t_lock_blocks_second_install`, `t_nesting_hint_on_compose_failure` (tiruan `up` gagal → saran menyebut `Nesting` di Proxmox).
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: gagal baru.
- [ ] **Step 3: Implementasikan** `install.sh`; pra-cek: root (`ow_need_root`), OS (`$OW_OS_RELEASE`), arsitektur, RAM (`OW_MEMINFO` default `/proc/meminfo`), disk, systemd, internet (`getent hosts github.com`, dilewati bila `OW_SKIP_NET_CHECK=1`); `OW_READY_TIMEOUT` default 180.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus.
- [ ] **Step 5: Commit** `git add install.sh uji && git commit -m "install.sh: instalasi satu perintah, idempoten, --check"`

### Task 6: bin/openwa — update, check, self-update, updateopenwa

**Files:**
- Create: `bin/openwa`, `bin/updateopenwa`, `uji/test_update.sh`

**Interfaces:**
- Consumes: Task 2-4; `$OW_LIB` default `/usr/local/lib/openwa` (diganti lewat `OW_LIB` saat diuji).
- Produces: `bin/openwa` dengan `main "$@"` dispatch ke `cmd_<nama>`; di task ini: `cmd_update ARGS` (`[vX.Y.Z] [--latest] [--check] [--force]`), `cmd_check` (= `update --check`), `cmd_self_update`, `cmd_help`, `cmd_version`. `bin/updateopenwa` = `exec openwa update "$@"`.
- `cmd_update`, tahap `"3 5 45 10 10 20 2"`: 1 Cek versi dan pra-cek, 2 Ambil kode, 3 Build image baru (OpenWA lama masih jalan), 4 Hentikan dan backup, 5 Jalankan versi baru, 6 Tunggu siap, 7 Bersih-bersih. Sudah di target dan tanpa `--force` → cetak `Sudah di vX` dan rc 0 sebelum progress. `--check` → cetak terpasang/stable/terbaru-upstream dan apakah ada pembaruan, tanpa mengubah. Pra-cek menolak: `$OW_APP/.git` tidak ada, file terlacak git berubah, disk < 3000 MB, Docker mati, `.env` tidak ada. Build gagal → `git checkout` kembali ke SHA awal, container lama tetap berjalan. Backup gagal → `start` lagi, kode dikembalikan, batal. Tidak sehat → cetak log container dan perintah rollback persis (checkout tag lama, `down`, pindahkan `data`, ekstrak backup, `up -d --build`), rc 1. Sukses → cetak `SELESAI: vA -> vB`.
- `cmd_self_update`, tahap `"30 10 5"`: Unduh repo (`ow_fetch_repo`), Pasang program (`ow_install_files`), Verifikasi (`openwa version`).

- [ ] **Step 1: Tulis uji** (sandbox terpasang: jalankan `install.sh` seperti Task 5 lalu `export OW_LIB=$REPO/lib`; `OW_STABLE_FILE=$SB/stable`): `t_update_to_new_stable` (ubah `stable` ke `v0.34.0` → rc 0; `describe --tags` = `v0.34.0`; satu backup baru di `$OW_BACKUP` memuat `data/` dan `.env`; output memuat `[1/7]`…`[7/7]` dan `SELESAI: v0.33.0 -> v0.34.0`), `t_update_latest_flag` (`--latest` → `v0.36.0`), `t_update_explicit_version` (`0.34.0`), `t_update_same_version_noop` (output memuat `Sudah di v0.33.0`, tak ada panggilan `build`), `t_update_force_rebuilds`, `t_update_stable_unreachable_changes_nothing` (`OW_STABLE_FILE=/tidak-ada` → rc≠0; tag tetap; tak ada backup baru; pesan menyebut `stable`), `t_update_build_failure_keeps_old` (`MOCK_BUILD_FAIL=1` → rc≠0; tag kembali `v0.33.0`; tak ada panggilan `stop`), `t_update_unhealthy_prints_rollback` (`MOCK_UNHEALTHY=1`, `OW_READY_TIMEOUT=2` → rc≠0; output memuat `git checkout -q` dan nama berkas backup), `t_update_refuses_dirty_tree` (ubah file terlacak → rc≠0, pesan `perubahan lokal`), `t_update_check_changes_nothing`, `t_update_lock` (dua proses sekaligus → yang kedua `Proses lain`), `t_update_never_leaks_key`, `t_updateopenwa_wrapper_equals_update`, `t_self_update_reinstalls_files` (ubah `VERSION` di repo sumber ke `1.0.1`; `openwa version` memuat `1.0.1`).
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: gagal baru.
- [ ] **Step 3: Implementasikan** `bin/openwa` (bagian ini) dan `bin/updateopenwa` (`chmod +x`).
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus.
- [ ] **Step 5: Commit** `git add bin uji && git commit -m "openwa: update/check/self-update dan pintasan updateopenwa"`

### Task 7: bin/openwa — perintah harian dan penjaga

**Files:**
- Modify: `bin/openwa`
- Create: `uji/test_cli.sh`

**Interfaces:**
- Consumes: Task 2-6.
- Produces: `cmd_status`, `cmd_info`, `cmd_key`, `cmd_start`, `cmd_stop`, `cmd_restart`, `cmd_logs [-f] [N]`, `cmd_backup [--live]`, `cmd_restore FILE`, `cmd_backups`, `cmd_doctor`, `cmd_guard`, `cmd_uninstall [--yes] [--purge]`.
- `status`: baris berlabel Versi terpasang, Versi stable, Container (running/healthy), Siap (ya/tidak), Alamat, Sesi WhatsApp (`GET /api/sessions` dengan `X-API-Key`, hitung dengan `jq`; `-` bila tidak bisa), Disk kosong, Backup terakhir, Penjaga (aktif/tidak). Tidak pernah mencetak key.
- `info`: alamat, versi, lokasi data/log/backup, key tersensor. `key`: key lengkap (satu-satunya tempat).
- `start|stop|restart`: progress dengan tahap (Hentikan / Jalankan / Tunggu siap), lewat `ow_lock`.
- `backup`: tahap `"2 5 2"` Hentikan sementara, Backup data, Jalankan lagi dan tunggu siap (`--live` melewati stop dan start); cetak path.
- `restore FILE`: `ow_backup_valid` dulu (tidak valid → tolak sebelum stop); tahap Validasi, Hentikan, Pulihkan, Jalankan dan tunggu siap.
- `doctor`: daftar `[ OK ]/[WARN]/[GAGAL]` untuk root, OS, RAM, disk, Docker, container, siap, port mendengar, DNS GitHub, `stable` terbaca, tree git bersih, timer penjaga; rc = jumlah GAGAL.
- `guard`: `flock -n` pada lock yang sama (sibuk → exit 0 diam); `ow_health_ok` sukses → reset penghitung di `$OW_VAR/guard.fail`; gagal → naikkan; mencapai 3 dan restart per jam < 3 (catatan jam di `$OW_VAR/guard.restarts`) → `ow_compose restart` + `ow_log`; selain itu hanya catat.
- `uninstall`: tanpa `--yes` minta ketik `ya`; `compose down`, hapus unit penjaga, `openwa`, `updateopenwa`, `$OW_LIB`, `$OW_ETC`; `$OW_APP` dan backup tetap kecuali `--purge`.

- [ ] **Step 1: Tulis uji** (sandbox terpasang): `t_status_fields` (memuat `Versi terpasang`, `v0.33.0`, `Siap`, `ya`; tak memuat `SECRETSECRET`), `t_status_when_down` (setelah `stop`: `Siap` + `tidak`), `t_info_masks_key_and_key_prints_full`, `t_restart_shows_stages_and_waits` (output memuat `[1/3]`; panggilan `restart` atau `stop` lalu `start` tercatat), `t_stop_then_start`, `t_backup_creates_archive_and_restarts` (arsip valid; `running` ada lagi), `t_backup_live_skips_stop`, `t_restore_roundtrip` (ubah data; restore; data kembali; `data.sebelum-restore-*` ada), `t_restore_rejects_garbage_before_stop` (rc≠0; tak ada panggilan `stop`), `t_doctor_all_ok_and_counts_failures` (rc 0; dengan `MOCK_STATE` tanpa `running` → rc≥1 dan `[GAGAL]`), `t_guard_restarts_after_three_failures` (hapus health; tiga kali `openwa guard` → `restart` tercatat tepat sekali; sebelum ketiga tidak), `t_guard_limit_three_per_hour` (empat siklus gagal berurutan → maksimal 3 `restart`), `t_guard_resets_counter_on_success`, `t_guard_skips_when_locked` (lock dipegang → rc 0 dan tak ada restart), `t_uninstall_keeps_data` (`--yes`: `openwa` hilang, `$OW_APP/data` ada), `t_uninstall_purge_removes_data`, `t_logs_passthrough` (memanggil `docker logs --tail 50 openwa-api` pada tiruan).
- [ ] **Step 2: Jalankan** `bash uji/run.sh` → Expected: gagal baru.
- [ ] **Step 3: Implementasikan** perintah di `bin/openwa`; perintah tak dikenal → pesan + `openwa help`, rc 2.
- [ ] **Step 4: Jalankan** `bash uji/run.sh` → Expected: semua lulus.
- [ ] **Step 5: Commit** `git add bin uji && git commit -m "openwa: status, restart, backup/restore, doctor, penjaga, uninstall"`

### Task 8: README, shellcheck, verifikasi akhir

**Files:**
- Create: `README.md`, `uji/test_lint.sh`

**Interfaces:**
- Consumes: seluruh repo.
- Produces: README (pasang satu perintah memakai `https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh`, variabel opsi, daftar perintah, cara menaikkan `stable`, uji di satu CT lalu ubah `stable`, kebijakan keamanan: key root-only, bind LAN, API key OpenWA, nesting Docker di Proxmox, rate limit GitHub dan `OW_JITTER`, struktur repo, cara menjalankan uji); `uji/test_lint.sh` dengan `t_shellcheck_clean` (`shellcheck -S warning install.sh bin/openwa bin/updateopenwa lib/*.sh uji/run.sh uji/lib.sh uji/mocks/*`) dan `t_scripts_have_bash_n` (`bash -n` semua).

- [ ] **Step 1: Tulis uji lint** lalu jalankan `bash uji/run.sh` → perbaiki semua temuan shellcheck di berkas Task 1-7.
- [ ] **Step 2: Tulis README**; periksa semua perintah di README ada di `openwa help`.
- [ ] **Step 3: Verifikasi akhir:** `bash uji/run.sh` → `0 gagal`; jalankan satu install tiruan di pty (`script -qec`) dan simpan tangkapan tampilannya untuk pengguna; periksa `git status` bersih.
- [ ] **Step 4: Commit** `git add -A && git commit -m "README, lint, verifikasi akhir"`
