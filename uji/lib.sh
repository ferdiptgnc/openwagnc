# shellcheck shell=bash
# Pustaka bantu uji: sandbox, upstream palsu, tarball repo, assert.
# Dimuat oleh uji/run.sh sebelum tiap test_*.sh.

: "${OW_COMPOSE:=docker-compose.dev.yml}"
: "${UJI_DIR:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
: "${REPO:=$(dirname "$UJI_DIR")}"

_fail() { printf 'GAGAL: %s\n' "$*" >&2; exit 1; }

assert_eq()           { [[ "$1" == "$2" ]] || _fail "${3:-assert_eq}: diharapkan '$2', dapat '$1'"; }
assert_contains()     { [[ "$1" == *"$2"* ]] || _fail "${3:-assert_contains}: '$2' tidak ada di: ${1:0:600}"; }
assert_not_contains() { [[ "$1" != *"$2"* ]] || _fail "${3:-assert_not_contains}: '$2' seharusnya tidak ada"; }
assert_file()         { [[ -e "$1" ]] || _fail "${2:-assert_file}: $1 tidak ada"; }
assert_no_file()      { [[ ! -e "$1" ]] || _fail "${2:-assert_no_file}: $1 seharusnya tidak ada"; }
assert_rc()           { [[ "$1" == "$2" ]] || _fail "${3:-assert_rc}: rc diharapkan $1, dapat $2"; }
assert_rc_nonzero()   { [[ "$1" != 0 ]] || _fail "${2:-assert_rc_nonzero}: rc seharusnya bukan 0"; }

# run_cap CMD... -> $OUT (stdout+stderr), $RC
# shellcheck disable=SC2034  # OUT dan RC dibaca berkas uji
run_cap() { OUT=$("$@" 2>&1); RC=$?; }

git_q() { git -c user.name=uji -c user.email=uji@example.invalid -c init.defaultBranch=main "$@"; }

sandbox_new() {
  SB=$(mktemp -d /tmp/ow-uji.XXXXXX)
  trap 'rm -rf "$SB"' EXIT
  export SB
  export OW_APP="$SB/opt/OpenWA"
  export OW_ETC="$SB/etc/openwa"
  export OW_CONF="$OW_ETC/openwa.conf"
  export OW_VAR="$SB/var/lib/openwa"
  export OW_BACKUP="$SB/var/backups/openwa"
  export OW_LOG="$SB/var/log/openwa.log"
  export OW_LIB="$SB/usr/local/lib/openwa"
  export OW_BIN="$SB/usr/local/bin"
  export OW_SYSTEMD="$SB/etc/systemd/system"
  export OW_KEYRING_DIR="$SB/etc/apt/keyrings"
  export OW_APT_DIR="$SB/etc/apt/sources.list.d"
  export OW_OS_RELEASE="$SB/os-release"
  export OW_MEMINFO="$SB/meminfo"
  export OW_STABLE_FILE="$SB/stable"
  export OW_DOCKER_GPG_URL="file://$SB/docker.gpg"
  export OW_HEALTH_URL="file://$SB/health"
  export OW_API_URL="file://$SB/api"
  export OW_FREE_MB=20000 OW_SYSTEMD_RUNDIR="$SB/run-systemd"
  mkdir -p "$OW_SYSTEMD_RUNDIR"
  export OW_NO_PROGRESS=1 OW_SKIP_NET_CHECK=1 OW_NO_ROOT_CHECK=1
  export OW_POLL=0.1 OW_JITTER=0 OW_PROGRESS_TICK=0.05 OW_HEARTBEAT=1 OW_READY_TIMEOUT=5
  export MOCK_STATE="$SB/mock"
  mkdir -p "$MOCK_STATE" "$OW_BIN" "$SB/etc"
  : >"$MOCK_STATE/calls"
  printf 'v0.33.0\n' >"$OW_STABLE_FILE"
  printf 'dummy-gpg-key\n' >"$SB/docker.gpg"
  printf 'MemTotal:        4096000 kB\nMemAvailable:    3000000 kB\n' >"$OW_MEMINFO"
  printf 'ID=debian\nVERSION_ID="13"\nVERSION_CODENAME=trixie\nPRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n' >"$OW_OS_RELEASE"
  export PATH="$UJI_DIR/mocks:$OW_BIN:$PATH"
}

