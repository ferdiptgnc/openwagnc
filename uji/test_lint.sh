# shellcheck shell=bash
# Uji mutu: shellcheck bersih dan sintaks bash valid untuk semua skrip repo.

_lint_files() {
  ( cd "$REPO" && printf '%s\n' install.sh bin/openwa bin/updateopenwa lib/*.sh uji/run.sh uji/lib.sh uji/mocks/* uji/test_*.sh )
}

t_shellcheck_clean() {
  command -v shellcheck >/dev/null 2>&1 || _fail "shellcheck tidak terpasang (apt-get install shellcheck)"
  local files out rc
  mapfile -t files < <(_lint_files)
  # SC2154 diabaikan: berkas test_*.sh memakai variabel dari lib.sh/run.sh (SB, OUT, RC, ...)
  out="$(cd "$REPO" && shellcheck -S warning -x --exclude=SC2154 "${files[@]}" 2>&1)"; rc=$?
  [[ "$rc" == 0 ]] || _fail "shellcheck menemukan masalah:"$'\n'"$(head -60 <<<"$out")"
}

t_scripts_have_bash_n() {
  local f bad=""
  while IFS= read -r f; do
    bash -n "$REPO/$f" 2>/dev/null || bad+=" $f"
  done < <(_lint_files)
  [[ -z "$bad" ]] || _fail "bash -n gagal untuk:$bad"
}

t_executables_have_exec_bit() {
  local f bad=""
  for f in install.sh bin/openwa bin/updateopenwa uji/run.sh uji/mocks/docker uji/mocks/apt-get uji/mocks/systemctl uji/mocks/ss; do
    [[ -x "$REPO/$f" ]] || bad+=" $f"
  done
  [[ -z "$bad" ]] || _fail "tidak executable:$bad"
}
