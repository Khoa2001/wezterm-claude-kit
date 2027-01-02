#!/bin/sh
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"
HOOK="$HERE/../hooks/track-state.sh"

# Never play real sounds from tests; sound tests opt in.
export SESSION_TRACKER_SOUND_NEEDS=""
# Never write to the real task names.
export SESSION_TRACKER_TASK_DIR="$TEST_TMP_ROOT/tasks"

# fire EVENT [EXTRA_JSON_FIELDS]
# Pipes a hook payload into the hook. Uses $SD as state dir, $CWD (default $PWD),
# pane 7 unless NOPANE is set.
fire() {
  ev=$1
  extra=${2:+,$2}
  payload=$(printf '{"hook_event_name":"%s","session_id":"s1","cwd":"%s"%s}' "$ev" "${CWD:-$PWD}" "$extra")
  if [ -n "${NOPANE:-}" ]; then
    printf '%s' "$payload" | env -u WEZTERM_PANE SESSION_TRACKER_STATE_DIR="$SD" sh "$HOOK"
  else
    printf '%s' "$payload" | WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="$SD" sh "$HOOK"
  fi
}

state() { jq -r .state "$SD/7.json" 2>/dev/null; }

test_maps_working_events() {
  SD=$(new_tmp)
  for ev in UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure; do
    fire "$ev"
    assert_eq "working: $ev" working "$(state)"
  done
}

test_maps_needs_you_events() {
  SD=$(new_tmp)
  fire PermissionRequest;  assert_eq "needs-you: PermissionRequest" needs-you "$(state)"
  fire Stop;               fire StopFailure
  assert_eq "needs-you: StopFailure" needs-you "$(state)"
  fire Stop;               fire Notification '"notification_type":"permission_prompt"'
  assert_eq "needs-you: Notification permission_prompt" needs-you "$(state)"
}

test_notification_other_type_keeps_state() {
  SD=$(new_tmp)
  fire Stop
  fire Notification '"notification_type":"auth_success"'
  assert_eq "other notification keeps idle" idle "$(state)"
}

test_stop_and_sessionstart_are_idle() {
  SD=$(new_tmp)
  fire PreToolUse; fire Stop
  assert_eq "Stop is idle" idle "$(state)"
  fire PreToolUse; fire SessionStart
  assert_eq "SessionStart is idle" idle "$(state)"
}

test_sessionend_removes_file() {
  SD=$(new_tmp)
  fire Stop
  fire SessionEnd
  assert_file_missing "SessionEnd removes file" "$SD/7.json"
}

test_subagent_event_ignored_after_stop() {
  SD=$(new_tmp)
  fire Stop
  fire PreToolUse '"agent_id":"a1"'
  assert_eq "subagent tool event does not revive" idle "$(state)"
}

test_no_wezterm_pane_is_noop() {
  SD=$(new_tmp)
  out=$(NOPANE=1 fire Stop 2>&1); rc=$?
  assert_eq "exit 0 without pane" 0 "$rc"
  assert_eq "no output without pane" "" "$out"
  assert_eq "no files without pane" 0 "$(ls -A "$SD" | wc -l | tr -d ' ')"
}

test_invalid_json_is_noop() {
  SD=$(new_tmp)
  printf 'not json' | WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="$SD" sh "$HOOK"
  assert_eq "exit 0 on bad json" 0 "$?"
  assert_file_missing "no file on bad json" "$SD/7.json"
  printf '' | WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="$SD" sh "$HOOK"
  assert_eq "exit 0 on empty stdin" 0 "$?"
}

test_unwritable_dir_exits_zero() {
  base=$(new_tmp)
  : > "$base/afile"
  SD="$base/afile"
  fire Stop
  assert_eq "exit 0 when dir is a file" 0 "$?"
}

test_non_git_cwd_has_empty_repo_and_branch() {
  SD=$(new_tmp)
  CWD=$(new_tmp)
  fire Stop
  assert_eq "repo empty" "" "$(jq -r .repo "$SD/7.json")"
  assert_eq "branch empty" "" "$(jq -r .branch "$SD/7.json")"
}

