#!/bin/sh
# Git helpers shared by the state hook and the status line. Source this file.
# Every function prints nothing (and returns 0) outside a repo or on any error.

# /usr/bin/git on a Mac is a wrapper that looks the real git up on every run,
# which doubles its time. Take the real one, in the order the wrapper would.
GIT_BIN=git
if [ "$(command -v git)" = /usr/bin/git ]; then
  for _git in /var/db/xcode_select_link/usr/bin/git \
    /Applications/Xcode.app/Contents/Developer/usr/bin/git \
    /Library/Developer/CommandLineTools/usr/bin/git; do
    if [ -x "$_git" ]; then GIT_BIN=$_git; break; fi
  done
fi

# Sets GIT_REPO and GIT_BRANCH to what git_repo_name and git_branch print, with
# one git run in the normal case. Both are empty outside a repo.
git_head() {
  GIT_REPO="" GIT_BRANCH=""
  [ -n "$1" ] || return 0
  if _head=$("$GIT_BIN" -C "$1" rev-parse --path-format=absolute --git-common-dir --abbrev-ref HEAD 2>/dev/null); then
    # Two lines: the common dir and the branch. The second is missing when a branch
    # or tag has the name HEAD.
    case $_head in
      *"
"*) GIT_BRANCH=${_head##*"
"} ;;
      *) GIT_BRANCH=HEAD ;;
    esac
    _head=${_head%"
"*}
    _head=${_head%/*}
    GIT_REPO=${_head##*/}
    [ -n "$GIT_REPO" ] || GIT_REPO=/
  else
    # No repo, or no commit yet.
    GIT_REPO=$(git_repo_name "$1")
    [ -n "$GIT_REPO" ] || return 0
    GIT_BRANCH=HEAD
  fi
  # HEAD stands for detached or no commit yet. "heads/x" is how rev-parse tells the
  # branch x from a tag or a remote x, where symbolic-ref may still say "x".
  case $GIT_BRANCH in HEAD|heads/*) GIT_BRANCH=$(git_branch "$1") ;; esac
}

# Basename of the MAIN worktree root, so a linked worktree reports the main repo.
git_repo_name() {
  [ -n "$1" ] || return 0
  common=$("$GIT_BIN" -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  [ -n "$common" ] || return 0
  basename "$(dirname "$common")"
}

# Current branch, short SHA when detached.
git_branch() {
  [ -n "$1" ] || return 0
  "$GIT_BIN" -C "$1" symbolic-ref --short -q HEAD 2>/dev/null \
    || "$GIT_BIN" -C "$1" rev-parse --short HEAD 2>/dev/null \
    || true
}

# Ref to measure "ahead" against: origin's default branch, else origin/main,
# origin/master, main, master. Never fetches.
git_base_ref() {
  [ -n "$1" ] || return 0
  ref=$("$GIT_BIN" -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
  if [ -n "$ref" ]; then echo "$ref"; return 0; fi
  for c in origin/main origin/master main master; do
    if "$GIT_BIN" -C "$1" rev-parse -q --verify "$c^{commit}" >/dev/null 2>&1; then
      echo "$c"; return 0
    fi
  done
}

# Commits in HEAD that are not in <base>.
git_ahead() {
  [ -n "$1" ] && [ -n "$2" ] || return 0
  "$GIT_BIN" -C "$1" rev-list --count "$2..HEAD" 2>/dev/null
}

# Commits in HEAD that are not in the default branch (see git_base_ref). Tries
# origin's own default first, which is one git run.
git_ahead_of_default() {
  [ -n "$1" ] || return 0
  "$GIT_BIN" -C "$1" rev-list --count refs/remotes/origin/HEAD..HEAD 2>/dev/null \
    || git_ahead "$1" "$(git_base_ref "$1")"
}

# "<added> <deleted>" over staged plus unstaged changes to tracked files.
git_diff_stat() {
  [ -n "$1" ] || { echo "0 0"; return 0; }
  "$GIT_BIN" -C "$1" diff HEAD --numstat 2>/dev/null \
    | awk '{a+=$1; d+=$2} END{printf "%d %d\n", a, d}'
}
