#!/usr/bin/env zsh
# Exercise the real deploy function with Git and SSH replaced by local stubs.
test_root=${0:A:h}
test_folder=$(mktemp -d)
trap 'rm -rf "$test_folder"' EXIT

compdef() { :; }
source "$test_root/functions.zsh" >/dev/null
cd "$test_folder" || exit 1
calls_file="$test_folder/calls"
output_file="$test_folder/output"

git() {
  print -r -- "git $*" >> "$calls_file"
  [[ "$1 $2" == 'rev-parse --abbrev-ref' ]] && print main
  return 0
}
ssh() {
  print -r -- "ssh $*" >> "$calls_file"
  return 255
}
_deploy_migrations_changed() {
  print -r -- 'migration detection' >> "$calls_file"
  return 0
}

fail() { print -u2 -r -- "FAIL: $1"; cat "$output_file" >&2; exit 1; }

blocked() {
  local label=$1 mode=$2 config=$3
  rm -f deploy.json
  [[ "$config" != absent ]] && print -r -- "$config" > deploy.json
  : > "$calls_file"
  if deploy "$mode" > "$output_file" 2>&1; then fail "$label accepted invalid configuration"; fi
  [[ ! -s "$calls_file" ]] || fail "$label reached Git or SSH before rejecting configuration"
  print -r -- "PASS: $label"
}

blocked 'missing file' --db absent
blocked 'missing database block' --db '{}'
blocked 'missing migration command' --db '{"database":{"path":"data/app.sqlite","validate":"bun run db:health"}}'
blocked 'missing validation command' --db '{"database":{"path":"data/app.sqlite","migrate":"bun run db:migrate"}}'
blocked 'whitespace path' --db '{"database":{"path":"  ","migrate":"migrate","validate":"validate"}}'
blocked 'invalid field type' --db '{"database":{"path":true,"migrate":"migrate","validate":"validate"}}'
blocked 'malformed JSON' --no-db '{'
blocked 'partial auto configuration' --auto '{"database":{"path":"data/app.sqlite"}}'
blocked 'empty auto configuration' --auto '{"database":{}}'

forwarded() {
  local label=$1 mode=$2 config=$3 expected=$4
  print -r -- "$config" > deploy.json
  : > "$calls_file"
  if deploy "$mode" > "$output_file" 2>&1; then fail "$label ignored the SSH interruption"; fi
  command grep -q 'git push origin main' "$calls_file" || fail "$label never reached the push"
  command grep -q '^ssh ' "$calls_file" || fail "$label never reached SSH"
  if [[ "$expected" == db ]]; then
    command grep '^ssh ' "$calls_file" | command grep -q -- '--db' || fail "$label dropped --db"
  else
    if command grep '^ssh ' "$calls_file" | command grep -q -- '--db'; then fail "$label added --db"; fi
  fi
  if command grep -q 'server attempted auto-recovery' "$output_file"; then fail "$label claims recovery after SSH interruption"; fi
  print -r -- "PASS: $label"
}

complete='{"database":{"path":"data/app.sqlite","migrate":"bun run db:migrate","validate":"bun run db:health","migrationsDir":"server/db/migrations"}}'
forwarded 'complete database config' --db "$complete" db
forwarded 'automatic database migration' --auto "$complete" db
forwarded 'explicit code-only mode' --no-db "$complete" no-db
forwarded 'automatic code-only service' --auto '{}' no-db