test_worktree_reports_main_repo_and_own_branch() {
  SD=$(new_tmp)
  root=$(new_tmp)
  git init -q -b main "$root/api"
  git -C "$root/api" commit -q --allow-empty -m init
  git -C "$root/api" worktree add -q -b feat/x "$root/wt"
  CWD="$root/wt"
  fire Stop
  assert_eq "worktree repo is main repo name" api "$(jq -r .repo "$SD/7.json")"
  assert_eq "worktree branch" feat/x "$(jq -r .branch "$SD/7.json")"
}

test_sessionstart_prunes_files_older_than_7_days() {
  SD=$(new_tmp)
  echo '{}' > "$SD/99.json"
  touch -t "$(date -v-10d +%Y%m%d%H%M)" "$SD/99.json"
  echo '{}' > "$SD/98.json"
  fire SessionStart
  assert_file_missing "old file pruned" "$SD/99.json"
  assert_file_exists "fresh other file kept" "$SD/98.json"
}

test_output_is_always_valid_json() {
  SD=$(new_tmp)
  for ev in UserPromptSubmit PermissionRequest Stop SessionStart; do
    fire "$ev"
    jq empty "$SD/7.json" 2>/dev/null
    assert_eq "valid json after $ev" 0 "$?"
  done
}

test_state_file_has_expected_fields() {
  SD=$(new_tmp)
  fire SessionStart
  assert_eq "state file keys" "branch,cwd,repo,session_id,since,state,ts" "$(jq -r 'keys | join(",")' "$SD/7.json")"
  assert_eq "ts is a number" number "$(jq -r '.ts | type' "$SD/7.json")"
  fire Stop
  assert_eq "finished turn adds done" "branch,cwd,done,repo,session_id,since,state,ts" "$(jq -r 'keys | join(",")' "$SD/7.json")"
}

# task_after PROMPT -> the task in pane 7 after PROMPT (JSON string body) in a new session
task_after() {
  SD=$(new_tmp); SESSION_TRACKER_TASK_DIR="$SD/tasks"
  fire UserPromptSubmit "\"prompt\":\"$1\""
  jq -r '.task // "none"' "$SD/7.json"
}

test_phylactery_names_the_task() {
  assert_eq "task name" parent-payments "$(task_after '/phylactery parent-payments')"
  assert_eq "task name, spaces around" parent-payments "$(task_after '/phylactery   parent-payments  ')"
  assert_eq "task name of one word" payments "$(task_after '/phylactery payments')"
  assert_eq "task name, more words" parent-payments "$(task_after '/phylactery parent-payments start with PR 3')"
  assert_eq "task name, more lines" parent-payments "$(task_after '/phylactery parent-payments\nstart with PR 3')"
  assert_eq "save has no name" none "$(task_after '/phylactery')"
  assert_eq "plain words are no name" none "$(task_after '/phylactery save this')"
  assert_eq "a path is no name" none "$(task_after '/phylactery ../../x-y')"
  assert_eq "other command" none "$(task_after '/phylactery-x parent-payments')"
  assert_eq "command inside a sentence" none "$(task_after 'run /phylactery parent-payments')"
  assert_eq "command on a later line" none "$(task_after 'see this\n/phylactery parent-payments')"
  assert_eq "other prompt" none "$(task_after 'fix login-bug')"
}

