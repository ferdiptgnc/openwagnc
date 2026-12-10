# openwagnc

Pasang dan kelola [OpenWA](https://github.com/rmyndharis/OpenWA) (gateway API WhatsApp) di banyak server Debian/Ubuntu dengan **satu perintah**. Cocok untuk puluhan sampai ribuan CT Proxmox: tidak ada pertanyaan interaktif, aman dijalankan ulang, dan setiap tahap menampilkan progress.

```bash
curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo bash
```

Setelah selesai, di CT itu tersedia:

```text
updateopenwa        perbarui OpenWA (backup otomatis, rollback bila gagal)
openwa status       cek kondisi            openwa restart   mulai ulang
openwa logs         lihat log              openwa backup    cadangkan data
openwa help         daftar lengkap
```

Pengujian otomatis repo ini memakai tiruan `docker`/`apt-get`/`systemctl`. Pasang pertama di CT sungguhan sebaiknya dicoba dulu di **satu CT Debian 13 cadangan** sebelum disebar.

## Yang dibutuhkan

- Debian 12+ atau Ubuntu 22.04+, x86_64 atau aarch64, systemd.
- RAM minimal 2 GB (OpenWA menjalankan Chromium), akses internet ke github.com dan Docker.
- Disk kosong minimal 8 GB untuk instalasi baru (Docker + build image). CT yang sudah menjalankan OpenWA dengan Docker aktif cukup 1 GB.
- Dijalankan sebagai root (atau dengan `sudo`).
- Di CT Proxmox: aktifkan **nesting** dan **keyctl** (lihat [Proxmox](#proxmox-docker-di-dalam-ct)).

## Memasang

```bash
# lihat dulu rencananya tanpa mengubah apa pun
curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo bash -s -- --check

# pasang
curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo bash
```

Installer berjalan dalam 10 tahap bernomor, dan tahap yang sudah beres dilewati otomatis, jadi aman diulang (mis. setelah koneksi putus):

| # | Tahap | Isi |
|---|-------|-----|
| 1 | Pemeriksaan sistem | OS, arsitektur, RAM, disk, systemd, internet, versi target |
| 2 | Paket dasar | curl, git, jq, tar, util-linux |
| 3 | Docker | Docker CE + Compose dari repo resmi Docker |
| 4 | Program openwagnc | perintah `openwa` dan `updateopenwa` |
| 5 | Kode OpenWA | `git clone` ke `/opt/OpenWA` pada versi `stable` |
| 6 | Konfigurasi .env | port, bind, zona waktu (tidak menimpa `.env` yang sudah ada) |
| 7 | Membangun image OpenWA | tahap terlama, 3-15 menit |
| 8 | Menjalankan OpenWA | menunggu health check lulus |
| 9 | Penjaga otomatis | timer systemd tiap 2 menit |
| 10 | Ringkasan | alamat, versi, API key tersensor |

Di terminal muncul progress bar dengan persen, waktu berjalan, dan baris log terakhir. Bila keluaran bukan terminal (log, otomasi, `pct exec`) tampilannya polos: satu baris per tahap plus kabar "masih berjalan" berkala.

### Opsi

| Opsi | Fungsi |
|------|--------|
| `--check` | tampilkan rencana 10 tahap; tidak mengubah apa pun |
| `--force` | lewati pemeriksaan RAM/disk/OS (sama dengan `OW_FORCE=1`) |
| `--repo OWNER/REPO` | pakai fork repo ini (bawaan `ferdiptgnc/openwagnc`) |
| `--branch NAMA` | pakai cabang lain (bawaan `main`; harus cabang, bukan tag) |
| `--source DIR` | pakai salinan repo lokal tanpa mengunduh |

Variabel lingkungan, semuanya opsional. Sebagai root tulis di depan `bash`; dengan `sudo`, letakkan setelah `sudo`:

```bash
curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | sudo OW_PORT=2786 OW_TZ=Asia/Makassar bash
```

| Variabel | Bawaan | Fungsi |
|----------|--------|--------|
| `OW_VERSION_PIN` | (ikut `stable`) | paksa versi OpenWA, mis. `v0.36.0` |
| `OW_PORT` | `2785` | port API OpenWA |
| `OW_BIND` | `0.0.0.0` | alamat bind; `127.0.0.1` = hanya dari server itu sendiri |
| `OW_TZ` | `Asia/Jakarta` | zona waktu |
| `OW_JITTER` | `0` | jeda acak 0..N detik sebelum mengunduh (lihat [banyak CT](#memasang-di-banyak-ct)) |
| `OW_NO_PROGRESS` | `0` | `1` = tampilan polos tanpa bar |
| `OW_FORCE` | `0` | `1` = lewati pemeriksaan sumber daya |

Hasil pemasangan dicatat di `/etc/openwa/INSTALL-INFO.txt` (tanpa API key) dan log lengkap di `/var/log/openwa.log`.

## Perintah harian

| Perintah | Fungsi |
|----------|--------|
| `openwa status` | versi terpasang dan `stable`, container, siap/tidak, alamat, jumlah sesi WhatsApp, disk, backup terakhir, penjaga. Kode keluar 0 bila sehat, 1 bila tidak (mudah dipantau dari skrip) |
| `openwa info` | alamat, versi, lokasi data/log/backup, API key tersensor |
| `openwa key` | API key lengkap; satu-satunya perintah yang menampilkannya |
| `openwa start` / `openwa stop` / `openwa restart` | jalankan / hentikan / mulai ulang, dengan progress dan menunggu sampai siap |
| `openwa logs [-f] [N]` | log container (N baris terakhir, bawaan 50; `-f` mengikuti). Key disensor |
| `openwa doctor` | diagnosis: root, OS, RAM, disk, Docker, container, siap, port, DNS GitHub, `stable`, perubahan lokal, timer penjaga. Kode keluar = jumlah `[GAGAL]` |
| `openwa backup [--live]` | arsip `data/` dan `.env` ke `/var/backups/openwa` (5 terakhir disimpan). Tanpa `--live`, OpenWA berhenti sebentar agar database konsisten |
| `openwa backups` | daftar backup, terbaru di atas |
| `openwa restore FILE` | pulihkan; arsip divalidasi dulu sebelum apa pun dihentikan, data lama disimpan di `data.sebelum-restore-*`, dan dikembalikan otomatis bila pemulihan gagal |
| `openwa version` | versi openwagnc dan OpenWA |
| `openwa uninstall [--yes] [--purge]` | copot openwagnc. Data dan backup tetap ada kecuali `--purge` |

`openwa guard` dipanggil systemd tiap 2 menit, jangan dijalankan manual. Bila health check gagal 3 kali berturut-turut, penjaga me-restart OpenWA, paling banyak 3 kali per jam. Penjaga tidak menyalakan OpenWA yang sengaja dihentikan dengan `openwa stop`, dan diam selama update/backup/restore berjalan.

## Memperbarui

```bash
updateopenwa              # ke versi `stable` repo ini
openwa check              # lihat versi terpasang / stable / terbaru, tanpa mengubah apa pun
openwa update v0.36.0     # versi pilihan sendiri
openwa update --latest    # rilis terbaru upstream (lewati `stable`)
openwa update --force     # bangun ulang walau versi sama
openwa self-update        # perbarui perintah openwa itu sendiri
```

Urutan `updateopenwa` (7 tahap, semua bernomor): pra-cek, ambil kode, **build image selagi OpenWA lama tetap berjalan**, hentikan lalu backup, jalankan versi baru, tunggu sehat, bersih-bersih.

- Build yang gagal tidak membuat downtime: kode dikembalikan dan versi lama tetap melayani.
- Bila versi baru tidak sehat, layar menampilkan log container dan **langkah rollback** persis (kode lama + data dari backup yang baru dibuat).
- Update menolak jalan bila ada perubahan lokal pada kode OpenWA, dan tidak menurunkan versi tanpa diminta (`stable` lebih lama dari yang terpasang → ditolak; `openwa update vX.Y.Z` tetap diizinkan).
- Tidak ada CT yang memperbarui diri sendiri; update hanya terjadi saat Anda menjalankannya.

### Menaikkan `stable` untuk semua CT

Berkas [`stable`](stable) berisi satu baris, versi OpenWA yang dianggap aman, sekarang `v0.33.0`. CT baru dan `updateopenwa` mengikutinya.

1. Di **satu CT uji**: `openwa update v0.36.0` (atau versi yang ingin dinaikkan), lalu `openwa status` dan `openwa doctor`, dan coba kirim pesan lewat sesi WhatsApp.
2. Bila baik, ubah isi `stable` jadi `v0.36.0`, commit, dan push ke `main`.
3. Di CT lain cukup `updateopenwa` (satu per satu, atau bertahap).

Isi `stable` harus berupa tag `vX.Y.Z`; selain itu update berhenti dengan pesan jelas tanpa mengubah apa pun.

## Memasang di banyak CT

Dari host Proxmox, mis. untuk CT 101-110:

```bash
for id in $(seq 101 110); do
  pct exec "$id" -- bash -c 'curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | OW_NO_PROGRESS=1 OW_JITTER=60 bash' \
    > "/tmp/openwa-$id.log" 2>&1 &
done
wait
```

GitHub membatasi unduhan yang terlalu rapat dari satu alamat. `OW_JITTER=60` memberi jeda acak 0-60 detik per CT, dan unduhan yang gagal diulang otomatis (installer sampai 5 kali, `git clone` OpenWA sampai 3 kali). Untuk update massal: `pct exec "$id" -- updateopenwa`.

## Proxmox: Docker di dalam CT

Docker di LXC membutuhkan fitur **nesting** dan **keyctl**: di Proxmox buka CT → *Options* → *Features*, centang *Nesting* dan *keyctl*, lalu restart CT. Atau dari host: `pct set <id> --features nesting=1,keyctl=1`. Bila Docker gagal berjalan, installer menampilkan petunjuk ini.

## Keamanan

- OpenWA memakai **API key** (`owa_k..._...`) yang dibuat sendiri saat pertama jalan dan disimpan di `/opt/OpenWA/data/.api-key`. Key tidak pernah dicetak oleh installer, update, status, atau log; semuanya disensor (`owa_k***`). Hanya `openwa key` yang menampilkannya penuh, dan hanya untuk root.
- Saat dipakai sendiri (mis. `openwa status` menghitung sesi) key dikirim lewat stdin curl, tidak lewat argumen perintah yang tampak di `ps`.
- Bawaannya OpenWA mendengar di semua antarmuka (`OW_BIND=0.0.0.0`) supaya bisa dibuka lewat IP CT dari jaringan yang sama. Jangan buka port itu ke internet; batasi dengan firewall, atau pasang dengan `OW_BIND=127.0.0.1` bila hanya diakses lokal atau lewat reverse proxy.
- File backup berisi sesi WhatsApp dan API key: izinnya 600 di folder 700. Perlakukan seperti kata sandi.
- `curl | bash` menjalankan skrip dari repo ini apa adanya. Baca dulu `install.sh`, atau pakai `--check`, atau fork repo ini dan pasang dari fork Anda (`--repo`, `--branch`) supaya isi skrip dan berkas `stable` ada di tangan Anda.

## Lokasi

| Apa | Di mana |
|-----|---------|
| Aplikasi OpenWA | `/opt/OpenWA` (data di `/opt/OpenWA/data`, konfigurasi di `/opt/OpenWA/.env`) |
| Perintah | `/usr/local/bin/openwa`, `/usr/local/bin/updateopenwa`, pustaka di `/usr/local/lib/openwa` |
| Konfigurasi openwagnc | `/etc/openwa/openwa.conf`, `/etc/openwa/INSTALL-INFO.txt` |
| Backup | `/var/backups/openwa` (5 terakhir) |
| Log | `/var/log/openwa.log` |
| Status penjaga | `/var/lib/openwa`, unit `openwa-guard.timer` |

## Struktur repo

```text
install.sh        pemasang satu perintah (curl | bash)
stable            versi OpenWA yang dianggap aman
VERSION           versi openwagnc
bin/openwa        semua perintah (status, backup, update, doctor, guard, ...)
bin/updateopenwa  pintasan untuk `openwa update`
lib/common.sh     default, log tersensor, helper .env, kunci proses
lib/progress.sh   mesin tahap bernomor dan progress bar
lib/ops.sh        versi, health check, backup/restore, Docker, unit penjaga
uji/              uji otomatis (tiruan docker/apt-get/systemctl/ss)
docs/             rancangan dan rencana implementasi
```

## Menjalankan uji

Butuh `bash`, `git`, `curl`, `jq`, `tar`, `flock`, dan `shellcheck`. Uji tidak menyentuh sistem Anda: semuanya berjalan di folder sementara dengan tiruan `docker`.

```bash
bash uji/run.sh                 # semua (beberapa menit)
bash uji/run.sh update          # berkas uji yang namanya memuat "update"
bash uji/run.sh cli t_guard     # hanya fungsi uji yang namanya memuat "t_guard"
```

## Hapus

```bash
openwa uninstall             # data dan backup tetap ada
openwa uninstall --purge     # hapus juga /opt/OpenWA dan semua backup (tidak bisa dibatalkan)
```
