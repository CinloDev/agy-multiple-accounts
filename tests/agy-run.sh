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
unset GH_TOKEN GITHUB_TOKEN
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$scratch/bin"

# Exercise the public launcher without a real bus, keyring, or account.
cat > "$scratch/bin/stub" <<'STUB'
#!/usr/bin/env bash
case ${0##*/} in
  dbus-run-session)
    [[ ${CHECK_GH_TOKEN:-} != yes || ! ${GH_TOKEN+x}${GITHUB_TOKEN+x} ]] || exit 43
    shift; exec "$@" ;;
  dbus-daemon)
    [[ ${FAKE_BUS_FAILURE:-} != yes ]] || exit 42
    printf 'unix:abstract=agy-test-bus\n'
    exec /bin/sleep 30 ;;
  gnome-keyring-daemon)
    [[ ${CHECK_GH_TOKEN:-} != yes || ! ${GH_TOKEN+x}${GITHUB_TOKEN+x} ]] || exit 44
    exit 0 ;;
  gdbus) printf '(%s,)\n' "$FAKE_SECRET_SERVICE" ;;
  sleep) [[ $FAKE_SECRET_SERVICE == true ]] && exec /bin/sleep "$@"; exit 0 ;;
  gh)
    case "$*" in
      'auth token --hostname github.com')
        [[ "$HOME" == "$HOST_HOME" ]] || exit 41
        printf '<gh called>\n' >> "$GH_CALLS"
        if [[ ${FAKE_GH_LOGIN:-} == yes ]]; then
          printf 'test-github-token\n'
        else
          printf 'private gh error\n' >&2
          exit 1
        fi ;;
      'auth git-credential get')
        [[ -n ${GH_TOKEN:-} ]] || exit 1
        cat > /dev/null
        printf 'username=x-access-token\npassword=%s\n' "$GH_TOKEN" ;;
      *) exit 41 ;;
    esac ;;
  agy)
    profile=${HOME%/home}
    printf '<%s>\n' "${profile##*/}" "$@"
    if [[ ${CHECK_GH_TOKEN:-} == yes ]]; then
      if ( : <&3 ) 2>/dev/null; then exit 45; fi
      case ${GH_TOKEN:-} in
        test-github-token) printf '<github available>\n' ;;
        '') printf '<github unavailable>\n' ;;
        *) exit 42 ;;
      esac
    fi
    if [[ ${CHECK_GIT:-} == yes ]]; then
      mapfile -t values < <(git config --get-all credential.https://github.com.helper)
      printf '<helper:%s>\n' "${values[@]}"
      printf '<name:%s>\n' "$(git config user.name)"
      printf '<email:%s>\n' "$(git config user.email)"
      printf '<insteadof:%s>\n' "$(git config --get-all url.https://github.com/.insteadOf)"
      printf '<credential:%s>\n' "$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | grep '^password=')"
      while IFS='=' read -r key value; do
        [[ $key == GIT_CONFIG_* && $value == *test-github-token* ]] && printf '<token in %s>\n' "$key"
      done < <(env)
      [[ ! -e $HOME/.gitconfig ]] || printf '<profile .gitconfig>\n'
    fi
    if [[ ${CHECK_STDIN:-} == yes ]]; then
      IFS= read -r line && [[ $line == 'interactive input' ]] || exit 46
    fi
    if [[ -n ${AGY_READY:-} ]]; then
      printf '%s\n' "$$" > "$AGY_READY"
      exec /bin/sleep 30
    fi
    exit "${FAKE_AGY_EXIT:-0}" ;;
esac
STUB
chmod +x "$scratch/bin/stub"
for stub in dbus-run-session dbus-daemon gnome-keyring-daemon gdbus sleep gh agy; do
  ln -s stub "$scratch/bin/$stub"
done

expect() {
  local code=$1 stdout=$2 stderr=$3 actual=0 failed=0
  shift 3
  "${launch[@]}" "$launcher" "$@" > "$scratch/out" 2> "$scratch/err" || actual=$?
  if [[ ${check_trace:-} == yes ]]; then
    if grep -Fq 'test-github-token' "$scratch/err"; then
      printf 'credential appeared in the launcher trace\n' >&2
      return 1
    fi
    grep -v '^+ ' "$scratch/err" > "$scratch/untraced-err" || [[ $? == 1 ]] || return 1
    mv "$scratch/untraced-err" "$scratch/err"
  fi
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
  FAKE_SECRET_SERVICE=false expect 1 '' $'agy-run: private Secret Service did not become ready\n' --no-gh alpha --example
}

keyring_ready() {
  FAKE_SECRET_SERVICE=true FAKE_AGY_EXIT=7 expect 7 $'<alpha>\n<--example>\n<two words>\n' '' --no-gh alpha --example 'two words'
}

rotation_flag_named_profile() {
  mkdir -p "$AGY_ACCOUNTS_DIR/--with-gh" "$AGY_ACCOUNTS_DIR/personal"
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-rotation-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  local failed=0
  expect 0 $'<--with-gh>\n<personal>\n<github unavailable>\n' '' --no-gh --next personal || failed=1
  if [[ -e $GH_CALLS ]]; then
    printf 'rotation with --no-gh called gh\n' >&2
    failed=1
  fi
  cmp "$AGY_ACCOUNTS_DIR/.rr" <(printf '%s' --with-gh) || failed=1
  expect 0 $'<personal>\n<github available>\n' '' --with-gh --next || failed=1
  # Default mode: the first argument decides, never the picked directory name.
  expect 0 $'<--with-gh>\n<github available>\n' '' --next || failed=1
  cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n') || failed=1
  return "$failed"
}

rotation_legacy_list() {
  mkdir -p "$AGY_ACCOUNTS_DIR/--list"
  export FAKE_SECRET_SERVICE=true
  export HOST_HOME="$HOME" GH_CALLS="$scratch/legacy-list-calls" FAKE_GH_LOGIN=no
  expect 0 $'--list\n' '' --no-gh --next personal &&
    cmp "$AGY_ACCOUNTS_DIR/.rr" <(printf '%s' --list) &&
    [[ ! -e $AGY_ACCOUNTS_DIR/--list/home ]] &&
    [[ ! -e $GH_CALLS ]] &&
    expect 0 $'--list\n' $'agy-run: no GitHub CLI login for github.com; starting without GitHub access (run gh auth login in your normal terminal, or use --no-gh)\n' --next personal &&
    cmp "$GH_CALLS" <(printf '<gh called>\n') &&
    [[ ! -e $AGY_ACCOUNTS_DIR/--list/home ]]
}

rotation() {
  mkdir -p "$AGY_ACCOUNTS_DIR/bravo" "$AGY_ACCOUNTS_DIR/alpha"
  export FAKE_SECRET_SERVICE=true
  expect 0 $'<alpha>\n<--example>\n' '' --no-gh --next --example &&
    expect 0 $'<bravo>\n' '' --no-gh --next &&
    expect 0 $'<alpha>\n' '' --no-gh --next
}

github_opt_in() {
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  expect 0 $'<alpha>\n<--with-gh>\n<github unavailable>\n' '' --no-gh alpha --with-gh &&
    [[ ! -e $GH_CALLS ]] &&
    expect 0 $'<alpha>\n<--example>\n<github available>\n' '' --with-gh alpha --example &&
    expect 0 $'<alpha>\n<github available>\n' '' --with-gh --next &&
    expect 0 $'<alpha>\n<github unavailable>\n' '' --no-gh --next &&
    cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n')
}

github_login_failure() {
  local error=$'agy-run: no GitHub CLI login for github.com; run gh auth login in your normal terminal\n'
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-failure-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=no
  expect 1 '' "$error" --with-gh alpha &&
    expect 0 '' '' --list &&
    expect 0 $'<alpha>\n' '' --no-gh alpha &&
    expect 0 $'<bravo>\n' '' --no-gh bravo &&
    expect 0 $'<alpha>\n' '' --no-gh --next &&
    expect 1 '' "$error" --with-gh --next &&
    expect 0 $'<bravo>\n' '' --no-gh --next &&
    cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n')
}

keyring_real() {
  local code=0
  # Use the real service with a fresh profile and an inert replacement for agy.
  PATH="$system_path" FAKE_AGY_EXIT=7 "$launcher" --no-gh alpha --example > "$scratch/out" 2> "$scratch/err" || code=$?
  if [[ $code != 7 ]]; then
    printf 'expected fake CLI status 7 with the real keyring, got %s\n' "$code" >&2
    grep -xF 'agy-run: private Secret Service did not become ready' "$scratch/err" >&2 || true
    return 1
  fi
  cmp "$scratch/out" <(printf '<alpha>\n<--example>\n') &&
    ! grep -q '^agy-run:' "$scratch/err"
}

github_requires_cli() {
  local minimal_path="$scratch/bash-only"
  mkdir -p "$minimal_path"
  ln -s "$(command -v bash)" "$minimal_path/bash"
  ln -s "$(command -v diff)" "$minimal_path/diff"
  PATH="$minimal_path" expect 1 '' $'agy-run: --with-gh requires the GitHub CLI (gh) on PATH\n' --with-gh alpha &&
    expect 0 '' '' --list
}

github_real_keyring() {
  local gh_path="$scratch/gh-only"
  mkdir -p "$gh_path"
  ln -s "$scratch/bin/stub" "$gh_path/gh"
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-real-calls"
  export FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  PATH="$gh_path:$system_path" CHECK_STDIN=yes FAKE_AGY_EXIT=7 expect 7 \
    $'<alpha>\n<github available>\n' '' --with-gh alpha <<< 'interactive input'
}

probe_bus_launcher() {
  mkdir -p "$gh_path"
  ln -s "$scratch/bin/stub" "$gh_path/gh"
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-isolated-calls"
  export FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes DBUS_PROBE_PID="$scratch/dbus-probe-pid"
  export REAL_DBUS_RUNNER REAL_DBUS_DAEMON
  REAL_DBUS_RUNNER=$(PATH="$system_path" command -v dbus-run-session) || return 1
  REAL_DBUS_DAEMON=$(PATH="$system_path" command -v dbus-daemon) || return 1
  cat > "$gh_path/dbus-run-session" <<'WRAPPER'
#!/usr/bin/env bash
if [[ ${0##*/} == dbus-daemon && ${PROBED_RUNNER:-} == yes ]]; then
  exec "$REAL_DBUS_DAEMON" "$@"
fi
printf '%s\n' "$$" > "$DBUS_PROBE_PID"
failed=0
if [[ ${GH_TOKEN+x}${GITHUB_TOKEN+x}${github_token+x} ]]; then
  printf 'credential variable exported to D-Bus runner\n' >&2
  failed=1
fi
for arg; do
  if [[ $arg == *test-github-token* ]]; then
    printf 'credential present in D-Bus runner arguments\n' >&2
    failed=1
  fi
  if [[ -z ${AGY_READY:-} && -p $arg ]] && timeout 1 grep -Fxq 'test-github-token' -- "$arg"; then
    printf 'credential readable from path in D-Bus launcher arguments\n' >&2
    failed=1
  fi
done
for fd in /proc/$$/fd/*; do
  case ${fd##*/} in 0|1|2|255) continue ;; esac
  if [[ -p $fd ]]; then
    printf 'pipe or FIFO inherited by D-Bus runner: fd %s\n' "${fd##*/}" >&2
    failed=1
  fi
done
(( failed == 0 )) || exit 43
case ${0##*/} in
  dbus-daemon) exec "$REAL_DBUS_DAEMON" "$@" ;;
  *) export PROBED_RUNNER=yes; exec "$REAL_DBUS_RUNNER" "$@" ;;
esac
WRAPPER
  chmod +x "$gh_path/dbus-run-session"
  ln -s dbus-run-session "$gh_path/dbus-daemon"
}

github_runner_isolation() {
  local gh_path="$scratch/gh-isolation" check_trace=yes
  local -a launch=(bash -ax)
  probe_bus_launcher || return 1
  PATH="$gh_path:$system_path" GH_TOKEN=host-env GITHUB_TOKEN=host-env expect 0 \
    $'<alpha>\n<github available>\n' '' --with-gh alpha && [[ -s $DBUS_PROBE_PID ]]
}

github_term_cleanup() {
  local gh_path="$scratch/gh-term" launcher_pid bus_pid code=0 i agy_pid failed=0
  probe_bus_launcher || return 1
  # In this case the wrapper must not consume the old FIFO before signaling.
  export AGY_READY="$scratch/agy-ready"
  PATH="$gh_path:$system_path" setsid "$launcher" --with-gh alpha \
    > "$scratch/out" 2> "$scratch/err" &
  launcher_pid=$!
  trap "kill -TERM -- -$launcher_pid 2>/dev/null || true; wait $launcher_pid 2>/dev/null || true" EXIT
  for ((i=0; i<200; i++)); do
    [[ -s $AGY_READY ]] && break
    /bin/sleep 0.02
  done
  if [[ ! -s $AGY_READY || ! -s $DBUS_PROBE_PID ]] ||
      ! read -r agy_pid < "$AGY_READY" || ! read -r bus_pid < "$DBUS_PROBE_PID"; then
    printf 'real session did not reach fake agy\n' >&2
    grep -v 'test-github-token' "$scratch/err" >&2 || true
    return 1
  fi
  kill -TERM "$launcher_pid" || return 1
  wait "$launcher_pid" || code=$?
  [[ $code == 143 ]] || { printf 'expected status 143, got %s\n' "$code" >&2; failed=1; }
  if kill -0 "$bus_pid" 2>/dev/null; then
    printf 'D-Bus launcher survived PID-only TERM\n' >&2
    failed=1
  fi
  cmp "$scratch/out" <(printf '<alpha>\n<github available>\n') || failed=1
  [[ ! -s $scratch/err ]] || failed=1
  return "$failed"
}

github_bus_start_failure() {
  export HOST_HOME="$HOME" GH_CALLS="$scratch/github-bus-failure-calls"
  export FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes FAKE_SECRET_SERVICE=true FAKE_BUS_FAILURE=yes
  local -a launch=(timeout 8)
  expect 1 '' $'agy-run: private D-Bus session did not start\n' --with-gh alpha
}

# PATH with stubs and basic tools, but no gh.
restricted_path() {
  local dir=$1 tool
  mkdir -p "$dir"
  for tool in dbus-run-session gnome-keyring-daemon gdbus sleep agy; do
    ln -sf "$scratch/bin/stub" "$dir/$tool"
  done
  for tool in env bash diff mkdir chmod ln readlink find sort cat flock mktemp rm seq grep dirname; do
    ln -sf "$(PATH="$system_path" command -v "$tool")" "$dir/$tool"
  done
}

github_default_login() {
  export HOST_HOME="$HOME" GH_CALLS="$scratch/default-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  expect 0 $'<alpha>\n<--example>\n<github available>\n' '' alpha --example &&
    cmp "$GH_CALLS" <(printf '<gh called>\n') &&
    expect 0 $'<alpha>\n<github available>\n' '' --next &&
    cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n') &&
    expect 0 $'alpha\n' '' --list &&
    cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n')
}

github_default_no_login() {
  local warning=$'agy-run: no GitHub CLI login for github.com; starting without GitHub access (run gh auth login in your normal terminal, or use --no-gh)\n'
  export HOST_HOME="$HOME" GH_CALLS="$scratch/default-nologin-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=no CHECK_GH_TOKEN=yes
  FAKE_AGY_EXIT=7 expect 7 $'<alpha>\n<--example>\n<github unavailable>\n' "$warning" alpha --example &&
    cmp "$GH_CALLS" <(printf '<gh called>\n')
}

github_default_no_cli() {
  local warning=$'agy-run: GitHub CLI (gh) not found; starting without GitHub access (use --no-gh to hide this)\n'
  local bin="$scratch/restricted"
  restricted_path "$bin"
  export HOST_HOME="$HOME" GH_CALLS="$scratch/default-nocli-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  PATH="$bin" FAKE_AGY_EXIT=3 expect 3 $'<alpha>\n<--example>\n<github unavailable>\n' "$warning" alpha --example &&
    PATH="$bin" expect 0 $'<alpha>\n<github unavailable>\n' "$warning" --next &&
    PATH="$bin" expect 0 $'<alpha>\n<github unavailable>\n' '' --no-gh alpha &&
    [[ ! -e $GH_CALLS ]]
}

github_no_gh_flag() {
  local usage=$'usage: agy-run [--with-gh|--no-gh] <account|--next> [agy args...]  (account: [a-z0-9_-]+)\n'
  export HOST_HOME="$HOME" GH_CALLS="$scratch/no-gh-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes
  expect 0 $'<alpha>\n<--example>\n<github unavailable>\n' '' --no-gh alpha --example &&
    expect 0 $'<alpha>\n<github unavailable>\n' '' --no-gh --next &&
    expect 2 '' "$usage" --no-gh --list &&
    expect 2 '' "$usage" --no-gh --inner &&
    expect 2 '' "$usage" --no-gh --with-gh &&
    expect 2 '' "$usage" --no-gh --no-gh &&
    expect 2 '' "$usage" --no-gh Bad &&
    expect 2 '' "$usage" --with-gh --no-gh &&
    [[ ! -e $GH_CALLS ]]
}

github_next_soft_failure() {
  local warning=$'agy-run: no GitHub CLI login for github.com; starting without GitHub access (run gh auth login in your normal terminal, or use --no-gh)\n'
  mkdir -p "$AGY_ACCOUNTS_DIR/alpha" "$AGY_ACCOUNTS_DIR/bravo"
  export HOST_HOME="$HOME" GH_CALLS="$scratch/next-soft-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=no CHECK_GH_TOKEN=yes
  expect 0 $'<alpha>\n<--example>\n<github unavailable>\n' "$warning" --next --example &&
    cmp "$GH_CALLS" <(printf '<gh called>\n') &&
    expect 0 $'<bravo>\n<github unavailable>\n' "$warning" --next &&
    cmp "$GH_CALLS" <(printf '<gh called>\n<gh called>\n')
}

github_git_config() {
  export HOST_HOME="$HOME" GH_CALLS="$scratch/git-config-calls"
  export FAKE_SECRET_SERVICE=true FAKE_GH_LOGIN=yes CHECK_GH_TOKEN=yes CHECK_GIT=yes
  export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
  printf '[user]\n\tname = Test User\n\temail = test@example.invalid\n' > "$HOME/.gitconfig"
  local expected
  expected=$'<alpha>\n<github available>\n'
  expected+=$'<helper:>\n'"<helper:!'$scratch/bin/gh' auth git-credential>"$'\n'
  expected+=$'<name:Test User>\n<email:test@example.invalid>\n<insteadof:git@github.com:>\n'
  expected+=$'<credential:password=test-github-token>\n'
  expect 0 "$expected" '' alpha &&
    [[ ! -e $AGY_ACCOUNTS_DIR/alpha/home/.gitconfig ]] &&
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.pager GIT_CONFIG_VALUE_0=cat expect 0 "$expected" '' alpha
}

keyring_real_long_path() {
  local padding
  printf -v padding '%090d' 0
  AGY_ACCOUNTS_DIR="$AGY_ACCOUNTS_DIR/$padding" keyring_real
}

launch=()
if (( $# == 0 )); then
  set -- list_profiles list_missing_root keyring_not_ready keyring_ready rotation rotation_legacy_list rotation_flag_named_profile github_default_login github_default_no_login github_default_no_cli github_no_gh_flag github_next_soft_failure github_git_config github_opt_in github_login_failure github_requires_cli github_real_keyring github_runner_isolation github_term_cleanup github_bus_start_failure keyring_real keyring_real_long_path
fi
failed=0
for test_case; do
  export AGY_ACCOUNTS_DIR="$scratch/profiles-$test_case"
  if ( "$test_case" ); then
    printf 'PASS %s\n' "$test_case"
  else
    printf 'FAIL %s\n' "$test_case" >&2
    failed=1
  fi
done
exit "$failed"