test_task_lives_with_its_session() {
  SD=$(new_tmp); SESSION_TRACKER_TASK_DIR="$SD/tasks"
  task() { jq -r '.task // "none"' "$SD/7.json"; }
  fire UserPromptSubmit '"prompt":"/phylactery one-task"'
  fire PreToolUse; fire Stop
  assert_eq "task kept through the turn" one-task "$(task)"
  fire UserPromptSubmit '"prompt":"go on"'
  assert_eq "task kept on the next prompt" one-task "$(task)"
  fire UserPromptSubmit '"prompt":"/phylactery"'
  assert_eq "task kept on save" one-task "$(task)"
  fire SessionEnd
  fire SessionStart '"source":"clear","session_id":"s2"'
  assert_eq "new session after /clear has no task" none "$(task)"
  fire SessionStart '"source":"resume"'
  assert_eq "resumed session has its task again" one-task "$(task)"
  fire UserPromptSubmit '"prompt":"/phylactery two-task"'
  assert_eq "a new pick up replaces it" two-task "$(task)"
  fire UserPromptSubmit '"prompt":"/phylactery bad-id","session_id":"../s3"'
  assert_file_missing "odd session id writes nothing" "$SD/s3"
  touch -t "$(date -v-40d +%Y%m%d%H%M)" "$SD/tasks/s1"
  fire SessionStart
  assert_eq "resume after 40 days shows the task" two-task "$(task)"
  fire UserPromptSubmit
  assert_eq "resume after 40 days keeps the task" two-task "$(task)"
  assert_eq "only the task file is left" s1 "$(ls -A "$SD/tasks")"
  touch -t "$(date -v-40d +%Y%m%d%H%M)" "$SD/tasks/s1"
  fire SessionStart '"session_id":"s2"'
  assert_file_missing "old task name pruned" "$SD/tasks/s1"
}

test_unwritable_task_dir_is_harmless() {
  SD=$(new_tmp); : > "$SD/afile"; SESSION_TRACKER_TASK_DIR="$SD/afile/tasks"
  out=$(fire UserPromptSubmit '"prompt":"/phylactery one-task"' 2>&1); rc=$?
  assert_eq "exit 0, unwritable task dir" 0 "$rc"
  assert_eq "no output, unwritable task dir" "" "$out"
  assert_eq "state still written" working "$(state)"
}

# stop MESSAGE [EXTRA_JSON_FIELDS] -> a Stop whose reply is MESSAGE (JSON string body)
stop() { fire Stop "\"last_assistant_message\":\"$1\"${2:+,$2}"; }

# is_done -> "true" when pane 7 is marked as finished and not seen yet
is_done() { jq -r '.done // false' "$SD/7.json"; }

test_stop_with_question_is_needs_you() {
  SD=$(new_tmp)
  for msg in 'Push now?' 'Done.\n\nPush now?\n\n(one more line)\nlast line' 'Push now?**' 'Ok?”' 'Commit? 🙂' \
    'Bạn chọn cách 1, 2 hay 3？' 'Run `make test`. Then push?' '```\ncode\n```\nShip it?'; do
    fire UserPromptSubmit
    stop "$msg"
    assert_eq "question: $msg" needs-you "$(state)"
    assert_eq "question has no done: $msg" false "$(is_done)"
  done
}

test_stop_without_question_is_idle_and_done() {
  SD=$(new_tmp)
  for msg in 'All tests pass.' 'Why? Because.' 'Is it? No.\nline 2\nline 3\nline 4' \
    'Done.\n```\nWHERE id = ?\n```' 'Use `colou?r`' 'See https://a.b/c?x' 'See (https://a.b/c?)' ''; do
    fire UserPromptSubmit
    stop "$msg"
    assert_eq "plain: $msg" idle "$(state)"
    assert_eq "plain is done: $msg" true "$(is_done)"
  done
  fire UserPromptSubmit; fire Stop
  assert_eq "no reply text is idle" idle "$(state)"
  fire UserPromptSubmit; fire Stop '"last_assistant_message":{"odd":"shape?"}'
  assert_contains "odd reply shape still writes a state" " idle needs-you " " $(state) "
}

test_sessionstart_is_not_done() {
  SD=$(new_tmp)
  fire Stop; fire SessionStart
  assert_eq "new session has no done" false "$(is_done)"
}

