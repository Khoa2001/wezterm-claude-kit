#!/bin/sh
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"
SL="$HERE/../statusline/statusline-command.sh"

# No test reads the real progress files; the progress tests set their own folder.
export SESSION_TRACKER_PROGRESS_DIR=/nonexistent

C_GREEN='38;2;152;195;121m'
C_AMBER='38;2;232;180;80m'
C_RED='38;2;235;111;146m'

# render DIR  -> raw status line (with ANSI) using $SD and pane 7 unless NOPANE
render() {
  json=$(printf '{"model":{"display_name":"Sonnet 5.5","id":"claude-sonnet-5-5"},"session_id":"s1","workspace":{"current_dir":"%s"},"context_window":{"used_percentage":%s,"context_window_size":1000000,"current_usage":{"input_tokens":1000,"output_tokens":100,"cache_read_input_tokens":40000,"cache_creation_input_tokens":0}}}' "$1" "${PCT:-41.2}")
  export SESSION_TRACKER_COLS="${COLS:-200}"
  if [ -n "${NOPANE:-}" ]; then
    printf '%s' "$json" | env -u WEZTERM_PANE SESSION_TRACKER_STATE_DIR="${SD:-/nonexistent}" sh "$SL"
  else
    printf '%s' "$json" | WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="${SD:-/nonexistent}" sh "$SL"
  fi
}

plain() { render "$1" | strip_ansi; }

# make_clone ROOT: ROOT/origin (main) and ROOT/api on feat/auth-token,
# 2 commits ahead of origin/main, with 3 added and 1 deleted uncommitted lines.
make_clone() {
  git init -q -b main "$1/origin"
  printf 'l1\nl2\nl3\n' > "$1/origin/f"
  git -C "$1/origin" add f
  git -C "$1/origin" commit -q -m init
  git clone -q "$1/origin" "$1/api"
  git -C "$1/api" checkout -q -b feat/auth-token
  git -C "$1/api" commit -q --allow-empty -m c1
  git -C "$1/api" commit -q --allow-empty -m c2
  printf 'l2\nl3\nn1\nn2\nn3\n' > "$1/api/f"
}

test_shows_repo_branch_diff_ahead() {
  root=$(new_tmp); make_clone "$root"
  out=$(plain "$root/api")
  assert_contains "repo" "$out" "api"
  assert_contains "branch" "$out" "feat/auth-token"
  assert_contains "diff" "$out" "±4"
  assert_contains "ahead" "$out" "↑2"
  assert_not_contains "no base name" "$out" "origin/main"
  assert_not_contains "no model name" "$out" "sonnet"
  assert_contains "ctx" "$out" " 41%"
}

test_no_state_dot() {
  root=$(new_tmp); make_clone "$root"; SD=$(new_tmp)
  for st in needs-you working idle; do
    printf '{"state":"%s"}' "$st" > "$SD/7.json"
    assert_not_contains "no dot for $st" "$(plain "$root/api")" "●"
  done
}

test_no_usage_bars() {
  root=$(new_tmp); make_clone "$root"
  out=$(plain "$root/api")
  assert_not_contains "no 5h" "$out" "5h"
  assert_not_contains "no 7d" "$out" "7d"
  assert_eq "exactly one percent" 1 "$(printf '%s' "$out" | tr -cd '%' | wc -c | tr -d ' ')"
}

test_non_git_dir_omits_git_part() {
  d=$(new_tmp)
  out=$(plain "$d"); rc=$?
  assert_eq "exit 0" 0 "$rc"
  assert_not_contains "no model name" "$out" "sonnet"
  assert_contains "ctx percent" "$out" " 41%"
  assert_not_contains "no ahead" "$out" "↑"
  assert_not_contains "no diff" "$out" "±"
}

test_clean_tree_omits_diff() {
  root=$(new_tmp); make_clone "$root"
  git -C "$root/api" checkout -q -- f
  out=$(plain "$root/api")
  assert_not_contains "no ±0" "$out" "±"
  assert_contains "ahead still shown" "$out" "↑2"
}

