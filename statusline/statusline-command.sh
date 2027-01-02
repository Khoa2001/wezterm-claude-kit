#!/bin/sh
# Claude Code status line, one line per pane:
#   N repo branch │ ±N ↑N │ script │ pct
# N is the pane number in a rounded solid block (only while the tab has several panes).
# script is the progress of a heavy script of this session or pane, like
# "check 43% ~6m" (only while there is one; see progress_segment).
# Account usage (5h/7d) is not shown here; WezTerm shows it once.
case $0 in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
HERE=$(cd "$HERE" && pwd)
. "$HERE/../lib/git-info.sh"

# Runs every few seconds in every session, so it starts as few processes as it can.
# Everything from stdin and the time, in one jq. A field of a wrong type loses only
# itself, and each ends at its first newline or separator. The unit separator is a
# non-whitespace IFS, so empty fields survive `read`.
us=$(printf '\037')
IFS=$us read -r model_id dir session used now <<EOT
$(jq -r 'def f(g): try (g // "" | tostring) catch "";
  [f(.model.id), f(.workspace.current_dir // .cwd), f(.session_id),
   f(.context_window.used_percentage), (now | floor | tostring)]
  | map(split("\n")[0] // "" | split("\u001f")[0] // "") | join("\u001f")' 2>/dev/null)
EOT
[ -n "$now" ] || now=$(date +%s)

is_num() { case $1 in ''|0?*|*[!0-9]*|???????????*) return 1 ;; esac; }

# --- per-model repo/branch tint ---
case "$model_id" in
  *opus*)   dir_color="38;2;251;164;200"; branch_color="38;2;200;110;220" ;;
  *sonnet*) dir_color="38;2;250;204;110"; branch_color="38;2;230;130;70" ;;
  *haiku*)  dir_color="38;2;110;231;215"; branch_color="38;2;56;160;220" ;;
  *fable*)  dir_color="38;2;196;181;253"; branch_color="38;2;129;140;248" ;;
  *)        dir_color="38;2;76;208;222";  branch_color="38;2;192;103;222" ;;
esac

state_dir=${SESSION_TRACKER_STATE_DIR:-$HOME/.claude/state/panes}

# Terminal this status line sits in: Claude Code gives the script no tty and no
# width, so walk up the parents to the first one with a terminal. Sets tty.
find_tty() {
  tty=""; p=$$; n=0
  while [ "$n" -lt 8 ] && [ -n "$p" ] && [ "$p" -gt 1 ]; do
    read -r p t <<EOT
$(ps -o ppid=,tty= -p "$p" 2>/dev/null)
EOT
    case $t in ''|'?'|'??') ;; *) tty=$t; return 0 ;; esac
    n=$((n + 1))
  done
}

# --- git ---
# Repo and branch are asked for on each run. The numbers and the terminal come from
# <pane>.num for up to 11 seconds (with the 3 of the refresh that stays under 15),
# but only while no hook ran: it rewrites <pane>.json, or empties this file when a
# subagent used a tool.
git_head "$dir"
repo=$GIT_REPO; branch=$GIT_BRANCH
added=0; deleted=0; ahead=""; tty=""

num=""; [ -n "${WEZTERM_PANE:-}" ] && [ -d "$state_dir" ] && num="$state_dir/$WEZTERM_PANE.num"
num_is_newest() {
  [ ! -e "$state_dir/$WEZTERM_PANE.json" ] || [ "$num" -nt "$state_dir/$WEZTERM_PANE.json" ]
}
load_num() {
  [ -n "$num" ] && [ -s "$num" ] && num_is_newest || return 1
  IFS=$us read -r c_at c_session c_dir c_branch c_added c_deleted c_ahead c_tty c_end 2>/dev/null < "$num"
  [ "$c_end" = end ] && [ "$c_session" = "$session" ] && [ "$c_dir" = "$dir" ] && [ "$c_branch" = "$branch" ] || return 1
  is_num "$c_at" && is_num "$c_added" && is_num "$c_deleted" || return 1
  [ "$c_at" -le "$now" ] && [ $(( now - c_at )) -le 11 ] || return 1
  added=$c_added; deleted=$c_deleted; ahead=$c_ahead; tty=$c_tty
}
if ! load_num; then
  # The mark tells below whether a hook emptied the file while git was read: such
  # numbers may be old already, so they are shown but not kept.
  if [ -n "$num" ]; then
    umask 077
    { printf '%s\n' "$$" > "$num"; } 2>/dev/null || num=""
  fi
  if [ -n "$repo" ]; then
    set -- $(git_diff_stat "$dir"); added=$1; deleted=$2
    ahead=$(git_ahead_of_default "$dir")
  fi
  [ -n "${SESSION_TRACKER_COLS:-}" ] || find_tty
  if [ -n "$num" ] && num_is_newest; then
    mark=""; read -r mark 2>/dev/null < "$num"
    if [ "$mark" = "$$" ]; then
      { printf "%s$us%s$us%s$us%s$us%s$us%s$us%s$us%s${us}end\n" "$now" "$session" "$dir" "$branch" \
        "$added" "$deleted" "$ahead" "$tty" > "$num"; } 2>/dev/null
    fi
  fi