test_pending_work_is_not_done() {
  SD=$(new_tmp)
  stop 'Waiting for the agents.' '"background_tasks":[{"id":"t1","type":"subagent","status":"running"}],"session_crons":[]'
  assert_eq "subagent running" false "$(is_done)"
  assert_eq "subagent running is idle" idle "$(state)"
  stop 'Will check again later.' '"background_tasks":[],"session_crons":[{"id":"c1","schedule":"0 9 * * *","recurring":true,"prompt":"p"}]'
  assert_eq "scheduled wakeup" false "$(is_done)"
  stop 'Server is up.' '"background_tasks":[{"id":"t2","type":"shell","status":"running","command":"npm run dev"}],"session_crons":[]'
  assert_eq "a background shell alone is done" true "$(is_done)"
  stop 'Done.' '"background_tasks":[],"session_crons":[]'
  assert_eq "empty lists are done" true "$(is_done)"
  stop 'Push now?' '"background_tasks":[{"id":"t1","type":"subagent","status":"running"}]'
  assert_eq "a question wins over pending work" needs-you "$(state)"
}

test_each_stop_gets_a_new_since() {
  SD=$(new_tmp)
  fire Stop
  jq '.since = 100' "$SD/7.json" > "$SD/x" && mv "$SD/x" "$SD/7.json"
  fire Stop
  assert_eq "idle to idle" 1 "$([ "$(since)" -gt 100 ] && echo 1 || echo 0)"
  fire PermissionRequest
  jq '.since = 100' "$SD/7.json" > "$SD/x" && mv "$SD/x" "$SD/7.json"
  stop 'Push now?'
  assert_eq "needs-you to needs-you" 1 "$([ "$(since)" -gt 100 ] && echo 1 || echo 0)"
}

test_interrupt() {
  SD=$(new_tmp)
  fire UserPromptSubmit
  fire Interrupt '"source":"user","reason":"stop","via":"terminal"'
  assert_eq "Esc is idle" idle "$(state)"
  assert_eq "Esc is not done" false "$(is_done)"
  fire PermissionRequest
  fire Interrupt '"source":"user","reason":"permission_denied"'
  assert_eq "Esc at a prompt clears needs-you" idle "$(state)"
  for src in system session; do
    fire UserPromptSubmit
    fire Interrupt "\"source\":\"$src\",\"reason\":\"other\""
    assert_eq "$src interrupt is idle" idle "$(state)"
    assert_eq "$src interrupt is done" true "$(is_done)"
  done
  fire UserPromptSubmit
  fire Interrupt
  assert_eq "no source counts as the user" false "$(is_done)"
}

test_idle_prompt_keeps_idle() {
  SD=$(new_tmp)
  fire Stop
  fire Notification '"notification_type":"idle_prompt"'
  assert_eq "idle_prompt does not turn a finished pane red" idle "$(state)"
}

test_subagent_permission_request_needs_you() {
  SD=$(new_tmp)
  fire PreToolUse
  fire PermissionRequest '"agent_id":"a1"'
  assert_eq "subagent permission prompt is needs-you" needs-you "$(state)"
}

test_subagent_notification_needs_you() {
  SD=$(new_tmp)
  fire PreToolUse
  fire Notification '"agent_id":"a1","notification_type":"permission_prompt"'
  assert_eq "subagent notification is needs-you" needs-you "$(state)"
}

test_question_tools_are_needs_you() {
  SD=$(new_tmp)
  for tool in AskUserQuestion ExitPlanMode; do
    fire PreToolUse "\"tool_name\":\"$tool\""
    assert_eq "PreToolUse $tool is needs-you" needs-you "$(state)"
    fire PostToolUse "\"tool_name\":\"$tool\""
    assert_eq "PostToolUse $tool is working again" working "$(state)"
  done
  fire PreToolUse '"tool_name":"Bash"'
  assert_eq "ordinary tool is working" working "$(state)"
}

# since -> prints .since of pane 7 in $SD
since() { jq -r '.since' "$SD/7.json"; }

test_since_kept_when_state_unchanged() {
  SD=$(new_tmp)
  fire UserPromptSubmit
  jq '.since = 100' "$SD/7.json" > "$SD/x" && mv "$SD/x" "$SD/7.json"
  fire PostToolUse
  assert_eq "since kept while working" 100 "$(since)"
}

