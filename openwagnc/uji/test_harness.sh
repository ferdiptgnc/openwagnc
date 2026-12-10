# shellcheck shell=bash
# Uji untuk harness itu sendiri: sandbox, upstream palsu, tiruan docker.

t_sandbox_isolated() {
  sandbox_new
  case "$OW_APP" in "$SB"/*) ;; *) _fail "OW_APP ($OW_APP) tidak di bawah \$SB ($SB)" ;; esac
  case "$OW_BIN" in "$SB"/*) ;; *) _fail "OW_BIN tidak di bawah \$SB" ;; esac
  local d; d=$(command -v docker)
  assert_eq "$d" "$UJI_DIR/mocks/docker" "docker harus menunjuk ke tiruan"
  assert_eq "$OW_NO_PROGRESS" "1" "progress mode polos di uji"
}

t_upstream_tags() {
  sandbox_new
  make_upstream
  local tags; tags=$(git ls-remote --tags --refs "$OW_UPSTREAM" | awk '{print $2}')
  assert_contains "$tags" "refs/tags/v0.36.0" "v0.36.0 ada"
  assert_contains "$tags" "refs/tags/v0.33.0" "v0.33.0 ada"
  assert_contains "$tags" "refs/tags/sdk/go/v0.15.0" "tag SDK (pengecoh) ada"
}

t_mock_docker_up_creates_health_and_key() {
  sandbox_new
  mkdir -p "$OW_APP"
  ( cd "$OW_APP" && docker compose -f docker-compose.dev.yml up -d ) >/dev/null
  assert_file "$MOCK_STATE/running" "container berjalan setelah up"
  assert_file "$SB/health" "file health dibuat"
  assert_eq "$(cat "$OW_APP/data/.api-key")" "owa_k1_SECRETSECRETSECRET" "API key palsu dibuat"
  assert_contains "$(cat "$MOCK_STATE/calls")" "compose -f docker-compose.dev.yml up -d" "panggilan tercatat"
  ( cd "$OW_APP" && docker compose -f docker-compose.dev.yml stop ) >/dev/null
  assert_no_file "$SB/health" "health hilang setelah stop"
  ( cd "$OW_APP" && MOCK_UNHEALTHY=1 docker compose -f docker-compose.dev.yml start ) >/dev/null
  assert_no_file "$SB/health" "MOCK_UNHEALTHY menahan health"
}