test_detached_head_no_error() {
  root=$(new_tmp); make_clone "$root"
  git -C "$root/api" checkout -q --detach HEAD~1
  sha=$(git -C "$root/api" rev-parse --short HEAD)
  out=$(plain "$root/api" 2>&1); rc=$?
  assert_eq "exit 0" 0 "$rc"
  assert_contains "short sha shown" "$out" "$sha"
}

test_no_origin_no_main_omits_ahead() {
  d=$(new_tmp)
  git init -q -b topic "$d/solo"
  git -C "$d/solo" commit -q --allow-empty -m i
  out=$(plain "$d/solo")
  assert_contains "branch" "$out" "topic"
  assert_not_contains "no ahead" "$out" "↑"
}

test_worktree_shows_main_repo_name() {
  root=$(new_tmp); make_clone "$root"
  git -C "$root/api" worktree add -q -b feat/y "$root/wt2"
  out=$(plain "$root/wt2")
  assert_contains "main repo name" "$out" "api"
  assert_contains "worktree branch" "$out" "feat/y"
  assert_not_contains "not dir name" "$out" "wt2"
}

test_no_model_name_tint_kept() {
  d=$(new_tmp)
  for pair in 'opus 251;164;200' 'sonnet 250;204;110' 'haiku 110;231;215' 'fable 196;181;253' 'other 76;208;222'; do
    m=${pair% *}; rgb=${pair#* }
    json=$(printf '{"model":{"id":"claude-%s-5"},"workspace":{"current_dir":"%s"}}' "$m" "$d")
    raw=$(printf '%s' "$json" | env -u WEZTERM_PANE SESSION_TRACKER_STATE_DIR=/nonexistent sh "$SL")
    assert_contains "$m tint on repo" "$raw" "38;2;${rgb}m$(basename "$d")"
    assert_not_contains "$m no name" "$(printf '%s' "$raw" | strip_ansi)" "$m"
  done
  assert_not_contains "no fallback name" "$(printf '%s' "$raw" | strip_ansi)" "claude"
}

test_ctx_has_no_bar() {
  d=$(new_tmp)
  out=$(PCT=45 plain "$d")
  assert_not_contains "no fill" "$out" "━"
  assert_not_contains "no track" "$out" "─"
}

test_ctx_color_follows_thresholds() {
  d=$(new_tmp)
  assert_contains "49 green" "$(PCT=49 render "$d")" "${C_GREEN}"
  assert_contains "50 amber" "$(PCT=50 render "$d")" "${C_AMBER}"
  assert_contains "79 amber" "$(PCT=79 render "$d")" "${C_AMBER}"
  assert_contains "80 red" "$(PCT=80 render "$d")" "${C_RED}"
}

test_ctx_shows_percent_only() {
  d=$(new_tmp)
  out=$(plain "$d")
  assert_contains "percent" "$out" "41%"
  assert_not_contains "no token count" "$out" "41k"
  assert_not_contains "no ctx label" "$out" "ctx"
}

# Width fitting. Layout is "<repo> <branch> | <diff> | <pct>"; the diff goes
# first, then the branch is shortened, then dropped, then the repo is capped.
test_wide_pane_keeps_everything() {
  root=$(new_tmp); make_clone "$root"
  out=$(COLS=52 plain "$root/api")
  assert_contains "diff" "$out" "±4 ↑2"
  assert_contains "branch" "$out" "feat/auth-token"
}

test_narrow_pane_drops_diff_first() {
  root=$(new_tmp); make_clone "$root"
  out=$(COLS=28 plain "$root/api")
  assert_not_contains "no diff" "$out" "±"
  assert_not_contains "no ahead" "$out" "↑"
  assert_contains "branch kept whole" "$out" "feat/auth-token"
  assert_contains "percent kept" "$out" "41%"
}

test_narrower_pane_shortens_then_drops_branch_then_caps_repo() {
  d=$(new_tmp); git init -q -b feat/statusline-model-glyph-ctx "$d/wezterm-claude-kit"
  git -C "$d/wezterm-claude-kit" commit -q --allow-empty -m i
  out=$(COLS=58 plain "$d/wezterm-claude-kit")
  assert_contains "full branch when it fits" "$out" "feat/statusline-model-glyph-ctx"
  out=$(COLS=48 plain "$d/wezterm-claude-kit")
  assert_contains "branch shortened" "$out" "statusline-mo…"
  assert_not_contains "no feat/" "$out" "feat/"
  assert_contains "repo whole" "$out" "wezterm-claude-kit"
  out=$(COLS=28 plain "$d/wezterm-claude-kit")
  assert_not_contains "no branch" "$out" "statusline"
  assert_contains "repo whole" "$out" "wezterm-claude-kit"
  out=$(COLS=22 plain "$d/wezterm-claude-kit")
  assert_contains "repo capped" "$out" "wezterm-claud…"
  assert_contains "percent kept" "$out" "41%"
}

test_short_and_unprefixed_names_kept() {
  d=$(new_tmp); git init -q -b release-2026 "$d/api"
  git -C "$d/api" commit -q --allow-empty -m i
  out=$(plain "$d/api")
  assert_contains "repo" "$out" "api"
  assert_contains "branch kept" "$out" "release-2026"
}

test_ctx_segment_omitted_without_percentage() {
  d=$(new_tmp)
  json='{"model":{"display_name":"Sonnet 5.5","id":"claude-sonnet-5-5"},"workspace":{"current_dir":"'"$d"'"}}'
  out=$(printf '%s' "$json" | SESSION_TRACKER_STATE_DIR=/nonexistent sh "$SL" | strip_ansi); rc=$?
  assert_eq "exit 0" 0 "$rc"
  assert_not_contains "no bar" "$out" "─"
  assert_not_contains "no percent" "$out" "%"
}

test_pane_number() {
  sd=$(new_tmp); printf '3\n' > "$sd/7.pos"
  out=$(SD="$sd" plain /nonexistent)
  assert_contains "rounded badge before repo name" "$out" "$(printf '\356\202\2663\356\202\264') nonexistent"
  raw=$(SD="$sd" render /nonexistent)
  assert_contains "pane 3 hue on repo" "$raw" '38;2;198;120;221m'
  printf '1\n' > "$sd/7.pos"
  raw=$(SD="$sd" render /nonexistent)
  assert_contains "pane 1 hue differs" "$raw" '38;2;224;108;117m'
  out=$(SD="$sd" NOPANE=1 plain /nonexistent)
  assert_not_contains "no badge without pane" "$out" "1 nonexistent"
  printf 'x\n' > "$sd/7.pos"
  out=$(SD="$sd" plain /nonexistent)
  assert_not_contains "junk number ignored" "$out" "x nonexistent"
}

# Progress of heavy scripts. job DIR PID KEY=VALUE...: a job file as
# tools/flutter_jobs/progress.sh in emsv3-mobile writes it; later keys win.
job() {
  f="$1/$2"; id=$2; shift 2
  t=$(date +%s)
  mkdir -p "${f%/*}"
  printf '%s\n' "pane=/run/sock-1:7" session=s1 "pid=$id" \
    "born=$(TZ=UTC LC_ALL=C ps -o lstart= -p "$id" 2>/dev/null | tr -s ' ')" \
    label=check state=run pct= step= ends= "since=$t" "at=$t" "$@" > "$f"
}
# jobs_line DIR [COLS]: the plain line of a plain folder "api" with these jobs
jobs_line() {
  mkdir -p "$1.repo/api"
  COLS="${2:-200}" SESSION_TRACKER_PROGRESS_DIR="$1" WEZTERM_UNIX_SOCKET="${SOCK-/run/sock-1}" plain "$1.repo/api"
}
ago() { echo $(( $(date +%s) - $1 )); }

test_job_states() {
  p=$(new_tmp)/p
  job "$p" $$ state=wait "since=$(ago 250)"
  assert_eq "waiting" "api │ check waiting 4m │ 41%" "$(jobs_line "$p")"
  job "$p" $$ pct=43 "ends=$(ago -330)"
  assert_eq "percent and time left" "api │ check 43% ~6m │ 41%" "$(jobs_line "$p")"
  job "$p" $$ pct=43 "ends=$(ago 5)"
  assert_eq "an end in the past is not shown" "api │ check 43% │ 41%" "$(jobs_line "$p")"
  job "$p" $$ label=golden "since=$(ago 190)"
  assert_eq "nothing known: the time so far" "api │ golden 3m │ 41%" "$(jobs_line "$p")"
  job "$p" $$ label=build "since=$(ago 3920)"
  assert_eq "over an hour" "api │ build 1h05m │ 41%" "$(jobs_line "$p")"
  job "$p" $$ label=ui_check step=3/7
  assert_eq "step" "api │ ui_check 3/7 │ 41%" "$(jobs_line "$p")"
}

test_job_end_shown_for_a_while() {
  p=$(new_tmp)/p
  # 999999 is above the highest process id of macOS: the job is gone.
  job "$p" 999999 state=ok "at=$(ago 100)"
  assert_eq "ok" "api │ check ok │ 41%" "$(jobs_line "$p")"
  job "$p" 999999 state=ok "at=$(ago 121)"
  assert_eq "ok goes after 2 minutes" "api │ 41%" "$(jobs_line "$p")"
  job "$p" 999999 state=fail "at=$(ago 580)"
  assert_eq "FAIL" "api │ check FAIL │ 41%" "$(jobs_line "$p")"
  job "$p" 999999 state=fail "at=$(ago 601)"
  assert_eq "FAIL goes after 10 minutes" "api │ 41%" "$(jobs_line "$p")"
}

test_job_colors() {
  p=$(new_tmp)/p; d=$(new_tmp)
  for pair in "wait $C_AMBER" "ok $C_GREEN" "fail $C_RED"; do
    job "$p" $$ "state=${pair% *}"
    out=$(PCT=1 SESSION_TRACKER_PROGRESS_DIR="$p" render "$d")
    assert_contains "${pair% *} color" "$out" "${pair#* }check"
  done
}

test_job_only_of_this_session_or_pane() {
  p=$(new_tmp)/p
  job "$p" $$ pct=43 session=s2
  assert_contains "same pane, after /clear" "$(jobs_line "$p")" "check 43%"
  job "$p" $$ pct=43 pane=/run/sock-1:8
  assert_contains "same session, other pane" "$(jobs_line "$p")" "check 43%"
  job "$p" $$ pct=43 session=s2 pane=/run/sock-1:8
  assert_not_contains "another pane" "$(jobs_line "$p")" "check"
  job "$p" $$ pct=43 session=s2
  assert_not_contains "same number after a restart of WezTerm" "$(SOCK=/run/sock-2 jobs_line "$p")" "check"
  job "$p" $$ pct=43 session= pane=
  assert_not_contains "nobody's job" "$(NOPANE=1 jobs_line "$p")" "check"
}

test_job_gone_or_number_used_again() {
  p=$(new_tmp)/p
  job "$p" 999999 pct=43
  assert_not_contains "killed job" "$(jobs_line "$p")" "check"
  rm -f "$p/999999"
  job "$p" $$ pct=43 "born=Mon Jan 1 00:00:00 2024"
  assert_not_contains "another process has the number" "$(jobs_line "$p")" "check"
  job "$p" $$ pct=43 born=
  assert_contains "start time not known" "$(jobs_line "$p")" "check 43%"
}

test_job_inside_waits() {
  p=$(new_tmp)/p
  sleep 30 & other=$!
  job "$p" $$ pct=43 "ends=$(ago -330)"
  ago 130 > "$p/$$.wait-$$"
  assert_eq "only waits" "api │ check waiting 2m │ 41%" "$(jobs_line "$p")"
  : > "$p/$$.run-$other"
  assert_eq "another one works" "api │ check 43% ~6m │ 41%" "$(jobs_line "$p")"
  rm -f "$p/$$".*; ago 130 > "$p/$$.wait-999999"
  assert_eq "the one that waited is gone" "api │ check 43% ~6m │ 41%" "$(jobs_line "$p")"
  kill "$other"
}

test_job_several() {
  p=$(new_tmp)/p
  sleep 30 & other=$!
  # Whole minutes: a count of seconds can move on before the line is drawn.
  job "$p" $$ pct=43 "since=$(ago 250)"
  job "$p" "$other" label=golden "since=$(ago 70)"
  assert_contains "newest, and how many more" "$(jobs_line "$p")" "│ golden 1m +1 │"
  job "$p" "$other" label=golden state=ok
  assert_eq "a job that goes on before one that ended" "api │ check 43% │ 41%" "$(jobs_line "$p")"
  rm "$p/$other"
  job "$p" 999998 label=golden state=fail "since=$(ago 60)" "at=$(ago 60)"
  job "$p" 999999 label=test state=fail "since=$(ago 30)" "at=$(ago 30)"
  job "$p" $$ pct=43 "since=$(ago 50)" "ends=$(ago -330)"
  assert_eq "the newest FAIL stays next to it" "api │ check 43% ~6m, test FAIL │ 41%" "$(jobs_line "$p")"
  assert_eq "narrow: FAIL goes last" "api │ check 43% │ 41%" "$(jobs_line "$p" 25)"
  assert_eq "narrow: time left goes before FAIL" "api │ check 43%, test FAIL │ 41%" "$(jobs_line "$p" 35)"
  assert_contains "FAIL is red" "$(PCT=1 SESSION_TRACKER_PROGRESS_DIR="$p" render "$p.repo/api")" "38;2;235;111;146mtest FAIL"
  job "$p" $$ state=ok
  assert_eq "FAIL stays next to a later ok" "api │ check ok, test FAIL │ 41%" "$(jobs_line "$p")"
  rm "$p/$$"
  assert_eq "the newest of two FAIL, once" "api │ test FAIL │ 41%" "$(jobs_line "$p")"
  job "$p" $$ pct=43 "since=$(ago 50)" "ends=$(ago -330)"
  job "$p" 999999 label=test state=fail "at=$(ago 601)"
  job "$p" 999998 label=golden state=fail "at=$(ago 601)"
  assert_eq "not after 10 minutes" "api │ check 43% ~6m │ 41%" "$(jobs_line "$p")"
  kill "$other"
}

test_job_faults_show_nothing() {
  p=$(new_tmp)/p; mkdir -p "$p"
  assert_eq "empty folder" "api │ 41%" "$(jobs_line "$p" 2>&1)"
  : > "$p/12"
  echo junk > "$p/13"
  mkdir "$p/14"
  job "$p" $$ since=x
  assert_eq "files that cannot be read" "api │ 41%" "$(jobs_line "$p" 2>&1)"
  job "$p" $$ since=08
  assert_eq "a number like 08" "api │ 41%" "$(jobs_line "$p" 2>&1)"
  job "$p" $$ 'label=a\033[31m'
  assert_eq "a label with an escape" "api │ 41%" "$(jobs_line "$p" 2>&1)"
  job "$p" $$ pct=x ends=y step='%s' "since=$(ago 70)"
  assert_contains "bad extras are left out" "$(jobs_line "$p" 2>&1)" "│ check 1m │"
}

test_job_in_narrow_pane() {
  p=$(new_tmp)/p; d=$(new_tmp)
  git init -q -b feat/statusline-model-glyph-ctx "$d/wezterm-claude-kit"
  git -C "$d/wezterm-claude-kit" commit -q --allow-empty -m i
  job "$p" $$ pct=43 "ends=$(ago -330)"
  line() { COLS=$1 SESSION_TRACKER_PROGRESS_DIR="$p" plain "$d/wezterm-claude-kit"; }
  assert_eq "branch shortened first" "wezterm-claude-kit statusline-mo… │ check 43% ~6m │ 41%" "$(line 60)"
  assert_eq "branch goes" "wezterm-claude-kit │ check 43% ~6m │ 41%" "$(line 45)"
  assert_eq "time goes" "wezterm-claude-kit │ check 43% │ 41%" "$(line 40)"
  assert_eq "repo capped, percent stays" "wezterm-claud… │ check 43% │ 41%" "$(line 20)"
}

# Numbers kept in <pane>.num. cached ROOT: a clone, a state dir $SD and one render,
# so that 7.num holds "±4" and "↑2". The state file gets
# an old date, because some shells compare whole seconds.
cached() {
  make_clone "$1"; SD=$(new_tmp)
  echo '{}' > "$SD/7.json"; touch -t 202001010000 "$SD/7.json"
  plain "$1/api" > /dev/null
}
# num_set FIELD VALUE: change one field of 7.num (1 is the time)
num_set() {
  awk -v n="$1" -v v="$2" 'BEGIN { FS = OFS = "\037" } { $n = v; print }' "$SD/7.num" > "$SD/n" && mv "$SD/n" "$SD/7.num"
}

test_numbers_are_kept_a_while() {
  root=$(new_tmp); cached "$root"
  assert_eq "private file" 600 "$(stat -f %Lp "$SD/7.num")"
  num_set 5 70
  assert_contains "kept numbers are shown" "$(plain "$root/api")" "±71 ↑2"
  num_set 1 "$(ago 9)"
  assert_contains "still after 9 seconds" "$(plain "$root/api")" "±71 ↑2"
  num_set 1 "$(ago 13)"
  assert_contains "counted again after 12" "$(plain "$root/api")" "±4 ↑2"
  num_set 5 70; num_set 1 "$(ago -60)"
  assert_contains "a time in the future is not used" "$(plain "$root/api")" "±4 ↑2"
}

test_numbers_follow_the_hook() {
  root=$(new_tmp); cached "$root"
  num_set 5 70; touch -t 203001010000 "$SD/7.json"
  assert_contains "state file is newer" "$(plain "$root/api")" "±4"
  assert_eq "not kept then" "" "$(tr -cd '\037' < "$SD/7.num")"
  touch -t 202001010000 "$SD/7.json"; plain "$root/api" > /dev/null
  num_set 5 70
  printf '{"hook_event_name":"PostToolUse","session_id":"s1","agent_id":"a1","cwd":"/"}' |
    WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="$SD" sh "$HERE/../hooks/track-state.sh"
  assert_eq "a subagent tool empties it" "" "$(cat "$SD/7.num")"
  assert_contains "and it is counted again" "$(plain "$root/api")" "±4"
}

# A hook that runs while git is being read. A fake git does its part.
test_numbers_read_during_a_hook_are_not_kept() {
  root=$(new_tmp); make_clone "$root"; mkdir "$root/bin"; real=$(command -v git)
  for act in ": > \"\$SD/7.num\"" "touch -t 203001010000 \"\$SD/7.json\""; do
    SD=$(new_tmp); export SD
    printf '#!/bin/sh\ncase "$*" in *numstat*) %s ;; esac\nexec %s "$@"\n' "$act" "$real" > "$root/bin/git"
    chmod +x "$root/bin/git"
    assert_contains "shown: $act" "$(PATH="$root/bin:$PATH" plain "$root/api")" "±4 ↑2"
    assert_eq "not kept: $act" "" "$(tr -cd '\037' < "$SD/7.num")"
  done
}

test_numbers_of_another_place_are_not_used() {
  root=$(new_tmp); cached "$root"
  for pair in '2 s2' '3 /elsewhere' '4 main' '9 en' '5 x' '6 08'; do
    num_set 5 70; num_set "${pair% *}" "${pair#* }"
    assert_contains "field $pair" "$(plain "$root/api")" "±4 ↑2"
  done
  printf 'junk\n' > "$SD/7.num"
  assert_contains "junk" "$(plain "$root/api")" "±4 ↑2"
}

test_numbers_kept_with_empty_fields() {
  d=$(new_tmp); SD=$(new_tmp)
  git init -q -b topic "$d/solo"; git -C "$d/solo" commit -q --allow-empty -m i
  first=$(render "$d/solo")
  assert_eq "no ahead: same line from the file" "$first" "$(render "$d/solo")"
  assert_contains "file is complete" "$(cat "$SD/7.num")" "end"
  mkdir "$d/plain"; first=$(render "$d/plain")
  assert_eq "no repo: same line from the file" "$first" "$(render "$d/plain")"
  NOPANE=1 plain "$d/solo" > /dev/null
  assert_eq "no pane, no file" "7.num" "$(ls "$SD")"
}

test_unwritable_state_dir_is_harmless() {
  root=$(new_tmp); make_clone "$root"; SD=$(new_tmp); chmod 500 "$SD"
  out=$(plain "$root/api" 2>&1)
  chmod 700 "$SD"
  assert_eq "whole line, no error" "api feat/auth-token │ ±4 ↑2 │ 41%" "$out"
}

test_bad_input_loses_only_the_bad_field() {
  d=$(new_tmp); mkdir "$d/api"; SD=$(new_tmp); printf '2\n' > "$SD/7.pos"
  line() { printf '%s' "$1" | WEZTERM_PANE=7 SESSION_TRACKER_COLS=200 SESSION_TRACKER_STATE_DIR="$SD" sh "$SL" 2>&1 | strip_ansi; }
  # The JSON goes through a variable: bash 3.2 expands its braces inside "$(... "{,}")".
  for bad in '"model":"x"' '"model":{"id":"m"},"session_id":{"a":1}' '"model":[1]'; do
    json="{$bad,\"workspace\":{\"current_dir\":\"$d/api\"},\"context_window\":{\"used_percentage\":41}}"
    assert_contains "$bad" "$(line "$json")" "api │ 41%"
  done
  for ch in '\n' '\u001f'; do
    json="{\"cwd\":\"/a${ch}b\",\"session_id\":\"x${ch}y\",\"context_window\":{\"used_percentage\":41}}"
    assert_eq "$ch in the folder name" "2 a │ 41%" "$(line "$json" | sed 's/[^ -~│]//g')"
  done
  json="{\"cwd\":\"$d/api\",\"context_window\":7}"
  assert_contains "percent of a wrong type" "$(line "$json")" "api"
  assert_contains "not JSON: the badge stays" "$(line 'nope')" "2"
}

# git_head must say what the two single helpers say.
test_git_head_equals_the_helpers() {
  . "$HERE/../lib/git-info.sh"
  root=$(new_tmp); make_clone "$root"; a="$root/api"
  mkdir "$a/sub" "$root/none"; ln -s "$a" "$root/link"
  git -C "$a" worktree add -q -b feat/y "$root/wt"
  git -C "$a" worktree add -q --detach "$root/loose"
  git init -q -b main "$root/fresh"
  git -C "$a" worktree add -q -b same "$root/tagged"; git -C "$a" tag same
  git -C "$a" worktree add -q -b origin "$root/remote" 2>/dev/null
  git clone -q "$a" "$root/stray"; git -C "$root/stray" update-ref refs/tags/HEAD HEAD
  git init -q --bare "$root/bare.git"
  git init -q -b main "$root/super"
  git -C "$root/super" -c protocol.file.allow=always submodule --quiet add "$root/origin" mod
  for d in "$a" "$a/sub" "$root/link" "$root/wt" "$root/loose" "$root/fresh" "$root/tagged" "$root/remote" "$root/stray" \
    "$root/bare.git" "$root/super/mod" "$a/.git" "$root/none" /nonexistent ""; do
    git_head "$d"
    assert_eq "git_head ${d#"$root"/}" "$(git_repo_name "$d")|$(git_branch "$d")" "$GIT_REPO|$GIT_BRANCH"
  done
  assert_eq "ahead" 2 "$(git_ahead_of_default "$a")"
  git -C "$a" remote set-head origin -d
  assert_eq "ahead with no default set" 2 "$(git_ahead_of_default "$a")"
}

for t in test_job_states test_job_end_shown_for_a_while test_job_colors \
  test_job_only_of_this_session_or_pane test_job_gone_or_number_used_again test_job_inside_waits \
  test_job_several test_job_faults_show_nothing test_job_in_narrow_pane test_pane_number test_shows_repo_branch_diff_ahead test_no_state_dot \
  test_no_usage_bars test_non_git_dir_omits_git_part test_clean_tree_omits_diff \
  test_detached_head_no_error test_no_origin_no_main_omits_ahead \
  test_worktree_shows_main_repo_name test_no_model_name_tint_kept \
  test_ctx_has_no_bar test_ctx_color_follows_thresholds \
  test_ctx_shows_percent_only test_wide_pane_keeps_everything test_narrow_pane_drops_diff_first \
  test_narrower_pane_shortens_then_drops_branch_then_caps_repo test_short_and_unprefixed_names_kept test_ctx_segment_omitted_without_percentage \
  test_numbers_are_kept_a_while \
  test_numbers_follow_the_hook \
  test_numbers_read_during_a_hook_are_not_kept \
  test_numbers_of_another_place_are_not_used \
  test_numbers_kept_with_empty_fields \
  test_unwritable_state_dir_is_harmless \
  test_bad_input_loses_only_the_bad_field \
  test_git_head_equals_the_helpers; do
  ( "$t" )
done
finish
