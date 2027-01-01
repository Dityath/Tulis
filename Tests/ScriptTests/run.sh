#!/usr/bin/env bash
# Regression tests for the shell scripts in scripts/. Usage: bash Tests/ScriptTests/run.sh
#
# Each case is a function that returns 0 when the correct behaviour holds, 1 when it does not,
# and 2 when its own setup broke. `known_issue` marks a case whose bug still exists: it passes
# while the check returns 1 and fails once the bug is gone, so the mark gets removed with the fix.
# Written for the bash 3.2 that ships with macOS.
set -u
# An inherited CDPATH would change how paths resolve, here and in every case; H12 sets it on purpose where needed.
unset CDPATH

root=$(cd "$(dirname "$0")/../.." && pwd)
tulis="$root/scripts/tulis"
[[ -f "$tulis" ]] || { echo "error: $tulis not found" >&2; exit 1; }
bundle_id="com.dityath.Tulis"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/tulis-script-tests.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM

# `open` would launch the real app; this stand-in records its arguments NUL-separated so that
# a path containing a newline still counts as one argument.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/open" <<'EOF'
#!/bin/sh
printf '%s\0' "$@" > "$OPEN_LOG"
EOF
chmod +x "$tmp/bin/open"

passed=0
failed=0
known=0

# Fresh directory per case with its own HOME, so `cd` falling back to HOME stays inside the sandbox.
new_case() {
  case_dir=$(mktemp -d "$tmp/case.XXXXXX") || return 2
  case_dir=$(cd "$case_dir" && pwd)
  mkdir -p "$case_dir/home"
  export OPEN_LOG="$case_dir/open.log"
}

# run_tulis [NAME=value ...] -- [argument ...]: runs scripts/tulis inside the case directory and sets `status`.
run_tulis() {
  local env_args=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do env_args+=("$1"); shift; done
  shift
  ( cd "$case_dir" && env PATH="$tmp/bin:$PATH" HOME="$case_dir/home" ${env_args[@]+"${env_args[@]}"} \
      bash "$tulis" "$@" ) > "$case_dir/stdout" 2> "$case_dir/stderr"
  status=$?
}

# True when `open` received exactly the given arguments.
opened_with() {
  [[ -f "$OPEN_LOG" ]] || return 1
  printf '%s\0' "$@" | cmp -s - "$OPEN_LOG"
}

describe_open() {
  if [[ -f "$OPEN_LOG" ]]; then
    printf '    open received:'; tr '\0' '|' < "$OPEN_LOG" | sed 's/^/ |/'; printf '\n'
  else
    printf '    open was not called\n'
  fi
  printf '    exit status: %s\n' "$status"
  [[ -s "$case_dir/stderr" ]] && sed 's/^/    stderr: /' "$case_dir/stderr"
  return 0
}

check() {
  local name=$1; shift
  "$@"; local result=$?
  if [[ $result -eq 0 ]]; then
    passed=$((passed + 1)); printf 'PASS  %s\n' "$name"
  else
    failed=$((failed + 1)); printf 'FAIL  %s\n' "$name"
    [[ $result -ge 2 ]] && printf '    setup failed\n'
    describe_open
  fi
}

known_issue() {
  local id=$1 name=$2; shift 2
  "$@"; local result=$?
  if [[ $result -eq 1 ]]; then
    known=$((known + 1)); printf 'KNOWN %s: %s\n' "$id" "$name"
  elif [[ $result -eq 0 ]]; then
    failed=$((failed + 1))
    printf 'FAIL  %s: %s\n    Known issue was not recorded: the bug looks fixed. Remove the known_issue mark from this case in %s.\n' \
      "$id" "$name" "Tests/ScriptTests/run.sh"
  else
    failed=$((failed + 1)); printf 'FAIL  %s: %s\n    setup failed\n' "$id" "$name"; describe_open
  fi
}

# --- scripts/tulis: working behaviour ---------------------------------------------------------