test_since_reset_when_state_changes() {
  SD=$(new_tmp)
  fire UserPromptSubmit
  jq '.since = 100' "$SD/7.json" > "$SD/x" && mv "$SD/x" "$SD/7.json"
  fire PermissionRequest
  assert_eq "since reset on change" 1 "$([ "$(since)" -gt 100 ] && echo 1 || echo 0)"
}

test_since_without_old_field_is_now() {
  SD=$(new_tmp)
  fire UserPromptSubmit
  jq 'del(.since)' "$SD/7.json" > "$SD/x" && mv "$SD/x" "$SD/7.json"
  fire PostToolUse
  assert_eq "since numeric" 1 "$([ "$(since)" -gt 100 ] && echo 1 || echo 0)"
}

test_since_with_corrupt_old_file() {
  SD=$(new_tmp)
  printf '{bad' > "$SD/7.json"
  fire UserPromptSubmit; rc=$?
  assert_eq "exit 0" 0 "$rc"
  assert_eq "since numeric" 1 "$([ "$(since)" -gt 100 ] && echo 1 || echo 0)"
}

# fake_player DIR -> writes DIR/player (logs its args to DIR/played) and prints its path
fake_player() {
  printf '#!/bin/sh\necho "$@" >> "%s/played"\n' "$1" > "$1/player"
  chmod +x "$1/player"
  echo "$1/player"
}

# sound_setup -> fresh state dir $SD, player dir $P, and a fake player in use
sound_setup() {
  SD=$(new_tmp); P=$(new_tmp)
  export SESSION_TRACKER_PLAYER=$(fake_player "$P") SESSION_TRACKER_SOUND_NEEDS=/x/need.aiff
}

# wait_for PATH -> true once PATH exists (up to ~10s)
wait_for() {
  i=0
  while [ "$i" -lt 100 ]; do
    [ -e "$1" ] && return 0
    sleep 0.1; i=$((i + 1))
  done
  return 1
}

count() { if [ -e "$P/played" ]; then wc -l < "$P/played" | tr -d ' '; else echo 0; fi; }

# rings EXPECTED -> how many times the fake player ran. The player is detached:
# wait up to 10 s for the expected count, then a moment more to catch extra rings.
rings() {
  i=0
  while [ "$(count)" -lt "$1" ] && [ "$i" -lt 100 ]; do
    sleep 0.1; i=$((i + 1))
  done
  sleep 0.5
  count
}

question='"tool_name":"AskUserQuestion"'
plan='"tool_name":"ExitPlanMode"'
bash_tool='"tool_name":"Bash"'
prompt_note='"notification_type":"permission_prompt"'

test_each_ask_rings() {
  for args in "PermissionRequest|$bash_tool" "PreToolUse|$question" "PreToolUse|$plan" "StopFailure|" \
    "Notification|$prompt_note" 'Notification|"notification_type":"elicitation_dialog"' \
    'Notification|"notification_type":"elicitation_url_dialog"'; do
    sound_setup
    fire "${args%%|*}" "${args#*|}"
    assert_eq "one ring: $args" 1 "$(rings 1)"
    assert_eq "needs-you: $args" needs-you "$(state)"
  done
}

test_permission_and_its_notification_ring_once() {
  for between in "" PostToolUse Stop; do
    sound_setup
    fire PermissionRequest "$bash_tool"
    [ -n "$between" ] && fire "$between"
    fire Notification "$prompt_note"
    assert_eq "one ring with [$between] between" 1 "$(rings 1)"
  done
}

test_question_rings_once() {
  for tool in "$question" "$plan"; do
    sound_setup
    fire PreToolUse "$tool"
    fire PermissionRequest "$tool"
    fire Notification "$prompt_note"
    assert_eq "one ring: $tool" 1 "$(rings 1)"
  done
}

