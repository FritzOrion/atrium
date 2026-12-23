#!/usr/bin/env bash
# Tests for privacy-check.sh. Each case runs the check in a throwaway git repo with a made-up denylist,
# so no real personal term or secret is involved.
#
#   scripts/test-privacy-check.sh     (`make test-scripts` runs it with macOS's bash 3.2;
#                                      `make test-docker` runs it on Linux)
#
# Every value the check must catch is assembled at run time, so this file holds none of them and
# passes the check itself. Keep it working in bash 3.2.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/privacy-check.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
passed=0
failed=0
cases=0
repo=""

# Pieces for the values the check must catch.
at='@'
dashes='-----'
users='/Us''ers'
zeros='0000000000000000000000000000000000000000'
# The made-up personal terms in every test repo's denylist.
term='fernhollow'
name='Quokka Zanzibar'

# rep CHAR COUNT: CHAR repeated COUNT times.
rep() { printf "%${2}s" "" | tr ' ' "$1"; }

# new_repo: a fresh repo in $repo with the check, a made-up denylist and a no-reply identity.
new_repo() {
  cases=$((cases + 1))
  repo="$work/repo$cases"
  mkdir -p "$repo/scripts" "$repo/private"
  cp "$check" "$repo/scripts/privacy-check.sh"
  git -C "$repo" init -q
  git -C "$repo" config user.name "Test Runner"
  git -C "$repo" config user.email "test-runner${at}users.noreply.github.com"
  git -C "$repo" config commit.gpgsign false
  printf '# Made-up terms for tests\n%s\n\n%s  \n' "$name" "$term" >"$repo/private/denylist.txt"
  printf 'private/\n' >"$repo/.gitignore"
}

# stage PATH CONTENT: writes a file into $repo and stages it, even where .gitignore would skip it.
stage() {
  mkdir -p "$(dirname "$repo/$1")"
  printf '%s\n' "$2" >"$repo/$1"
  git -C "$repo" add -f -- "$1"
}

# commit MESSAGE [GIT OPTIONS...]: commits what's staged and prints the commit's ID.
commit() {
  local message=$1
  shift
  git -C "$repo" "$@" commit -q -m "$message"
  git -C "$repo" rev-parse HEAD
}

# run ARGS...: runs the check in $repo; sets $status and leaves its output in $work/out.
run() {
  status=0
  (cd "$repo" && "$BASH" scripts/privacy-check.sh "$@") >"$work/out" 2>&1 || status=$?
}

record() { # OK NAME
  if [[ $1 == yes ]]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAIL: %s (exit %s)\n' "$2" "$status" >&2
    sed 's/^/    /' "$work/out" >&2
  fi
}

# expect_pass NAME ARGS...: the check must pass.
expect_pass() {
  local label=$1
  shift
  run "$@"
  if [[ $status -eq 0 ]]; then record yes "$label"; else record no "$label"; fi
}

# expect_block NAME TEXT ARGS...: the check must fail, saying TEXT.
expect_block() {
  local label=$1 text=$2
  shift 2
  run "$@"
  if [[ $status -eq 1 ]] && grep -qF -- "$text" "$work/out"; then record yes "$label"; else record no "$label"; fi
}

# --- Staged files --------------------------------------------------------------------------------

new_repo
stage README.md "Plain words about Atrium."
expect_pass "a clean file" --staged

new_repo
stage notes.md "Lunch with QUOKKA zanzibar."
expect_block "a personal term, in any case" "personal term" --staged

new_repo
stage "docs/$term-plan.md" "Plain words."
expect_block "a personal term in a file name" "file names contain a personal term" --staged

# Each value is shaped like a real one; none is.
secrets=(
  "sk-ant-api03-$(rep a 40)"
  "sk-$(rep A 48)"
  "sk-proj-$(rep b 30)_$(rep c 10)"
  "sk-svcacct-$(rep d 30)"
  "sk-admin-$(rep e 30)"
  "AIza$(rep f 35)"
  "GOCSPX-$(rep g 28)"
  "ya29.$(rep h 40)"
  "1//0$(rep i 40)"
  "FlyV1 fm2_$(rep j 60)"
  "fm2_$(rep k 60)"
  "re_$(rep l 8)_$(rep m 24)"
  "ghp_$(rep n 36)"
  "github_pat_$(rep o 60)"
  "AKIA$(rep P 16)"
  "xoxb-$(rep 1 12)"
  "sk_live_$(rep q 24)"
  "rk_live_$(rep r 24)"
  "//registry.npmjs.org/:_authToken=npm_$(rep v 36)"
  "eyJ$(rep s 20).eyJ$(rep t 20).$(rep u 20)"
  "${dashes}BEGIN OPENSSH PRIVATE KEY${dashes}"
  "${dashes}BEGIN PRIVATE KEY${dashes}"
)
for secret in "${secrets[@]}"; do
  new_repo
  stage config.txt "token = $secret"
  expect_block "the secret ${secret:0:12}…" "looks like a secret" --staged
done

new_repo
stage notes.md "A task-list, the sk- prefix, AKIA alone, ghp_abc, ya29, re_try_later and eyJ."
expect_pass "words that only start like a secret" --staged

