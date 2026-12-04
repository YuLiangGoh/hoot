#!/bin/bash
# Phase 0, Spike B: how does git behave inside a GUI app's environment?
#
# Finder/login-launched apps get launchd's minimal environment, not your shell's:
# PATH=/usr/bin:/bin:/usr/sbin:/sbin, no shell rc files, SSH_AUTH_SOCK from launchd.
# This runs git the way GitRunner does (GIT_TERMINAL_PROMPT=0, ssh BatchMode) inside that
# environment, and times each case. The goal is "every case finishes fast, none hangs".
#
# Usage: scripts/spikes/git-env-check.sh [private-https-repo-url] [ssh-repo-url]
set -u
PRIVATE_HTTPS="${1:-}"
SSH_URL="${2:-git@github.com:git/git.git}"
PUBLIC_HTTPS="https://github.com/git/git.git"

gui_env=(env -i
  HOME="$HOME" USER="$USER" LOGNAME="$USER" TMPDIR="${TMPDIR:-/tmp}"
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  SSH_AUTH_SOCK="$(launchctl getenv SSH_AUTH_SOCK)"
  LC_ALL=C GIT_TERMINAL_PROMPT=0
  GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15")

run_case() {
  local name="$1"; shift
  local start end status out
  start=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
  out=$("${gui_env[@]}" "$@" 2>&1)
  status=$?
  out=$(printf '%s' "$out" | tail -1)
  end=$(perl -MTime::HiRes=time -e 'printf "%.2f", time')
  printf '%-34s exit=%-3s %6.2fs  %s\n' "$name" "$status" "$(echo "$end - $start" | bc)" "${out:0:90}"
}

echo "git found by GitLocator order:"
for p in /opt/homebrew/bin/git /usr/local/bin/git /usr/bin/git; do
  [ -x "$p" ] && echo "  $p  ($("$p" --version))"
done
echo "credential.helper (global): $(git config --global credential.helper || echo none)"
echo "SSH agent socket from launchd: $(launchctl getenv SSH_AUTH_SOCK || echo none)"
echo

GIT=$(for p in /opt/homebrew/bin/git /usr/local/bin/git /usr/bin/git; do [ -x "$p" ] && echo "$p" && break; done)
run_case "git on GUI PATH"                 sh -c 'command -v git'
run_case "HTTPS public ls-remote"          "$GIT" ls-remote --heads "$PUBLIC_HTTPS" master
run_case "HTTPS bad host (network error)"  "$GIT" ls-remote https://nonexistent.invalid/x.git
run_case "SSH ls-remote (BatchMode)"       "$GIT" ls-remote --heads "$SSH_URL"
if [ -n "$PRIVATE_HTTPS" ]; then
  run_case "HTTPS private ls-remote"       "$GIT" ls-remote --heads "$PRIVATE_HTTPS"
fi