case_new_file() {
  new_case || return 2
  run_tulis -- notes.md
  [[ $status -eq 0 && -f "$case_dir/notes.md" && ! -s "$case_dir/notes.md" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/notes.md"
}

case_existing_file() {
  new_case || return 2
  printf 'keep me\n' > "$case_dir/notes.md" || return 2
  run_tulis -- notes.md
  [[ $status -eq 0 && "$(cat "$case_dir/notes.md")" == "keep me" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/notes.md"
}

case_name_with_spaces() {
  new_case || return 2
  run_tulis -- "my notes.md"
  [[ $status -eq 0 && -f "$case_dir/my notes.md" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/my notes.md"
}

case_no_arguments() {
  new_case || return 2
  run_tulis --
  [[ $status -eq 0 ]] || return 1
  opened_with -b "$bundle_id"
}

case_file_in_subfolder() {
  new_case || return 2
  mkdir "$case_dir/sub" || return 2
  run_tulis -- sub/notes.md
  [[ $status -eq 0 && -f "$case_dir/sub/notes.md" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/sub/notes.md"
}

case_dash_name_after_double_dash() {
  new_case || return 2
  run_tulis -- -- -x
  [[ $status -eq 0 && -f "$case_dir/-x" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/-x"
}

case_unknown_option_first() {
  new_case || return 2
  run_tulis -- -x typo.md
  [[ $status -eq 2 && ! -e "$case_dir/typo.md" && ! -f "$OPEN_LOG" ]]
}

case_unknown_option_after_file_exits_2() {
  new_case || return 2
  run_tulis -- typo.md -x
  [[ $status -eq 2 && ! -f "$OPEN_LOG" ]]
}

case_directory_rejected() {
  new_case || return 2
  mkdir "$case_dir/folder" || return 2
  run_tulis -- folder
  [[ $status -eq 1 && ! -f "$OPEN_LOG" ]]
}

case_missing_parent_rejected() {
  new_case || return 2
  run_tulis -- missing/notes.md
  [[ $status -eq 1 && ! -e "$case_dir/missing" && ! -f "$OPEN_LOG" ]]
}

case_symlink_to_existing_file() {
  new_case || return 2
  printf 'real\n' > "$case_dir/real.md" && ln -s real.md "$case_dir/link.md" || return 2
  run_tulis -- link.md
  [[ $status -eq 0 && "$(cat "$case_dir/real.md")" == "real" ]] || return 1
  opened_with -b "$bundle_id" "$case_dir/link.md" || opened_with -b "$bundle_id" "$case_dir/real.md"
}

# --- scripts/tulis: H12 -----------------------------------------------------------------------

# A dangling link points at a path the user never asked to create.
case_dangling_symlink_creates_nothing() {
  new_case || return 2
  ln -s missing-target.md "$case_dir/link.md" || return 2
  run_tulis -- link.md
  [[ $status -eq 1 && ! -e "$case_dir/missing-target.md" && -L "$case_dir/link.md" && ! -f "$OPEN_LOG" ]]
}

case_invalid_option_after_file_leaves_no_file() {
  new_case || return 2
  run_tulis -- typo.md -x
  [[ $status -eq 2 ]] || return 2
  [[ ! -e "$case_dir/typo.md" ]]
}

case_existing_file_survives_invalid_option() {
  new_case || return 2
  printf 'keep me\n' > "$case_dir/notes.md" || return 2
  run_tulis -- notes.md -x
  [[ $status -eq 2 && "$(cat "$case_dir/notes.md")" == "keep me" ]]
}

case_later_directory_leaves_no_file() {
  new_case || return 2
  mkdir "$case_dir/folder" || return 2
  run_tulis -- typo.md folder
  [[ $status -eq 1 ]] || return 2
  [[ ! -e "$case_dir/typo.md" ]]
}

# Silencing `cd` is not enough: it would still open the file of the same name under CDPATH.
case_cdpath_does_not_redirect() {
  new_case || return 2
  mkdir -p "$case_dir/sub" "$case_dir/other/sub" || return 2
  run_tulis CDPATH="$case_dir/other" -- sub/notes.md
  opened_with -b "$bundle_id" "$case_dir/sub/notes.md"
}

# `cd -- -` means the previous directory, so `--` alone does not protect this name.
case_folder_named_dash() {
  new_case || return 2
  mkdir -- "$case_dir/-" || return 2
  run_tulis -- -- -/notes.md
  opened_with -b "$bundle_id" "$case_dir/-/notes.md"
}

case_cdpath_gives_one_path() {
  new_case || return 2
  mkdir "$case_dir/sub" || return 2
  run_tulis CDPATH="$case_dir" -- sub/notes.md
  [[ -f "$case_dir/sub/notes.md" ]] || return 2
  opened_with -b "$bundle_id" "$case_dir/sub/notes.md"
}

case_dash_folder_resolves_inside_it() {
  new_case || return 2
  mkdir -- "$case_dir/-L" || return 2
  run_tulis -- -- -L/notes.md
  [[ -f "$case_dir/-L/notes.md" ]] || return 2
  opened_with -b "$bundle_id" "$case_dir/-L/notes.md"
}

case_trailing_slash_rejected() {
  new_case || return 2
  run_tulis -- new.md missing/
  [[ $status -eq 1 && ! -e "$case_dir/new.md" && ! -f "$OPEN_LOG" ]]
}

check "tulis: a new file is created empty and opened" case_new_file
check "tulis: an existing file is opened unchanged" case_existing_file
check "tulis: a name with spaces is passed as one path" case_name_with_spaces
check "tulis: no arguments launches the app" case_no_arguments
check "tulis: a file in a subfolder opens by its absolute path" case_file_in_subfolder
check "tulis: -- allows a file named -x" case_dash_name_after_double_dash
check "tulis: an unknown option before any file creates nothing" case_unknown_option_first
check "tulis: an unknown option after a file name exits 2 without opening" case_unknown_option_after_file_exits_2
check "tulis: a directory is rejected" case_directory_rejected
check "tulis: a missing parent directory is rejected" case_missing_parent_rejected
check "tulis: a symlink to an existing file opens it without changing it" case_symlink_to_existing_file

check "tulis: an existing file keeps its content when a later option is invalid" case_existing_file_survives_invalid_option

check "tulis: a dangling symlink is rejected and left alone" case_dangling_symlink_creates_nothing
check "tulis: an invalid option after a file name leaves no empty file behind" case_invalid_option_after_file_leaves_no_file
check "tulis: CDPATH does not turn the path into two lines" case_cdpath_gives_one_path
check "tulis: a folder named -L resolves to that folder" case_dash_folder_resolves_inside_it
check "tulis: CDPATH does not redirect to another folder" case_cdpath_does_not_redirect
check "tulis: a folder named - resolves to that folder" case_folder_named_dash
check "tulis: a directory after a new file name leaves no empty file behind" case_later_directory_leaves_no_file
check "tulis: a path ending in a slash leaves no earlier file behind" case_trailing_slash_rejected

# --- scripts/install.sh: H13 -----------------------------------------------------------------

# Runs a copy of install.sh in a temporary tree, with a stub build and a target inside the case directory.
run_install() {
  grep -q TULIS_INSTALL_APP "$root/scripts/install.sh" || return 2
  local tree="$case_dir/repo"
  mkdir -p "$tree/scripts" "$tree/build/Tulis.app/Contents/Resources" "$case_dir/bin" || return 2
  cp "$root/scripts/install.sh" "$tree/scripts/install.sh" || return 2
  printf '#!/bin/sh\nexit 0\n' > "$tree/scripts/bundle.sh"
  printf 'new\n' > "$tree/build/Tulis.app/Contents/Resources/tulis"
  printf '#!/bin/sh\nexit 0\n' > "$case_dir/bin/lsregister"
  # ditto exists only on macOS; like ditto, this stand-in merges into an existing folder.
  command -v ditto > /dev/null || printf '#!/bin/sh\nmkdir -p "$2" && cp -R "$1/." "$2/"\n' > "$case_dir/bin/ditto"
  chmod +x "$tree/scripts/"*.sh "$case_dir/bin/"*
  ( cd "$tree" && env PATH="$case_dir/bin:$PATH" HOME="$case_dir/home" TULIS_INSTALL_APP="$case_dir/Apps/Tulis.app" \
      TULIS_LSREGISTER="$case_dir/bin/lsregister" bash scripts/install.sh "$case_dir/links" ) > "$case_dir/stdout" 2> "$case_dir/stderr"
  status=$?
}

case_install_fresh() {
  new_case || return 2
  mkdir "$case_dir/Apps" || return 2
  run_install || return 2
  [[ $status -eq 0 && "$(cat "$case_dir/Apps/Tulis.app/Contents/Resources/tulis")" == "new" ]] || return 1
  [[ "$(readlink "$case_dir/links/tulis")" == "$case_dir/Apps/Tulis.app/Contents/Resources/tulis" ]]
}

# A file that the new version no longer has breaks the signature of the installed app.
case_install_removes_stale_files() {
  new_case || return 2
  mkdir -p "$case_dir/Apps/Tulis.app/Contents/Resources" || return 2
  printf 'old\n' > "$case_dir/Apps/Tulis.app/Contents/Resources/stale.txt" || return 2
  run_install || return 2
  [[ $status -eq 0 && "$(cat "$case_dir/Apps/Tulis.app/Contents/Resources/tulis")" == "new" ]] || return 2
  [[ ! -e "$case_dir/Apps/Tulis.app/Contents/Resources/stale.txt" ]]
}

case_install_replaces_dangling_symlink() {
  new_case || return 2
  mkdir -p "$case_dir/Apps" || return 2
  ln -s nowhere "$case_dir/Apps/Tulis.app" || return 2
  run_install || return 2
  [[ $status -eq 0 ]] || return 2
  [[ ! -L "$case_dir/Apps/Tulis.app" && -d "$case_dir/Apps/Tulis.app" ]] || return 1
  [[ "$(cat "$case_dir/Apps/Tulis.app/Contents/Resources/tulis")" == "new" ]]
}

check "install: a fresh install copies the app and links the command" case_install_fresh
check "install: an update leaves no files of the old version behind" case_install_removes_stale_files
check "install: a dangling target symlink is replaced like an old app" case_install_replaces_dangling_symlink

printf '\n%d passed, %d known issues, %d failed\n' "$passed" "$known" "$failed"
[[ $failed -eq 0 ]]