# A denied prompt or plan after which the turn goes on sends no event that
# clears needs-you.
test_new_ask_rings_while_still_needs_you() {
  sound_setup
  fire PreToolUse "$plan"; fire PreToolUse "$plan"
  assert_eq "plan shown again" 2 "$(rings 2)"
  sound_setup
  fire PermissionRequest "$bash_tool"; fire PreToolUse "$question"
  assert_eq "question after a denied prompt" 2 "$(rings 2)"
  sound_setup
  fire PermissionRequest "$bash_tool"; fire StopFailure
  assert_eq "failed turn after a denied prompt" 2 "$(rings 2)"
  sound_setup
  fire PermissionRequest "$bash_tool,\"agent_id\":\"a1\""
  fire PermissionRequest "$bash_tool,\"agent_id\":\"a1\""
  assert_eq "second subagent prompt" 2 "$(rings 2)"
}

test_stop_question_rings() {
  sound_setup
  stop 'Push now?'
  assert_eq "question at the end of a turn" 1 "$(rings 1)"
  sound_setup
  fire PermissionRequest "$bash_tool"; stop 'Push now?'
  assert_eq "question after a denied prompt" 2 "$(rings 2)"
  sound_setup
  stop 'All done.'
  fire Interrupt '"source":"system","reason":"other"'
  assert_eq "plain finish and interrupt are silent" 0 "$(rings 0)"
}

# ultracave-check.sh blocks a reply once, so one turn can send two Stops.
test_second_stop_of_a_turn() {
  sound_setup
  stop 'Would you like me to push now?'
  stop 'Push now?' '"stop_hook_active":true'
  assert_eq "rewrite of a question rings once" 1 "$(rings 1)"
  assert_eq "rewrite still needs you" needs-you "$(state)"
  sound_setup
  stop 'I have finished the work.'
  stop 'Done. Push now?' '"stop_hook_active":true'
  assert_eq "question only in the rewrite rings" 1 "$(rings 1)"
  sound_setup
  echo "$(( $(date +%s) - 35 ))" > "$SD/7.rang"
  stop 'Push now?' '"stop_hook_active":true'
  assert_eq "ring 35 s ago does not mute" 1 "$(rings 1)"
}

test_subagent_question_permission_rings() {
  sound_setup
  fire PermissionRequest "$question,\"agent_id\":\"a1\""
  assert_eq "subagent question tool" 1 "$(rings 1)"
}

test_notification_window() {
  now=$(date +%s)
  sound_setup
  echo "$((now - 10))" > "$SD/7.rang"
  fire Notification "$prompt_note"
  assert_eq "ring 10 s ago mutes" 0 "$(rings 0)"
  for at in $((now - 35)) $((now + 1000)); do
    sound_setup
    echo "$at" > "$SD/7.rang"
    fire Notification "$prompt_note"
    assert_eq "ring at now$((at - now)) does not mute" 1 "$(rings 1)"
  done
  for bad in junk 0999980 12.5 089 -4 ""; do
    sound_setup
    echo "$bad" > "$SD/7.rang"
    fire Notification "$prompt_note"; rc=$?
    assert_eq "exit 0 with rang [$bad]" 0 "$rc"
    assert_eq "rings with rang [$bad]" 1 "$(rings 1)"
  done
}

# A tool hook that started before the ring may save its state after it.
test_overlapping_tool_hook_does_not_lose_the_ring() {
  sound_setup
  fire PreToolUse "$bash_tool"
  cp "$SD/7.json" "$P/before.json"
  fire PermissionRequest "$bash_tool"
  cp "$P/before.json" "$SD/7.json"
  fire Notification "$prompt_note"
  assert_eq "one ring" 1 "$(rings 1)"
}

test_sessionend_removes_ring_time() {
  sound_setup
  fire PermissionRequest
  assert_file_exists "ring time saved" "$SD/7.rang"
  fire SessionEnd
  assert_file_missing "ring time removed" "$SD/7.rang"
}

