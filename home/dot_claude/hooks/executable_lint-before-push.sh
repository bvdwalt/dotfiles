#!/usr/bin/env bash
# Runs the repo's linters before git push / gh pr create so "lint is clean" claims are real.
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
env_re='([A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+)*'
full_re="^((.*[;&|(])?)[[:space:]]*${env_re}(git[[:space:]]+(-C[[:space:]]+([^[:space:];&|]+)[[:space:]]+)?push|gh[[:space:]]+pr[[:space:]]+create)([[:space:]]|$)"
[[ $cmd =~ $full_re ]] || exit 0
before=${BASH_REMATCH[1]}
git_c=${BASH_REMATCH[6]}

source "$(dirname "${BASH_SOURCE[0]}")/command-dir.sh"
cd "$(command_dir "$before" "$git_c" "$(jq -r '.cwd // empty' <<<"$input")")" || exit 0
root=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$root" || exit 0

fail=0
if [[ -f go.mod ]] && command -v golangci-lint >/dev/null; then
  golangci-lint run ./... >&2 || fail=1
fi
if [[ -f pyproject.toml ]] && grep -q pyrefly pyproject.toml; then
  pyrefly_args=()
  # A repo nested in a parent that ignores it (e.g. a worktree under .claude/worktrees/) would match no files.
  if git -C "$root/.." check-ignore -q "$root" 2>/dev/null; then
    pyrefly_args+=(--use-ignore-files=false)
  fi
  uv run pyrefly check "${pyrefly_args[@]}" >&2 || fail=1
fi
if [[ -f tsconfig.json && -x node_modules/.bin/tsc ]]; then
  node_modules/.bin/tsc --noEmit >&2 || fail=1
fi

if (( fail )); then
  echo "Lint/type check failed. Fix it before pushing." >&2
  exit 2
fi
