# openwagnc — Installer & alat kelola OpenWA untuk banyak CT

Tanggal: 2026-12-10 · Pemilik: GeEnCe (GNC) · Status: disetujui pengguna (konsep), dibangun di sandbox

## Maksud dan alasan

GeEnCe akan menjalankan OpenWA (WhatsApp API gateway, `rmyndharis/OpenWA`) di banyak
CT/VM Linux, sampai ribuan. Memasang dan merawatnya satu per satu lewat konsol tidak
masuk akal. Repo ini membuat dua hal sederhana:

1. **Satu perintah `curl`** di CT mana pun memasang semuanya sampai OpenWA berjalan.
2. **Perintah pendek di CT** (`updateopenwa`, `openwa status`, `openwa restart`, dst.)
   untuk pekerjaan harian, supaya tidak ada yang perlu mengingat perintah Docker.

Pola repo + `curl | bash` mengikuti `kantoraignc`, tetapi repo ini terpisah dan tidak
berbagi kode dengannya.

Permintaan tambahan pengguna: **semua proses panjang harus selalu menampilkan progress
bar atau status**, supaya orang di depan CT tahu sedang sampai tahap apa.

## Tujuan

- Instalasi tanpa dialog dan tanpa pertanyaan; aman dijalankan ulang (idempoten) dan
  mengenali OpenWA yang sudah ada tanpa menyentuh data (contoh: CT106).
- Update yang aman: build dulu selagi OpenWA lama masih jalan, backup data dan `.env`,
  baru ganti; petunjuk rollback jika gagal.
- Versi OpenWA dikendalikan dari satu tempat: file `stable` di repo.
- Progress bar + status tahap di install, update, backup, restore, restart, self-update.
- Perintah harian: status, start, stop, restart, logs, update, check, backup, restore,
  info, key, doctor, self-update, uninstall, version.
- Penjaga ringan (timer systemd) yang me-restart OpenWA yang macet.

## Bukan tujuan

- Tidak ada dialog/whiptail, portal web, branding, notifikasi Telegram, Cloudflare Tunnel.
- Tidak membuat CT di Proxmox (nesting Docker diaktifkan di sisi Proxmox, bukan di sini).
- Tidak ada dashboard pusat untuk 1000 CT.
- Tidak menyentuh kode OpenWA; hanya memasang, menjalankan, dan merawatnya.

## Anti-goal (dianggap gagal walau secara teknis jalan)

- Proses panjang yang diam tanpa kabar selama menit-menit.
- Update yang mematikan OpenWA lalu gagal tanpa jalan kembali.
- Rahasia (API key OpenWA) tercetak di log atau output perintah biasa.
- Satu rilis OpenWA bermasalah langsung menimpa ribuan CT karena mengikuti "latest".

## Batasan

- Debian 12/13 dan Ubuntu 22.04/24.04 dengan systemd; x86_64 atau aarch64; root.
- RAM minimal 2 GB (Chromium + `mem_limit` 2g bawaan OpenWA), disk kosong minimal 8 GB.
- Pola OpenWA yang sudah terbukti di CT106: Docker dari repo resmi, clone ke
  `/opt/OpenWA`, `docker-compose.dev.yml` (SQLite, bind mount `./data`), port 2785,
  `BIND_HOST` dan `API_PORT` dari `.env`, `restart: unless-stopped`.
- Health check resmi: `GET /api/health/ready`. Jangan pakai `/health`: OpenWA menyajikan
  dashboard SPA untuk path tak dikenal, sehingga bisa menjawab 200 walau bukan health API.
- API key admin dibuat OpenWA saat boot pertama dan disimpan di `data/.api-key`.
- Jaringan: GitHub dan registry Docker harus terjangkau. Banyak CT di balik satu IP bisa
  kena rate limit, jadi unduhan memakai retry/backoff dan opsi jeda acak.

## Pendekatan

Satu pendekatan yang masuk akal: repo kecil berisi installer + CLI bash + library bersama,
dengan uji otomatis memakai tiruan. Alternatif yang tidak cocok:

- **Satu file script saja** (seperti `updateopenwa` awal): tidak cukup untuk installer,
  banyak subperintah, penjaga, dan uji.
- **Ansible/Terraform**: memerlukan kontrol terpusat dan inventaris; bertentangan dengan
  tujuan "cukup `curl` di CT".
- **Mengikuti OpenWA `latest` saat update**: nol perawatan tetapi tidak aman untuk
  ribuan CT. Pengguna memilih versi `stable` yang dikendalikan dari repo; `--latest`
  tersedia untuk melewatinya.

## Keputusan yang diambil

Keputusan pengguna: konsep disetujui; progress bar/status wajib di semua proses panjang.

