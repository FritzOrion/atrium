#!/usr/bin/env bash
# privacy-check.sh: keeps personal data and secrets out of this public repo.
#
# The git hooks in .githooks run it (enable them with `make bootstrap`):
#   scripts/privacy-check.sh                              staged files + git identity (pre-commit)
#   scripts/privacy-check.sh --message FILE               a commit message (commit-msg)
#   scripts/privacy-check.sh --push LOCAL REMOTE [REF]    commits and a branch about to be pushed (pre-push)
#
# It blocks:
#   - terms listed in private/denylist.txt (gitignored; one per line; any case), in file contents,
#     file names, commit messages, git names and pushed branch names
#   - the git name, which is the owner's GitHub login: commits carry it, but nothing else names it
#   - private keys and the token formats of the services Atrium uses (and a few common others)
#   - email addresses, except GitHub no-reply, example.com/.org/.net and noreply@anthropic.com
#   - absolute home-directory paths such as /Users/<name>
#   - files under private/, .env files, keys, keychains, credentials, local databases,
#     provisioning profiles and local settings
#   - author or committer emails that aren't GitHub no-reply addresses
#
# Without a denylist (a fresh clone, a cloud session) it fails, since it can't check personal terms.
# Restore private/denylist.txt, or set ATRIUM_PRIVACY_ALLOW_NO_DENYLIST=1 where it can't exist.
#
# It can't read images: review screenshots and snapshot images yourself.
# Never bypass it with --no-verify. Fix a false positive here, in a reviewed commit, with a test in
# scripts/test-privacy-check.sh. Keep it working in macOS's bash 3.2 and BSD tools, and on Linux.
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
cd "$root"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

secret_re='-----BEGIN [A-Z ]*PRIVATE KEY-----'                                         # PEM and SSH keys
secret_re+='|sk-ant-[A-Za-z0-9_-]{20,}'                                                 # Anthropic
secret_re+='|sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{32,}'            # OpenAI
secret_re+='|AIza[0-9A-Za-z_-]{35}|GOCSPX-[A-Za-z0-9_-]{20,}'                           # Google keys
secret_re+='|ya29\.[A-Za-z0-9_-]{20,}|1//0[A-Za-z0-9_-]{30,}'                           # Google OAuth tokens
secret_re+='|FlyV1 [A-Za-z0-9_+/=,-]{20,}|fm[12][a-z]?_[A-Za-z0-9_+/=-]{40,}'           # Fly.io
secret_re+='|re_[A-Za-z0-9]{8}_[A-Za-z0-9]{20,}'                                        # Resend
secret_re+='|gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{50,}'                    # GitHub
secret_re+='|AKIA[0-9A-Z]{16}|xox[abpr]-[A-Za-z0-9-]{10,}|[rs]k_live_[A-Za-z0-9]{20,}'  # AWS, Slack, Stripe
secret_re+='|npm_[A-Za-z0-9]{36}'                                                        # npm (an .npmrc may hold one)
secret_re+='|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'          # signed tokens (JWT)
email_re='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
email_ok='^(noreply@anthropic\.com|noreply@github\.com|git@github\.com|[^@]+@users\.noreply\.github\.com|[^@]+@example\.(com|org|net))$'
home_re='/(Users|home)/[A-Za-z0-9._-]+'
# A match can end in a sentence's full stop.
home_ok='^/(Users|home)/(Shared|runner|you|username)\.*$'
path_re='^private/|(^|/)\.env(\.|$)|(^|/)[^/]*(credentials|client_secret)[^/]*\.json$'
path_re+='|\.(p8|p12|pem|key|mobileprovision|provisionprofile|keychain|keychain-db)$|(^|/)id_(rsa|dsa|ecdsa|ed25519)$'
path_re+='|(^|/)\.(netrc|pypirc)$|\.(sqlite|sqlite3|db)(-wal|-shm)?$'
path_re+='|(^|/)\.claude/settings\.local\.json$|(^|/)Private\.xcconfig$|\.local\.xcconfig$'
path_ok='(^|/)\.env\.example$'

fail() { printf 'privacy-check: %s\n' "$1" >&2; failures=$((failures + 1)); }

# report MESSAGE FILE: fail, showing up to 20 lines of FILE, if FILE isn't empty.
report() {
  if [[ -s "$2" ]]; then
    fail "$1"
    sed -n '1,20s/^/    /p' "$2" >&2
  fi
}

# Reads "location:match" lines and keeps those whose match isn't allowed by regex $1.
unallowed() {
  local line
  while IFS= read -r line; do
    printf '%s\n' "${line##*:}" | grep -Eiq -e "$1" || printf '%s\n' "$line"
  done
}

denylist="$tmp/denylist"
if [[ -f private/denylist.txt ]]; then
  { grep -vE '^[[:space:]]*(#|$)' private/denylist.txt || true; } | sed 's/[[:space:]]*$//' >"$denylist"
else
  : >"$denylist"
fi
if [[ ! -s "$denylist" ]]; then
  if [[ "${ATRIUM_PRIVACY_ALLOW_NO_DENYLIST:-}" == 1 ]]; then
    printf 'privacy-check: warning: private/denylist.txt is missing or empty, so personal terms are not checked\n' >&2
  else
    fail "private/denylist.txt is missing or empty, so personal terms can't be checked. Restore it, or set ATRIUM_PRIVACY_ALLOW_NO_DENYLIST=1 where it can't exist (see CLAUDE.md)."
  fi
fi