fi

# Cap a name at 14 characters, ending in an ellipsis. jq only runs when the byte
# length is over the cap, so plain short names cost nothing and UTF-8 stays whole.
cap() {
  if [ "${#1}" -le 14 ]; then printf "%s" "$1"
  else printf "%s" "$1" | jq -Rrj 'if length > 14 then .[0:13] + "…" else . end'; fi
}

# Branch without its conventional type prefix (feat/, fix/, ...).
short_branch() {
  case $1 in
    feat/*|fix/*|chore/*|refactor/*|docs/*|test/*|perf/*|build/*|ci/*|style/*|revert/*|hotfix/*) printf "%s" "${1#*/}" ;;
    *) printf "%s" "$1" ;;
  esac
}

# Width of the pane. Empty when unknown, which means "never shorten".
tty_cols() {
  [ -n "$1" ] || return 1
  sz=$(stty -f "/dev/$1" size 2>/dev/null || stty -F "/dev/$1" size 2>/dev/null) || return 1
  cols=${sz#* }
}
term_cols() {
  cols=${SESSION_TRACKER_COLS:-}
  [ -n "$cols" ] || tty_cols "$tty" || { find_tty; tty_cols "$tty"; }
}

SEP="\033[90m │ \033[0m"
first=1
sep() { if [ "$first" -eq 1 ]; then first=0; else printf "%b" "$SEP"; fi; }

# Pane number badge, written by wezterm/tracker.lua while the tab has several panes.
# The same hue also colors repo and branch, so a pane reads as one color.
num_w=0
if [ -n "${WEZTERM_PANE:-}" ] && [ -f "$state_dir/$WEZTERM_PANE.pos" ]; then
  read -r pane_no < "$state_dir/$WEZTERM_PANE.pos" 2>/dev/null
  case $pane_no in
    ''|*[!0-9]*) ;;
    *)
      case $(( (pane_no - 1) % 6 )) in
        0) hue="224;108;117" ;; 1) hue="229;192;123" ;; 2) hue="198;120;221" ;;
        3) hue="86;182;194" ;; 4) hue="152;195;121" ;; *) hue="97;175;239" ;;
      esac
      dir_color="38;2;$hue"; branch_color="38;2;$hue"
      badge_fg="46;52;64"
      # half-circle caps (Powerline U+E0B6 / U+E0B4) round the block
      printf "\033[38;2;%sm\356\202\266\033[48;2;%s;38;2;%s;1m%s\033[0m\033[38;2;%sm\356\202\264\033[0m " \
        "$hue" "$hue" "$badge_fg" "$pane_no" "$hue"
      num_w=$(( ${#pane_no} + 3 ))
      ;;
  esac
fi

name=$repo
[ -z "$name" ] && name=$(basename "$dir")

# context percent, computed first because it is the last thing to be dropped
pct=""
[ -n "$used" ] && pct=$(printf "%.0f" "$used")

# Heavy scripts of a project may say how far they are: one file per job,
# <folder>/<pid>, `key=value` lines. Written by tools/flutter_jobs/progress.sh in
# emsv3-mobile, which lists the keys; change both. A job is shown when its session
# or its pane is this one. A job that waits or works counts only while its process
# lives; "ok" stays 2 minutes, "FAIL" 10 minutes. The newest FAIL
# is shown after a job that goes on or ended "ok" later.
# Prints "color|text|time|more|failed", or nothing. It runs in a subshell, so a fault in
# a file can never break the status line.
span() { # seconds, as 40s, 6m or 1h05m
  if [ "$1" -lt 60 ]; then printf "%ss" "$1"
  elif [ "$1" -lt 3600 ]; then printf "%sm" $(( $1 / 60 ))
  else printf "%sh%02dm" $(( $1 / 3600 )) $(( $1 % 3600 / 60 )); fi
}
same_process() { # pid, start time as the writer noted it
  kill -0 "$1" 2>/dev/null || return 1
  [ -z "$2" ] || [ "$(TZ=UTC LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ')" = "$2" ]
}
progress_segment() {
  folder=${SESSION_TRACKER_PROGRESS_DIR:-$HOME/.claude/state/progress}
  my_pane=""; [ -n "${WEZTERM_PANE:-}" ] && my_pane="${WEZTERM_UNIX_SOCKET:-}:$WEZTERM_PANE"
  jobs=0; best_live=0; best_since=0; best=""; failed=""; failed_at=0
  for f in "$folder"/*; do
    case ${f##*/} in *[!0-9]*) continue ;; esac
    [ -f "$f" ] || continue
    pane=""; job_session=""; pid=""; born=""; label=""; state=""; done_pct=""; step=""; ends=""; since=""; at=""
    while IFS='=' read -r k v; do
      case $k in
        pane) pane=$v ;; session) job_session=$v ;; pid) pid=$v ;; born) born=$v ;;
        label) label=$v ;; state) state=$v ;; pct) done_pct=$v ;; step) step=$v ;;
        ends) ends=$v ;; since) since=$v ;; at) at=$v ;;
      esac
    done < "$f"
    { [ -n "$session" ] && [ "$job_session" = "$session" ]; } ||
      { [ -n "$my_pane" ] && [ "$pane" = "$my_pane" ]; } || continue
    case $label in ''|*[!A-Za-z0-9_.-]*|?????????????????*) continue ;; esac
    case $step in *[!A-Za-z0-9_./-]*|?????????????????*) step="" ;; esac
    is_num "$pid" && is_num "$since" && is_num "$at" || continue
    live=0; time=""
    case $state in
      ok) [ $(( now - at )) -lt 120 ] || continue; color="38;2;152;195;121"; text="$label ok" ;;
      fail) [ $(( now - at )) -lt 600 ] || continue; color="38;2;235;111;146"; text="$label FAIL"
        if [ "$at" -ge "$failed_at" ]; then failed_at=$at; failed=$text; fi ;;
      wait|run)
        same_process "$pid" "$born" || continue
        live=1; jobs=$(( jobs + 1 )); from=$since
        # The jobs inside it only wait: one or more in the queue, none at work.
        if [ "$state" = run ]; then
          for g in "$f".wait-* "$f".run-*; do
            [ -f "$g" ] && kill -0 "${g##*-}" 2>/dev/null || continue
            case $g in *.run-*) state=run; break ;; esac
            read -r t < "$g"
            is_num "$t" || t=$now
            if [ "$state" = run ] || [ "$t" -lt "$from" ]; then from=$t; fi
            state=wait
          done
        fi
        [ "$from" -le "$now" ] || from=$now
        if [ "$state" = wait ]; then
          color="38;2;232;180;80"; text="$label waiting"; time=$(span $(( now - from )))
        else
          color="38;2;156;162;175"
          if is_num "$done_pct"; then text="$label $done_pct%"
          elif [ -n "$step" ]; then text="$label $step"
          else text="$label $(span $(( now - since )))"; fi
          if is_num "$ends" && [ "$ends" -gt "$now" ]; then
            left=$(( ends - now ))
            [ "$left" -lt 60 ] || left=$(( left + 59 ))
            time="~$(span "$left")"
          fi
        fi ;;
      *) continue ;;
    esac
    # A job that goes on comes before one that ended, then the newest one.
    if [ "$live" -gt "$best_live" ] || { [ "$live" -eq "$best_live" ] && [ "$since" -ge "$best_since" ]; }; then
      best_live=$live; best_since=$since; best="$color|$text|$time"
    fi
  done
  [ -n "$best" ] || return 0
  more=""; [ "$jobs" -gt 1 ] && more="+$(( jobs - 1 ))"
  case $best in *"|$failed|"*) failed="" ;; esac # it is the text already
  printf "%s|%s|%s" "$best" "$more" "$failed"
}
IFS='|' read -r job_color job_txt job_time job_more job_failed <<EOT
$(progress_segment 2>/dev/null)
EOT

