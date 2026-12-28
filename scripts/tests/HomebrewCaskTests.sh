#!/bin/sh
# usage: sh scripts/tests/HomebrewCaskTests.sh
# Runs the script of the homebrew job in .github/workflows/release.yml against a local tap, with curl and git clone
# replaced, and checks how it updates the cask. It does not touch the network, your HOME, or your Git settings.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

# Reports the status of the command run just before it.
check() {
  if [ "$1" = 0 ]; then echo "ok: $2"; else echo "NG: $2"; failed=1; fi
}

# The job's only run block: the lines indented deeper than its `run: |` key.
awk '/^  homebrew:/ { job = 1; next } job && /^  [^ ]/ { job = 0 }
  job && /^ *run: \|/ { run = 1; indent = index($0, "r"); next }
  run && /[^ ]/ && index($0, substr($0, 1, indent)) == 1 && match($0, /^ */) && RLENGTH < indent { run = 0 }
  run { print substr($0, indent + 2) }' "$root/.github/workflows/release.yml" >"$work/run.sh"
real_git=$(command -v git)
mkdir -p "$work/bin" "$work/home"
# curl prints the file the case prepared, or fails as curl -f does when the case has none.
cat >"$work/bin/curl" <<EOF
#!/bin/sh
echo "\$@" >>"$work/curl.log"
[ -f "$work/sha256" ] || exit 22
cat "$work/sha256"
EOF
# git clone copies the local origin instead of GitHub. Every other git command is the real one.
cat >"$work/bin/git" <<EOF
#!/bin/sh
if [ "\$1" = clone ]; then
  echo "\$@" >>"$work/git.log"
  for last; do :; done
  exec "$real_git" clone -q "$work/origin.git" "\$last"
fi
exec "$real_git" "\$@"
EOF
chmod +x "$work/bin/curl" "$work/bin/git"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 HOME="$work/home"

old_sha=1111111111111111111111111111111111111111111111111111111111111111
new_sha=2222222222222222222222222222222222222222222222222222222222222222
cask() { # version sha256-or-empty [extra line]
  printf 'cask "bookmarkbridge" do\n  version "%s"\n%s\n  url "https://github.com/mjun0812/BookmarkBridge/releases/download/v#{version}/BookmarkBridge.zip"\n%s\nend\n' \
    "$1" "${2:+  sha256 \"$2\"}" "${3:-}"
}

# Makes a bare origin whose main has the given cask, then runs the job script with the given SHA-256 file.
run_case() { # cask-text sha256-file-text-or-empty
  rm -rf "$work/origin.git" "$work/seed" "$work/job" "$work/sha256" "$work/curl.log" "$work/git.log"
  "$real_git" init -q --bare -b main "$work/origin.git"
  "$real_git" init -q -b main "$work/seed"
  mkdir -p "$work/seed/Casks" "$work/job"
  printf '%s\n' "$1" >"$work/seed/Casks/bookmarkbridge.rb"
  "$real_git" -C "$work/seed" add -A
  "$real_git" -C "$work/seed" -c user.name=t -c user.email=t@example.invalid commit -q -m seed
  "$real_git" -C "$work/seed" push -q "$work/origin.git" main
  [ -z "$2" ] || printf '%s\n' "$2" >"$work/sha256"
  (cd "$work/job" && env PATH="$work/bin:$PATH" GITHUB_REF_NAME=v1.2.3 GITHUB_REPOSITORY=mjun0812/BookmarkBridge \
    HOMEBREW_TAP_TOKEN=test-token bash --noprofile --norc -eo pipefail "$work/run.sh" >/dev/null 2>&1)
}
titles() { "$real_git" --git-dir="$work/origin.git" log --format=%s main; }

seeded=$(cask 0.8.0 "$old_sha")
run_case "$seeded" "$new_sha  BookmarkBridge.zip"
check $? "(a) a new version succeeds"
grep -qF "https://github.com/mjun0812/BookmarkBridge/releases/download/v1.2.3/BookmarkBridge.zip.sha256" "$work/curl.log"
check $? "(a) the published SHA-256 file is downloaded"
grep -qF "https://x-access-token:test-token@github.com/mjun0812/homebrew-tap.git" "$work/git.log"
check $? "(a) the tap is cloned with the token"
printf '%s\n' "$(cask 1.2.3 "$new_sha")" >"$work/expected"
"$real_git" --git-dir="$work/origin.git" show main:Casks/bookmarkbridge.rb | cmp -s - "$work/expected"
check $? "(a) only the version and sha256 lines change"
titles | head -1 | grep -qx "chore: bump bookmarkbridge to 1.2.3"
check $? "(a) the commit title names the version"

run_case "$(cask 1.2.3 "$new_sha")" "$new_sha  BookmarkBridge.zip" && [ "$(titles)" = seed ]
check $? "(b) the same version succeeds without a commit"

! run_case "$seeded" "not-a-sha256  BookmarkBridge.zip" && [ "$(titles)" = seed ]
check $? "(c) a malformed SHA-256 fails without a commit"

! run_case "$(cask 0.8.0 "")" "$new_sha  BookmarkBridge.zip" && [ "$(titles)" = seed ]
check $? "(d) a cask without a sha256 line fails without a commit"

! run_case "$(cask 0.8.0 "$old_sha" '  version "0.8.0"')" "$new_sha  BookmarkBridge.zip" && [ "$(titles)" = seed ]
check $? "(e) a cask with two version lines fails without a commit"

! run_case "$seeded" "" && [ "$(titles)" = seed ] && [ ! -e "$work/git.log" ]
check $? "(f) a failed download fails without a commit or a clone"

exit "$failed"
