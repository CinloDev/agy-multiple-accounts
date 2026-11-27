#!/usr/bin/env bash
set -euo pipefail

launcher=${AGY_RUN_UNDER_TEST:-$(cd -- "$(dirname -- "$0")/.." && pwd)/agy-run}
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export LC_ALL=C
export HOME="$scratch/home"
export AGY_ACCOUNTS_DIR="$scratch/profiles"
export AGY_BIN="$scratch/bin/agy"
system_path=$PATH
export PATH="$scratch/bin:$PATH"
export XDG_RUNTIME_DIR="$scratch/run"
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$scratch/bin"

# Exercise the public launcher without a real bus, keyring, or account.
cat > "$scratch/bin/stub" <<'STUB'
#!/usr/bin/env bash
case ${0##*/} in
  dbus-run-session) shift; exec "$@" ;;
  gnome-keyring-daemon) exit 0 ;;
  gdbus) printf '(%s,)\n' "$FAKE_SECRET_SERVICE" ;;
  sleep) exit 0 ;;
  agy)
    profile=${HOME%/home}
    printf '<%s>\n' "${profile##*/}" "$@"
    exit "${FAKE_AGY_EXIT:-0}" ;;
esac
STUB
chmod +x "$scratch/bin/stub"
for stub in dbus-run-session gnome-keyring-daemon gdbus sleep agy; do
  ln -s stub "$scratch/bin/$stub"
done

expect() {
  local code=$1 stdout=$2 stderr=$3 actual=0 failed=0
  shift 3
  "$launcher" "$@" > "$scratch/out" 2> "$scratch/err" || actual=$?
  if [[ $actual != "$code" ]]; then
    printf 'expected status %s, got %s\n' "$code" "$actual" >&2
    failed=1
  fi
  printf '%s' "$stdout" > "$scratch/expected-out"
  printf '%s' "$stderr" > "$scratch/expected-err"
  diff -u --label expected-stdout --label actual-stdout "$scratch/expected-out" "$scratch/out" || failed=1
  diff -u --label expected-stderr --label actual-stderr "$scratch/expected-err" "$scratch/err" || failed=1
  return "$failed"
}

list_profiles() {
  mkdir -p "$AGY_ACCOUNTS_DIR/bravo" "$AGY_ACCOUNTS_DIR/alpha" "$AGY_ACCOUNTS_DIR/.hidden"
  touch "$AGY_ACCOUNTS_DIR/not-a-profile" "$AGY_ACCOUNTS_DIR/.rr"
  ln -s alpha "$AGY_ACCOUNTS_DIR/profile-link"
  expect 0 $'alpha\nbravo\n' '' --list
}

list_missing_root() {
  if ! expect 0 '' '' --list; then return 1; fi
  [[ ! -e $AGY_ACCOUNTS_DIR ]]
}

keyring_not_ready() {
  FAKE_SECRET_SERVICE=false expect 1 '' $'agy-run: private Secret Service did not become ready\n' alpha --example
}

keyring_ready() {
  FAKE_SECRET_SERVICE=true FAKE_AGY_EXIT=7 expect 7 $'<alpha>\n<--example>\n<two words>\n' '' alpha --example 'two words'
}

rotation() {
  mkdir -p "$AGY_ACCOUNTS_DIR/bravo" "$AGY_ACCOUNTS_DIR/alpha"
  export FAKE_SECRET_SERVICE=true
  expect 0 $'<alpha>\n<--example>\n' '' --next --example &&
    expect 0 $'<bravo>\n' '' --next &&
    expect 0 $'<alpha>\n' '' --next
}

keyring_real() {
  local code=0
  # Use the real service with a fresh profile and an inert replacement for agy.
  PATH="$system_path" FAKE_AGY_EXIT=7 "$launcher" alpha --example > "$scratch/out" 2> "$scratch/err" || code=$?
  if [[ $code != 7 ]]; then
    printf 'expected fake CLI status 7 with the real keyring, got %s\n' "$code" >&2
    grep -xF 'agy-run: private Secret Service did not become ready' "$scratch/err" >&2 || true
    return 1
  fi
  cmp "$scratch/out" <(printf '<alpha>\n<--example>\n') &&
    ! grep -q '^agy-run:' "$scratch/err"
}

keyring_real_long_path() {
  local padding
  printf -v padding '%090d' 0
  AGY_ACCOUNTS_DIR="$AGY_ACCOUNTS_DIR/$padding" keyring_real
}

if (( $# == 0 )); then
  set -- list_profiles list_missing_root keyring_not_ready keyring_ready rotation keyring_real keyring_real_long_path
fi
failed=0
for test_case; do
  export AGY_ACCOUNTS_DIR="$scratch/profiles-$test_case"
  if "$test_case"; then
    printf 'PASS %s\n' "$test_case"
  else
    printf 'FAIL %s\n' "$test_case" >&2
    failed=1
  fi
done
exit "$failed"
