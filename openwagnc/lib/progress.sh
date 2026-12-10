#!/usr/bin/env bash
# lib/progress.sh — mesin tahap bernomor + progress bar.
# Membutuhkan lib/common.sh (fmt_dur, ow_log, ow_redact, okp, skipp, errp, C_*).
#
# Pemakaian:
#   pr_plan "3 10 40" "Judul operasi"      # bobot tiap tahap
#   pr_stage "Nama tahap"                  # -> [n/N] Nama tahap  (total P% · MM:SS)
#   pr_run EXPECT_DETIK "Status" CMD...    # jalankan CMD dengan bar hidup / kabar berkala
#   pr_ok "pesan" | pr_skip "alasan" | pr_fail "pesan" ["saran"]
#   pr_finish "pesan akhir"
#
# Mode terminal : blok 3 baris digambar ulang (bar + persen + waktu + spinner, status, log terakhir).
# Mode polos    : satu baris per tahap + "masih berjalan" tiap OW_HEARTBEAT detik (tanpa kode escape).
#                 Dipakai bila stdout bukan terminal atau OW_NO_PROGRESS=1.
# Catatan: CMD dijalankan di subshell (efek variabelnya tidak sampai ke pemanggil) dan stdin-nya /dev/null,
#          sehingga aman dipakai dalam `curl | bash`. Keluarannya masuk ke log (rahasia disensor).
# shellcheck shell=bash

PR_N=0; PR_IDX=0; PR_TOTAL=1
PR_W=(); PR_CUM=()
PR_TTY=0
PR_T0_MS=0
PR_FROM10=0; PR_TO10=0; PR_CUR10=0
PR_RUN_OFF=0
PR_LOGF=""
PR_TMPLOG=""
PR_PID=""
PR_TRAPS=0

_pr_now_ms() {
  local t="${EPOCHREALTIME:-}"
  if [[ -n "$t" ]]; then
    t="${t//[.,]/}"
    printf '%s' $(( ${t} / 1000 ))
  else
    printf '%s' $(( $(date +%s) * 1000 ))
  fi
}

_pr_cols() {
  local c="${COLUMNS:-}"
  if ! [[ "$c" =~ ^[0-9]+$ ]]; then c="$(tput cols 2>/dev/null || true)"; fi
  if ! [[ "$c" =~ ^[0-9]+$ ]] || (( c < 20 )); then c=80; fi
  printf '%s' "$c"
}

# Bersihkan satu baris log untuk ditampilkan: tanpa escape/kontrol, hanya ASCII cetak.
_pr_clean_lines() {
  tr '\r' '\n' | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -cd '\11\12\40-\176' | grep -v '^[[:space:]]*$' || true
}

# _pr_lastline: baris log terakhir sejak offset PR_RUN_OFF (hanya membaca ujung berkas)
_pr_lastline() {
  [[ -n "$PR_LOGF" && -r "$PR_LOGF" ]] || return 0
  local size start
  size="$(stat -c %s "$PR_LOGF" 2>/dev/null || echo 0)"
  start="$PR_RUN_OFF"
  if (( size - start > 4096 )); then start=$(( size - 4096 )); fi
  tail -c +"$(( start + 1 ))" "$PR_LOGF" 2>/dev/null | _pr_clean_lines | tail -n 1
}

# Tentukan berkas log untuk keluaran perintah; PR_LOGF diisi (bukan dikembalikan lewat stdout)
_pr_logfile() {
  if [[ "${OW_NO_LOG:-0}" != 1 ]]; then
    ow_log "$1"
    if [[ -w "$OW_LOG" ]]; then PR_LOGF="$OW_LOG"; return 0; fi
  fi
  if [[ -z "$PR_TMPLOG" ]]; then PR_TMPLOG="$(mktemp /tmp/openwa-pr.XXXXXX)"; fi
  PR_LOGF="$PR_TMPLOG"
}

_pr_tty_restore() { if (( PR_TTY )); then printf '\e[?25h'; fi; return 0; }

_pr_kill_job() {
  local p
  for p in $(jobs -p 2>/dev/null); do
    pkill -TERM -P "$p" 2>/dev/null || true
    kill -TERM "$p" 2>/dev/null || true
  done
  return 0
}