# changed lines (added plus deleted) and commits ahead, as plain text
# (^ stands for the arrow so lengths count columns)
changed=$(( added + deleted ))
diff_plain=""
if [ "$changed" -gt 0 ]; then diff_plain="±$changed"; fi
if [ -n "$ahead" ] && [ "$ahead" -gt 0 ]; then
  diff_plain="${diff_plain:+$diff_plain }^$ahead"
fi

# Fit to the pane: drop diff, then shorten the branch, then drop it, then drop the
# time of the script, then cap the repo, then drop the failed script next to another one, and stop at the first layout that fits. Unknown width shows everything.
show_diff=1; show_branch=1; branch_txt=$branch; name_txt=$name
term_cols
case $cols in ''|*[!0-9]*) cols="" ;; esac
if [ -n "$cols" ]; then
  avail=$(( cols - 2 ))
  # width of: number, repo, branch (with its space), diff, script and percent segment
  fits() {
    w=$num_w
    [ -n "$name_txt" ] && w=$(( w + ${#name_txt} ))
    [ "$show_branch" -eq 1 ] && [ -n "$branch_txt" ] && w=$(( w + 1 + ${#branch_txt} ))
    [ "$show_diff" -eq 1 ] && [ -n "$diff_plain" ] && w=$(( w + 3 + ${#diff_plain} ))
    if [ -n "$job_txt" ]; then
      w=$(( w + 3 + ${#job_txt} ))
      [ -n "$job_time" ] && w=$(( w + 1 + ${#job_time} ))
      [ -n "$job_more" ] && w=$(( w + 1 + ${#job_more} ))
      [ -n "$job_failed" ] && w=$(( w + 2 + ${#job_failed} ))
    fi
    [ -n "$pct" ] && w=$(( w + 3 + ${#pct} + 1 ))
    [ "$w" -le "$avail" ]
  }
  fits || show_diff=0
  fits || branch_txt=$(cap "$(short_branch "$branch")")
  fits || show_branch=0
  fits || job_time=""
  fits || name_txt=$(cap "$name")
  fits || job_failed=""
fi

# repo + branch (repo falls back to the folder name outside a repo)
if [ -n "$name_txt" ]; then
  sep
  printf "\033[1m\033[%sm%s\033[22m\033[0m" "$dir_color" "$name_txt"
  [ "$show_branch" -eq 1 ] && [ -n "$branch_txt" ] && printf " \033[%sm%s\033[0m" "$branch_color" "$branch_txt"
fi

# diff + ahead
if [ "$show_diff" -eq 1 ] && [ -n "$diff_plain" ]; then
  sep
  s=""
  if [ "$changed" -gt 0 ]; then
    printf "\033[38;2;232;180;80m±%s\033[0m" "$changed"
    s=1
  fi
  if [ -n "$ahead" ] && [ "$ahead" -gt 0 ]; then
    [ -n "$s" ] && printf " "
    printf "\033[38;2;156;162;175m↑%s\033[0m" "$ahead"
  fi
fi

# progress of a heavy script
if [ -n "$job_txt" ]; then
  sep
  printf "\033[%sm%s\033[0m" "$job_color" "$job_txt${job_time:+ $job_time}${job_more:+ $job_more}"
  [ -n "$job_failed" ] && printf "\033[38;2;156;162;175m,\033[0m \033[38;2;235;111;146m%s\033[0m" "$job_failed"
fi

# context: percent in a threshold color
if [ -n "$pct" ]; then
  sep
  if [ "$pct" -lt 50 ]; then c="38;2;152;195;121"
  elif [ "$pct" -lt 80 ]; then c="38;2;232;180;80"
  else c="38;2;235;111;146"; fi
  printf "\033[1m\033[%sm%s%%\033[22m\033[0m" "$c" "$pct"
fi