test_other_events_are_silent() {
  sound_setup
  for ev in SessionStart UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure Stop Interrupt SessionEnd; do
    fire "$ev" "$bash_tool"
  done
  fire Notification '"notification_type":"idle_prompt"'
  fire PreToolUse "$question,\"agent_id\":\"a1\""
  assert_eq "no ring" 0 "$(rings 0)"
}

test_default_sound_and_volume() {
  sound_setup
  unset SESSION_TRACKER_SOUND_NEEDS SESSION_TRACKER_SOUND_VOLUME
  fire PermissionRequest
  wait_for "$P/played"
  assert_eq "kit sound, turned down" "-v 0.4 $(cd "$HERE/.." && pwd)/hooks/../sounds/needs-you.wav" "$(cat "$P/played" 2>/dev/null)"
  assert_file_exists "sound file ships with the kit" "$HERE/../sounds/needs-you.wav"
}

test_custom_sound_and_volume() {
  sound_setup
  export SESSION_TRACKER_SOUND_VOLUME=0.2
  fire PermissionRequest
  wait_for "$P/played"
  assert_eq "custom" "-v 0.2 /x/need.aiff" "$(cat "$P/played" 2>/dev/null)"
}

test_empty_sound_disables_it() {
  sound_setup
  export SESSION_TRACKER_SOUND_NEEDS=""
  fire PermissionRequest
  assert_eq "disabled" 0 "$(rings 0)"
}

test_missing_player_is_harmless() {
  sound_setup
  export SESSION_TRACKER_PLAYER=/nonexistent/player
  out=$(fire PermissionRequest 2>&1); rc=$?
  assert_eq "exit 0" 0 "$rc"
  assert_eq "prints nothing" "" "$out"
  assert_eq "state still written" needs-you "$(state)"
}

test_slow_player_does_not_block_the_hook() {
  sound_setup
  printf '#!/bin/sh\nsleep 10\n' > "$P/player"
  start=$(date +%s)
  out=$(fire PermissionRequest)
  elapsed=$(( $(date +%s) - start ))
  assert_eq "hook returns fast" 1 "$([ "$elapsed" -lt 8 ] && echo 1 || echo 0)"
}

test_unsaved_state_is_silent() {
  sound_setup
  chmod 500 "$SD"
  fire PermissionRequest; rc=$?
  chmod 700 "$SD"
  assert_eq "exit 0" 0 "$rc"
  assert_eq "no ring" 0 "$(rings 0)"
}

test_odd_paths_are_kept_whole() {
  base=$(new_tmp)
  for name in 'a "b" c' 'back\slash' 'bài tập' "it's 100% \$HOME"; do
    SD=$(new_tmp); mkdir "$base/$name"
    jq -nc --arg d "$base/$name" '{hook_event_name:"Stop",session_id:"s1",cwd:$d}' |
      WEZTERM_PANE=7 SESSION_TRACKER_STATE_DIR="$SD" sh "$HOOK"
    assert_eq "cwd $name" "$base/$name" "$(jq -r .cwd "$SD/7.json")"
    assert_eq "types $name" "number number true" "$(jq -r '"\(.ts|type) \(.since|type) \(.done)"' "$SD/7.json")"
  done
}

test_newline_in_a_path_keeps_the_file_valid() {
  for ch in '\n' '\u001f'; do
    SD=$(new_tmp)
    CWD="/a${ch}b" fire Stop
    assert_eq "record with $ch" "idle s1 /a number number" "$(jq -r '"\(.state) \(.session_id) \(.cwd) \(.ts|type) \(.since|type)"' "$SD/7.json")"
  done
}

test_state_file_is_private_and_nothing_stays_behind() {
  SD=$(new_tmp)
  out=$(fire Stop 2>&1)
  assert_eq "prints nothing" "" "$out"
  assert_eq "mode" 600 "$(stat -f %Lp "$SD/7.json")"
  assert_eq "only the state file" "7.json" "$(ls -A "$SD")"
}