_pr_on_signal() {
  _pr_kill_job
  _pr_tty_restore
  printf '\n'
  errp "Dibatalkan oleh pengguna. Log: ${PR_LOGF:-$OW_LOG}"
  exit "$1"
}

_pr_install_traps() {
  if (( PR_TRAPS )); then return 0; fi
  PR_TRAPS=1
  if [[ -z "$(trap -p EXIT)" ]]; then trap '_pr_tty_restore' EXIT; fi
  trap '_pr_on_signal 130' INT
  trap '_pr_on_signal 143' TERM
}

pr_plan() {
  local ws="$1" title="${2:-}" w sum=0 i=0
  PR_W=(); PR_CUM=()
  for w in $ws; do
    PR_CUM[i]="$sum"; PR_W[i]="$w"; sum=$(( sum + w )); i=$(( i + 1 ))
  done
  PR_N="$i"; PR_TOTAL="$sum"; PR_IDX=0
  if (( PR_N == 0 || PR_TOTAL == 0 )); then PR_N=1; PR_W=(1); PR_CUM=(0); PR_TOTAL=1; fi
  PR_T0_MS="$(_pr_now_ms)"
  PR_FROM10=0; PR_TO10=0; PR_CUR10=0
  if [[ -t 1 && "${OW_NO_PROGRESS:-0}" != 1 ]]; then PR_TTY=1; else PR_TTY=0; fi
  printf '\n%s%s%s\n' "$C_BLD" "$title" "$C_RST"
  ow_log "== $title"
  if (( PR_TTY )); then printf '\e[?25l'; _pr_install_traps; fi
  return 0
}

pr_stage() {
  PR_IDX=$(( PR_IDX + 1 ))
  if (( PR_IDX > PR_N )); then PR_IDX="$PR_N"; fi
  local i=$(( PR_IDX - 1 )) el
  PR_FROM10=$(( PR_CUM[i] * 1000 / PR_TOTAL ))
  PR_TO10=$(( (PR_CUM[i] + PR_W[i]) * 1000 / PR_TOTAL ))
  PR_CUR10="$PR_FROM10"
  el=$(( ( $(_pr_now_ms) - PR_T0_MS ) / 1000 ))
  printf '%s[%d/%d] %s%s  (total %d%% · %s)\n' "$C_CYN" "$PR_IDX" "$PR_N" "$1" "$C_RST" \
    $(( PR_FROM10 / 10 )) "$(fmt_dur "$el")"
  ow_log "[$PR_IDX/$PR_N] $1"
  return 0
}

_pr_bar() {  # _pr_bar P10 WIDTH -> stdout
  local p10="$1" width="$2" filled i out=""
  filled=$(( p10 * width / 1000 ))
  local on="█" off="░"
  if [[ "${OW_ASCII:-0}" == 1 ]]; then on="#"; off="-"; fi
  for (( i = 0; i < width; i++ )); do
    if (( i < filled )); then out+="$on"; else out+="$off"; fi
  done
  printf '%s' "$out"
}

_PR_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