Keputusan saya (bisa dikoreksi):
- Nama repo `ferdiptgnc/openwagnc`; perintah `openwa` dan `updateopenwa`.
- Versi: file `stable` (satu baris, tag OpenWA). Awal: `v0.33.0` (yang berjalan di CT106).
  `updateopenwa` mengambil `stable` dari repo; `--latest` memakai rilis upstream terbaru;
  `updateopenwa vX.Y.Z` untuk versi tertentu.
- `BIND_HOST` bawaan `0.0.0.0` (OpenWA tetap memakai API key sendiri), sesuai CT106.
  Bisa diubah dengan `OPENWA_BIND=127.0.0.1`.
- Zona waktu bawaan `Asia/Jakarta` (`OPENWA_TZ`).
- Lokasi: `/opt/OpenWA` (aplikasi, sama dengan CT106), `/usr/local/bin/{openwa,updateopenwa}`,
  `/usr/local/lib/openwa/`, `/etc/openwa/openwa.conf`, `/var/lib/openwa/` (status penjaga),
  `/var/backups/openwa/` (5 backup terakhir), `/var/log/openwa.log`.
- Semua path bisa di-override lewat environment supaya bisa diuji di folder sementara.

## Bagian-bagian

| Bagian | Isi |
|---|---|
| `install.sh` | Titik masuk `curl \| bash`: unduh repo, cek sistem, paket dasar, Docker, clone OpenWA di tag `stable`, tulis `.env`, build, jalankan, tunggu siap, pasang `openwa`/`updateopenwa` dan penjaga, tampilkan ringkasan. Opsi `--check` (rencana tanpa mengubah), `--source DIR`. |
| `lib/common.sh` | Warna, log (rahasia disensor), **mesin progress**, validator, helper konfigurasi, helper Docker/health. |
| `bin/openwa` | CLI dengan subperintah. |
| `bin/updateopenwa` | Pembungkus tipis: `exec openwa update "$@"`. |
| `stable` | Tag OpenWA yang diuji. |
| `uji/` | Tiruan `docker`, `curl`, `systemctl`, `apt-get`; upstream git lokal bertag; uji alur dan tampilan progress. |
| `README.md` | Perintah pasang, perintah harian, cara menaikkan `stable`, kebijakan keamanan. |

### Mesin progress (persyaratan pengguna)

- Setiap operasi panjang dibagi dalam tahap bernomor: `[3/9] Memasang Docker (total 22% · 01:12)`.
- Di terminal: bar `█░` + persen + waktu berjalan + spinner + status tahap + baris terakhir
  log (disensor). Kurva persen mendekati batas atas tahap tanpa melewatinya selama
  perintah belum selesai (build bisa belasan menit).
- Bukan terminal (output ke file/pipe) atau `OPENWA_NO_PROGRESS=1`: satu baris per tahap
  dan kabar "masih berjalan 02:30 · <baris log>" tiap 30 detik. Tanpa kode escape.
- Tahap yang dilewati ditampilkan sebagai `[LEWAT]` dengan alasannya, bukan hilang diam-diam.
- Tahap yang gagal menampilkan baris log terakhir, lokasi log, dan langkah berikutnya.
- Berlaku untuk: install, update, self-update, backup, restore, restart/start/stop.

### Alur update (`openwa update`)

1. Tentukan target (stable / `--latest` / versi) dan bandingkan dengan yang terpasang.
2. Pra-cek: file git berubah lokal, disk cukup, Docker hidup, `.env` ada.
3. Ambil tag, build image baru (OpenWA lama tetap berjalan; gagal → kode dikembalikan).
4. Stop, backup `data/` dan `.env` (gagal → jalankan lagi yang lama, batal).
5. `up -d`, tunggu `/api/health/ready` (batas 180 dtk).
6. Gagal sehat → cetak log dan perintah rollback (tag lama + restore backup).
7. Bersih-bersih: image lama tak terpakai, rotasi backup.

### Penjaga (`openwa guard`, timer 2 menit)

Cek `/api/health/ready`; 3 kegagalan berturut-turut → `docker compose restart`; maksimal 3
restart per jam; status di `/var/lib/openwa/`; catatan ke log.

## Diserahkan kepada pembangun

- Detail teks pesan dan lebar tampilan; format log.
- Nama berkas backup dan format `openwa.conf` (selama root-only dan tanpa rahasia).
- Cara persisnya mengenali instalasi yang sudah ada (idempoten) selama data tidak disentuh.
- Urutan dan bobot persen tiap tahap.

## Verifikasi

- Uji otomatis di sandbox dengan tiruan (tanpa Docker sungguhan) dan upstream git lokal.
- `shellcheck` bersih.
- Uji tampilan progress di pty dan di mode polos.
- Uji nyata di CT106: `install.sh --check` lalu `openwa status`/`openwa update --check`.
- Instalasi dari nol di Debian 13 CT cadangan: hanya bisa dibuktikan di sana, bukan di sandbox.
