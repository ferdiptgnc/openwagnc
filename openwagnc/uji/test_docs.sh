# shellcheck shell=bash
# Uji dokumentasi: README tidak boleh menjanjikan perintah yang tidak ada, dan sebaliknya.

_cmds() { printf '%s\n' status info key start stop restart logs backup backups restore doctor update check self-update uninstall version help; }

t_readme_has_one_line_install() {
  [[ -f "$REPO/README.md" ]] || _fail "README.md belum ada"
  assert_contains "$(cat "$REPO/README.md")" \
    "curl -fsSL https://raw.githubusercontent.com/ferdiptgnc/openwagnc/main/install.sh | " "perintah pasang satu baris"
}

t_readme_documents_every_command() {
  [[ -f "$REPO/README.md" ]] || _fail "README.md belum ada"
  local c r; r="$(cat "$REPO/README.md")"
  while IFS= read -r c; do
    assert_contains "$r" "openwa $c" "README harus menyebut 'openwa $c'"
  done < <(_cmds)
  assert_contains "$r" "updateopenwa" "README menyebut updateopenwa"
}

t_help_lists_every_command() {
  local c h
  h="$("$REPO/bin/openwa" help 2>&1)"
  while IFS= read -r c; do
    assert_contains "$h" "openwa $c" "'openwa help' harus menyebut 'openwa $c'"
  done < <(_cmds)
  assert_contains "$h" "updateopenwa" "help menyebut updateopenwa"
}

t_readme_documents_every_install_option() {
  [[ -f "$REPO/README.md" ]] || _fail "README.md belum ada"
  local o r; r="$(cat "$REPO/README.md")"
  for o in OW_VERSION_PIN OW_PORT OW_BIND OW_TZ OW_JITTER OW_NO_PROGRESS OW_FORCE --check --force --branch --repo; do
    assert_contains "$r" "$o" "README harus menyebut $o"
  done
}

t_readme_explains_stable_and_security() {
  [[ -f "$REPO/README.md" ]] || _fail "README.md belum ada"
  local r; r="$(cat "$REPO/README.md")"
  assert_contains "$r" "stable" "cara menaikkan stable"
  assert_contains "$r" "nesting" "catatan nesting Proxmox"
  assert_contains "$r" "keyctl" "catatan keyctl Proxmox"
  assert_contains "$r" "API key" "catatan API key"
  assert_not_contains "$r" "owa_k1_SECRET" "README tidak memuat contoh key bocor"
}

t_stable_in_repo_matches_readme_example() {
  # contoh di README harus memakai berkas stable yang memang ada di repo
  [[ -f "$REPO/stable" ]] || _fail "berkas stable tidak ada"
  [[ -f "$REPO/README.md" ]] || _fail "README.md belum ada"
  assert_contains "$(cat "$REPO/README.md")" "$(tr -d '[:space:]' <"$REPO/stable")" "README menyebut versi stable saat ini"
}