# What contents, file names, messages and branch names must not contain: the denylist, plus the git
# name (the owner's GitHub login), which only a commit's author and committer may carry. A name of
# three letters or fewer is too likely to be an ordinary word, so it's left out.
terms="$tmp/terms"
cp "$denylist" "$terms"
login="$(git config user.name || true)"
if [[ ${#login} -ge 4 ]]; then
  printf '%s\n' "$login" >>"$terms"
fi

# check_identity NAME EMAIL LABEL
check_identity() {
  if ! printf '%s\n' "$2" | grep -Eq -e '@users\.noreply\.github\.com$|^noreply@github\.com$'; then
    fail "$3 email must be a GitHub no-reply address, not '$2' (see CLAUDE.md)"
  fi
  if [[ -s "$denylist" ]] && printf '%s\n' "$1" | grep -qiF -f "$denylist"; then
    fail "$3 name contains a personal term; use the GitHub login"
  fi
}

# check_paths FILE: FILE lists repo paths, one per line.
check_paths() {
  { grep -E -e "$path_re" "$1" || true; } | { grep -Ev -e "$path_ok" || true; } >"$tmp/hits"
  report "these files must never be committed:" "$tmp/hits"
  if [[ -s "$terms" ]]; then
    { grep -i -F -f "$terms" "$1" || true; } >"$tmp/hits"
    report "these file names contain a personal term (from private/denylist.txt, or the git login):" "$tmp/hits"
  fi
}

# check_text FILE LABEL: content checks on a plain text file.
check_text() {
  if [[ -s "$terms" ]]; then
    { grep -a -n -i -F -f "$terms" "$1" || true; } >"$tmp/hits"
    report "$2 contains a personal term (from private/denylist.txt, or the git login):" "$tmp/hits"
  fi
  { grep -a -n -E -e "$secret_re" "$1" || true; } >"$tmp/hits"
  report "$2 contains what looks like a secret:" "$tmp/hits"
  { grep -a -n -o -E -e "$email_re" "$1" || true; } | unallowed "$email_ok" >"$tmp/hits"
  report "$2 contains an email address:" "$tmp/hits"
  { grep -a -n -o -E -e "$home_re" "$1" || true; } | unallowed "$home_ok" >"$tmp/hits"
  report "$2 contains a home-directory path:" "$tmp/hits"
}

# check_index: the staged content of every tracked text file, plus the git identity.
check_index() {
  git diff --cached --name-only --diff-filter=ACMR >"$tmp/paths"
  check_paths "$tmp/paths"
  if [[ -s "$terms" ]]; then
    { git grep --cached -I -n -i -F -f "$terms" || true; } >"$tmp/hits"
    report "staged files contain a personal term (from private/denylist.txt, or the git login):" "$tmp/hits"
  fi
  { git grep --cached -I -n -E -e "$secret_re" || true; } >"$tmp/hits"
  report "staged files contain what looks like a secret:" "$tmp/hits"
  { git grep --cached -I -n -o -E -e "$email_re" || true; } | unallowed "$email_ok" >"$tmp/hits"
  report "staged files contain an email address:" "$tmp/hits"
  { git grep --cached -I -n -o -E -e "$home_re" || true; } | unallowed "$home_ok" >"$tmp/hits"
  report "staged files contain a home-directory path:" "$tmp/hits"
  check_identity "$(git config user.name || true)" "$(git config user.email || true)" "git user"
}

# check_push LOCAL_SHA REMOTE_SHA [REMOTE_REF]: every commit about to be published, and the name it's
# published under.
check_push() {
  local range sha an ae cn ce
  if [[ -n "${3:-}" && -s "$terms" ]] && printf '%s\n' "$3" | grep -qiF -f "$terms"; then
    fail "the branch or tag name '$3' contains a personal term (from private/denylist.txt, or the git login)"
  fi
  if [[ "$2" =~ ^0+$ ]]; then range=("$1" --not --remotes); else range=("$2..$1"); fi
  git log --format='%H%x09%an%x09%ae%x09%cn%x09%ce' "${range[@]}" >"$tmp/commits"
  while IFS=$'\t' read -r sha an ae cn ce; do
    check_identity "$an" "$ae" "commit ${sha:0:7} author"
    check_identity "$cn" "$ce" "commit ${sha:0:7} committer"
  done <"$tmp/commits"
  git log --format='%B' "${range[@]}" >"$tmp/messages"
  check_text "$tmp/messages" "a commit message"
  { git log --format= --name-only --diff-filter=ACMR "${range[@]}" | sort -u || true; } >"$tmp/paths"
  check_paths "$tmp/paths"
  { git log --format= -p --no-color --no-ext-diff --no-textconv "${range[@]}" | grep -a '^+' | grep -av '^+++ ' || true; } >"$tmp/added"
  check_text "$tmp/added" "a pushed change"
}

case "${1:---staged}" in
  --staged) check_index ;;
  --message)
    { grep -av '^#' "$2" || true; } >"$tmp/message"
    check_text "$tmp/message" "the commit message"
    ;;
  --push) check_push "$2" "$3" "${4:-}" ;;
  *)
    printf 'usage: %s [--staged | --message FILE | --push LOCAL_SHA REMOTE_SHA [REMOTE_REF]]\n' "$0" >&2
    exit 2
    ;;
esac

if ((failures > 0)); then
  printf 'privacy-check: blocked (%d problem(s)). This repo is public; see CLAUDE.md.\n' "$failures" >&2
  exit 1
fi