# Repo upstream palsu (bare) dengan tag rilis dan tag pengecoh.
make_upstream() {
  local w="$SB/up-work" v
  mkdir -p "$w"
  git_q -C "$w" init -q
  cat >"$w/docker-compose.dev.yml" <<'YML'
services:
  openwa:
    container_name: openwa-api
    build: .
YML
  printf 'FROM scratch\n' >"$w/Dockerfile"
  for v in v0.33.0 v0.34.0 v0.36.0; do
    printf '%s\n' "$v" >"$w/VERSION"
    git_q -C "$w" add -A
    git_q -C "$w" commit -q -m "rilis $v"
    git_q -C "$w" tag "$v"
  done
  git_q -C "$w" tag sdk/go/v0.15.0
  git_q -C "$w" tag py-sdk-v0.15.0
  git_q clone -q --bare "$w" "$SB/upstream.git"
  export OW_UPSTREAM="$SB/upstream.git"
}

# Tarball ala codeload (satu folder teratas openwagnc-main). Arg: folder sumber (default $REPO).
make_repo_tarball() {
  local src="${1:-$REPO}" t="$SB/tb"
  rm -rf "$t"; mkdir -p "$t/openwagnc-main"
  tar -C "$src" --exclude=.git --exclude=.superpowers -cf - . | tar -C "$t/openwagnc-main" -xf -
  tar -C "$t" -czf "$SB/openwagnc.tar.gz" openwagnc-main
  export OW_TARBALL_URL="file://$SB/openwagnc.tar.gz"
}

# make_installed_app [TAG] [running]: OpenWA "yang sudah terpasang" di $OW_APP
# (clone upstream palsu di TAG, .env, data/ berisi .api-key dan satu berkas); "running" -> container tiruan hidup.
make_installed_app() {
  local tag="${1:-v0.33.0}"
  [[ -n "${OW_UPSTREAM:-}" ]] || make_upstream
  git_q clone -q "$OW_UPSTREAM" "$OW_APP"
  git_q -C "$OW_APP" checkout -q "$tag"
  printf 'BIND_HOST=0.0.0.0\nAPI_PORT=2785\nTZ=Asia/Jakarta\n' >"$OW_APP/.env"
  mkdir -p "$OW_APP/data"
  printf 'owa_k1_SECRETSECRETSECRET' >"$OW_APP/data/.api-key"
  printf 'sesi-asli\n' >"$OW_APP/data/sesi.db"
  if [[ "${2:-}" == running ]]; then
    ( cd "$OW_APP" && docker compose -f "$OW_COMPOSE" up -d ) >/dev/null
  fi
}

# make_src: salinan repo kerja ke $SB/src (tanpa .git/.superpowers). bin/openwa dan bin/updateopenwa
# palsu ditambahkan bila belum ada (dipakai uji sebelum Task 6).
make_src() {
  local d="$SB/src"
  rm -rf "$d"; mkdir -p "$d"
  tar -C "$REPO" --exclude=.git --exclude=.superpowers -cf - . | tar -C "$d" -xf -
  mkdir -p "$d/bin"
  [[ -f "$d/bin/openwa" ]] || printf '#!/usr/bin/env bash\necho openwa palsu\n' >"$d/bin/openwa"
  [[ -f "$d/bin/updateopenwa" ]] || printf '#!/usr/bin/env bash\nexec openwa update "$@"\n' >"$d/bin/updateopenwa"
  chmod +x "$d/bin/openwa" "$d/bin/updateopenwa"
}