new_repo
stage contact.md "Write to pat${at}fernmail.com."
expect_block "an email address" "email address" --staged

new_repo
stage contact.md "noreply${at}anthropic.com, x${at}users.noreply.github.com, a${at}example.com, b${at}example.org"
expect_pass "allowed email addresses" --staged

new_repo
stage paths.md "Open ${users}/zed/Projects."
expect_block "a home-directory path" "home-directory path" --staged

new_repo
stage paths.md "Shared files live in ${users}/Shared."
expect_pass "an allowed home-directory path" --staged

forbidden=(
  private/plan.md .env .env.local config/.env Keys/AuthKey.p8 cert.p12 server.pem tls.key
  App.mobileprovision credentials.json google-credentials-prod.json client_secret_42.apps.json
  .claude/settings.local.json
  Config/Private.xcconfig Dev.local.xcconfig id_ed25519 login.keychain-db .netrc data/atrium.sqlite atrium.db-wal
)
for path in "${forbidden[@]}"; do
  new_repo
  stage "$path" "x"
  expect_block "the file $path" "must never be committed" --staged
done

new_repo
stage .env.example "API_KEY="
expect_pass "an .env.example" --staged

new_repo
stage server/.npmrc "auto-install-peers=true"
expect_pass "an .npmrc without a token" --staged

# --- Git identity --------------------------------------------------------------------------------

new_repo
git -C "$repo" config user.email "zed${at}fernmail.com"
stage a.md "x"
expect_block "a personal git email" "GitHub no-reply address" --staged

new_repo
git -C "$repo" config user.name "$name"
stage a.md "x"
expect_block "a personal git name" "use the GitHub login" --staged

new_repo
git -C "$repo" config user.name "zedhollow42"
stage README.md "Clone it from github.com/ZedHollow42/atrium."
expect_block "the git login in a file" "or the git login" --staged

new_repo
git -C "$repo" config user.name "zed"
stage README.md "Zed's notes."
expect_pass "a git name too short to check" --staged

# --- Denylist ------------------------------------------------------------------------------------

new_repo
rm "$repo/private/denylist.txt"
stage a.md "x"
expect_block "no denylist" "denylist.txt is missing or empty" --staged

new_repo
printf '# Nothing yet\n\n   \n' >"$repo/private/denylist.txt"
stage a.md "x"
expect_block "a denylist with no terms" "denylist.txt is missing or empty" --staged

new_repo
rm "$repo/private/denylist.txt"
stage a.md "x"
export ATRIUM_PRIVACY_ALLOW_NO_DENYLIST=1
expect_pass "no denylist, explicitly allowed" --staged
unset ATRIUM_PRIVACY_ALLOW_NO_DENYLIST

# --- Commit messages -----------------------------------------------------------------------------

new_repo
printf 'Add the planner\n# %s only appears in a comment, which git drops\n' "$term" >"$work/message"
expect_pass "a clean message" --message "$work/message"

new_repo
printf 'Notes from %s\n' "$term" >"$work/message"
expect_block "a personal term in a message" "personal term" --message "$work/message"

new_repo
printf 'Fix\n\nCo-Authored-By: Claude <noreply%santhropic.com>\n' "$at" >"$work/message"
expect_pass "the co-author trailer" --message "$work/message"

new_repo
git -C "$repo" config user.name "zedhollow42"
printf "Merge branch 'main' of github.com/zedhollow42/atrium\n" >"$work/message"
expect_block "the git login in a message" "or the git login" --message "$work/message"

# --- Pushes --------------------------------------------------------------------------------------

new_repo
stage a.md "Plain words."
base=$(commit "First")
stage b.md "Ping pat${at}fernmail.com"
head=$(commit "Second")
expect_block "a pushed change with an email" "email address" --push "$head" "$base" refs/heads/main
expect_pass "a new branch with only clean commits" --push "$base" "$zeros" refs/heads/main

new_repo
stage a.md "x"
head=$(commit "First" -c user.email="zed${at}fernmail.com")
expect_block "a pushed commit by a personal email" "GitHub no-reply address" --push "$head" "$zeros"

new_repo
stage a.md "x"
head=$(commit "About $term")
expect_block "a pushed message with a personal term" "personal term" --push "$head" "$zeros"

new_repo
stage a.md "x"
head=$(commit "First")
expect_block "a branch name with a personal term" "branch or tag name" --push "$head" "$zeros" "refs/heads/$term-notes"
expect_pass "a plain branch name" --push "$head" "$zeros" refs/heads/feature/planner

new_repo
git -C "$repo" config user.name "zedhollow42"
stage a.md "x"
head=$(commit "First")
expect_pass "commits by the git login" --push "$head" "$zeros" refs/heads/main
expect_block "a branch named after the git login" "branch or tag name" --push "$head" "$zeros" refs/heads/zedhollow42

# --- Usage ---------------------------------------------------------------------------------------

new_repo
run --bogus
if [[ $status -eq 2 ]]; then record yes "an unknown option"; else record no "an unknown option"; fi

printf 'privacy-check tests: %d passed, %d failed (bash %s)\n' "$passed" "$failed" "${BASH_VERSION%%(*}"
[[ $failed -eq 0 ]]