# _pr_draw P10 TICK ELAPSED_S STATUS : gambar ulang blok 3 baris
_pr_draw() {
  local p10="$1" tick="$2" el="$3" status="$4" cols width=30 sp last l1 l2 l3
  cols="$(_pr_cols)"
  if (( cols < 60 )); then width=16; fi
  if [[ "${OW_ASCII:-0}" == 1 ]]; then
    local a=('|' '/' '-' '\'); sp="${a[tick % 4]}"
  else
    sp="${_PR_FRAMES[tick % ${#_PR_FRAMES[@]}]}"
  fi
  last="$(_pr_lastline)"
  l1="  $(_pr_bar "$p10" "$width") $(( p10 / 10 ))%  $(fmt_dur "$el") ${sp}"
  l2="  [${PR_IDX}/${PR_N}] ${status}"
  l3="  › ${last}"
  printf '\e[3F'
  for l in "$l1" "$l2" "$l3"; do
    printf '\e[2K%s\n' "${l:0:$(( cols - 1 ))}"
  done
}

pr_run() {
  local expect="$1" status="$2"; shift 2
  (( expect >= 1 )) || expect=1
  _pr_logfile "→ ${status}: $*"
  PR_RUN_OFF="$(stat -c %s "$PR_LOGF" 2>/dev/null || echo 0)"
  local rcf; rcf="$(mktemp /tmp/openwa-rc.XXXXXX)"
  { "$@" 2>&1; echo "$?" >"$rcf"; } </dev/null | ow_redact >>"$PR_LOGF" &
  PR_PID=$!

  local tick_s="${OW_PROGRESS_TICK:-}" hb="${OW_HEARTBEAT:-30}" t0 now t p10 tick=0 hb_n last_hb=0
  if [[ -z "$tick_s" ]]; then if (( PR_TTY )); then tick_s=0.2; else tick_s=1; fi; fi
  (( hb >= 1 )) || hb=1
  t0="$(_pr_now_ms)"

  if (( PR_TTY )); then printf '\n\n\n'; else printf '  ... %s\n' "$status"; fi
  while true; do
    now="$(_pr_now_ms)"; t=$(( now - t0 ))
    # kurva asimtotik: mendekati batas atas tahap, tidak pernah mencapainya sebelum selesai
    p10=$(( PR_FROM10 + (PR_TO10 - PR_FROM10) * t / (t + expect * 1000) ))
    if (( p10 > PR_CUR10 )); then PR_CUR10="$p10"; fi
    if (( PR_TTY )); then
      _pr_draw "$PR_CUR10" "$tick" $(( t / 1000 )) "$status"
    else
      hb_n=$(( t / 1000 / hb ))
      if (( hb_n > last_hb )); then
        last_hb="$hb_n"
        printf '  masih berjalan %s (total %d%%) · %s\n' "$(fmt_dur $(( t / 1000 )))" $(( PR_CUR10 / 10 )) "$(_pr_lastline)"
      fi
    fi
    if ! kill -0 "$PR_PID" 2>/dev/null; then break; fi
    sleep "$tick_s"
    tick=$(( tick + 1 ))
  done
  wait "$PR_PID" 2>/dev/null || true
  PR_PID=""
  local rc; rc="$(cat "$rcf" 2>/dev/null || true)"; rm -f "$rcf"
  rc="${rc:-1}"
  if (( PR_TTY )); then printf '\e[3F\e[J'; fi
  if (( rc == 0 )); then PR_CUR10="$PR_TO10"; fi
  return "$rc"
}

pr_ok()   { PR_CUR10="$PR_TO10"; okp "$*"; }
pr_skip() { PR_CUR10="$PR_TO10"; skipp "$*"; }

# pr_fail "pesan" ["saran"]: tampilkan kegagalan + 3 baris log terakhir; tidak keluar dari skrip
pr_fail() {
  local msg="$1" hint="${2:-}" excerpt=""
  _pr_tty_restore
  if [[ -n "$PR_LOGF" && -r "$PR_LOGF" ]]; then
    excerpt="$(tail -c +"$(( PR_RUN_OFF + 1 ))" "$PR_LOGF" 2>/dev/null | _pr_clean_lines | tail -n 3 | ow_redact)"
  fi
  errp "$msg"
  if [[ -n "$excerpt" ]]; then printf '%s\n' "$excerpt" | sed 's/^/        | /' >&2; fi
  printf 'Log: %s\n' "${PR_LOGF:-$OW_LOG}" >&2
  if [[ -n "$hint" ]]; then printf 'Saran: %s\n' "$hint" >&2; fi
  return 0
}

pr_finish() {
  PR_CUR10=1000
  local el=$(( ( $(_pr_now_ms) - PR_T0_MS ) / 1000 ))
  if (( PR_TTY )); then printf '  %s 100%%  %s\n' "$(_pr_bar 1000 30)" "$(fmt_dur "$el")"; fi
  printf '%s[ OK ]%s %s  (100%% · %s)\n' "$C_GRN" "$C_RST" "$*" "$(fmt_dur "$el")"
  ow_log "SELESAI: $* ($(fmt_dur "$el"))"
  _pr_tty_restore
  return 0
}