test_unreadable_old_file_keeps_the_event() {
  SD=$(new_tmp)
  echo '{"state":"idle","since":5}' > "$SD/7.json"; chmod 000 "$SD/7.json"
  out=$(fire PostToolUse 2>&1)
  assert_eq "no output" "" "$out"
  assert_eq "state written" working "$(state)"
}

test_since_starts_again_after_a_week() {
  SD=$(new_tmp)
  echo '{"state":"idle","since":5}' > "$SD/7.json"
  touch -t "$(date -v-10d +%Y%m%d%H%M)" "$SD/7.json"
  fire SessionStart
  assert_eq "pruned state gives no since" 1 "$([ "$(jq .since "$SD/7.json")" -gt 5 ] && echo 1)"
}

test_reads_a_state_file_of_many_lines() {
  SD=$(new_tmp)
  printf '{\n  "state": "working",\n  "since": 5\n}\n' > "$SD/7.json"
  fire PostToolUse
  assert_eq "since kept" 5 "$(jq .since "$SD/7.json")"
}

test_number_and_stray_files_are_cleaned() {
  SD=$(new_tmp)
  for f in 99.num .tmp.abc; do echo x > "$SD/$f"; touch -t "$(date -v-10d +%Y%m%d%H%M)" "$SD/$f"; done
  echo x > "$SD/7.num"; echo x > "$SD/.tmp.new"
  fire SessionStart
  assert_file_missing "old numbers" "$SD/99.num"
  assert_file_missing "old stray file" "$SD/.tmp.abc"
  assert_file_exists "new stray file may be in use" "$SD/.tmp.new"
  fire SessionEnd
  assert_file_missing "numbers go with the session" "$SD/7.num"
}

for t in test_maps_working_events test_maps_needs_you_events \
  test_notification_other_type_keeps_state test_stop_and_sessionstart_are_idle \
  test_sessionend_removes_file test_subagent_event_ignored_after_stop \
  test_no_wezterm_pane_is_noop test_invalid_json_is_noop \
  test_unwritable_dir_exits_zero test_non_git_cwd_has_empty_repo_and_branch \
  test_worktree_reports_main_repo_and_own_branch \
  test_sessionstart_prunes_files_older_than_7_days \
  test_output_is_always_valid_json test_state_file_has_expected_fields \
  test_idle_prompt_keeps_idle test_subagent_permission_request_needs_you \
  test_subagent_notification_needs_you test_question_tools_are_needs_you \
  test_since_kept_when_state_unchanged test_since_reset_when_state_changes \
  test_since_without_old_field_is_now test_since_with_corrupt_old_file \
  test_stop_with_question_is_needs_you test_stop_without_question_is_idle_and_done \
  test_sessionstart_is_not_done test_pending_work_is_not_done \
  test_each_stop_gets_a_new_since test_interrupt \
  test_phylactery_names_the_task test_task_lives_with_its_session \
  test_unwritable_task_dir_is_harmless \
  test_odd_paths_are_kept_whole \
  test_newline_in_a_path_keeps_the_file_valid \
  test_state_file_is_private_and_nothing_stays_behind \
  test_unreadable_old_file_keeps_the_event \
  test_since_starts_again_after_a_week \
  test_reads_a_state_file_of_many_lines \
  test_number_and_stray_files_are_cleaned; do
  ( "$t" )
done

# These wait on a detached player, so they run side by side.
for t in test_each_ask_rings test_permission_and_its_notification_ring_once \
  test_question_rings_once test_new_ask_rings_while_still_needs_you \
  test_stop_question_rings test_second_stop_of_a_turn \
  test_subagent_question_permission_rings test_notification_window \
  test_overlapping_tool_hook_does_not_lose_the_ring \
  test_sessionend_removes_ring_time \
  test_other_events_are_silent test_default_sound_and_volume \
  test_custom_sound_and_volume test_empty_sound_disables_it \
  test_missing_player_is_harmless test_slow_player_does_not_block_the_hook \
  test_unsaved_state_is_silent; do
  ( "$t" ) &
done
wait
finish
