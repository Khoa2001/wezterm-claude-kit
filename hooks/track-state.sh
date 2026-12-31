#!/bin/sh
# Claude Code hook: records this WezTerm pane's session state in
# <state dir>/<WEZTERM_PANE>.json, and plays a short sound when the session asks
# for the user, also when a turn ends with a question. Never fails loudly:
# always exits 0.

case $0 in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
HERE=$(cd "$HERE" && pwd)
. "$HERE/../lib/git-info.sh"

# Play a sound file. Runs detached so a slow player never delays Claude; an
# empty file name disables it, SESSION_TRACKER_PLAYER swaps afplay.
play_sound() {
  sound=$1
  [ -n "$sound" ] || return 0
  player=${SESSION_TRACKER_PLAYER:-afplay}
  command -v "$player" >/dev/null 2>&1 || return 0
  ( "$player" -v "${SESSION_TRACKER_SOUND_VOLUME:-0.4}" "$sound" </dev/null >/dev/null 2>&1 & )
}

# The state file, from the variables of main. Two ways, the same fields.
json_plain() {
  printf '{"state":"%s","repo":"%s","branch":"%s","cwd":"%s","session_id":"%s","ts":%s,"since":%s%s%s}\n' \
    "$state" "$GIT_REPO" "$GIT_BRANCH" "$cwd" "$sid" "$now" "$since" \
    "${finished:+,\"done\":true}" "${task:+,\"task\":\"$task\"}"
}
json_with_jq() {
  jq -nc --arg state "$state" --arg repo "$GIT_REPO" \
    --arg branch "$GIT_BRANCH" --arg cwd "$cwd" --arg sid "$sid" \
    --arg ts "$now" --arg since "$since" --arg finished "$finished" --arg task "$task" \
    '{state:$state, repo:$repo, branch:$branch, cwd:$cwd, session_id:$sid, ts:($ts|tonumber), since:($since|tonumber)}
     + (if $finished == "1" then {done:true} else {} end)
     + (if $task != "" then {task:$task} else {} end)'
}

main() {
  [ -n "${WEZTERM_PANE:-}" ] || return 0
  dir=${SESSION_TRACKER_STATE_DIR:-$HOME/.claude/state/panes}
  file="$dir/$WEZTERM_PANE.json"
  rang_file="$dir/$WEZTERM_PANE.rang"
  num_file="$dir/$WEZTERM_PANE.num"

  # This runs around every tool call, so it starts as few processes as it can: the
  # old state is read here and parsed by the same jq that reads the event.
  old=""
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do old=$old$line; done 2>/dev/null < "$file"
  fi

  # Unit separator is a non-whitespace IFS, so empty fields survive `read`.
  us=$(printf '\037')
  # ask: the reply ends with a question. Code blocks, inline code and URLs are
  # dropped first; then one of the last 3 lines must end with a question mark,
  # with no letter or digit after it.
  # pending: work that will wake the session by itself (any background task,
  # scheduled wakeups). A background shell is left out: a dev server never ends.
  # task: the name in "/phylactery <task>", which picks a saved task up. With
  # more words after it, only a name with a dash counts ("save this" is no name).
  # The last three: state and `since` of the old file (empty when it is missing or
  # corrupt), and the time. Each field ends at its first newline or separator:
  # one in a folder name would shift or lose the fields after it.
  fields=$(jq -r --arg old "$old" '
    def ask:
      (.last_assistant_message // "" | tostring)
      | gsub("(?s)```.*?```"; "") | gsub("`[^`\n]*`"; "") | gsub("https?://[^\\s)]+"; "")
      | [split("\n")[] | select(test("\\S"))] | .[-3:]
      | any(.[]; test("[?？][^\\p{L}\\p{N}]*$"));
    def pending:
      ([.background_tasks[]? | select((.type? // "") != "shell")] | length) > 0
      or ([.session_crons[]?] | length) > 0;
    def task:
      (.prompt // "" | tostring)
      | (capture("\\A/phylactery[ \\t]+(?<t>[A-Za-z0-9._-]+)\\s*\\z")
         // capture("\\A/phylactery[ \\t]+(?<t>[A-Za-z0-9._]+-[A-Za-z0-9._-]+)\\s")
         // {t: ""}) | .t;
    def flag(f): if (try f catch false) then "1" else "" end;
    (.hook_event_name // "") as $ev
    | ($old | try fromjson catch {} | if type == "object" then . else {} end) as $was
    | [$ev, .session_id // "", .cwd // "", .notification_type // "", .agent_id // "", .tool_name // "",
       .source // "", flag(.stop_hook_active == true),
       (if $ev == "Stop" then flag(ask) else "" end), (if $ev == "Stop" then flag(pending) else "" end),
       (if $ev == "UserPromptSubmit" then task else "" end),
       ($was.state // "" | tostring), ($was.since // "" | tostring), (now | floor)]
    | map(tostring | split("\n")[0] // "" | split("\u001f")[0] // "") | join("\u001f")' 2>/dev/null) || return 0
  IFS=$us read -r event sid cwd ntype agent tool source again ask pending task old_state old_since now <<EOF
$fields
EOF
  [ -n "$event" ] || return 0
  # Subagent tool events must not revive a stopped pane, but a subagent that is
  # blocked on the user still means this pane needs them.
  if [ -n "$agent" ]; then
    case "$event" in
      PermissionRequest|Notification) ;;
      *)
        # It may have changed files: the status line must count them again.
        [ -s "$num_file" ] && { printf '' > "$num_file"; } 2>/dev/null
        return 0 ;;
    esac
  fi

  # Each new ask rings, even when the pane is still needs-you: a denied prompt
  # or plan after which the turn goes on sends no event that clears that state.
  # finished: the turn ended by itself and nobody was asked, so the tab bar
  # marks the pane until the user looks at it. fresh: this is a new turn end,
  # so `since` starts again even when the state stays the same.
  ring= finished= fresh=
  case "$event" in
    PreToolUse)
      case "$tool" in
        AskUserQuestion|ExitPlanMode) state=needs-you ring=1 ;;
        *) state=working ;;
      esac ;;
    UserPromptSubmit|PostToolUse|PostToolUseFailure) state=working ;;
    PermissionRequest)
      state=needs-you
      # The main agent's question tools already rang at PreToolUse. Subagent
      # PreToolUse events are dropped above, so those ring here.
      case "$agent:$tool" in
        :AskUserQuestion|:ExitPlanMode) ;;
        *) ring=1 ;;
      esac ;;
    StopFailure) state=needs-you ring=1 ;;
    Notification)
      case "$ntype" in
        permission_prompt) state=needs-you ring=late ;;
        elicitation_dialog|elicitation_url_dialog) state=needs-you ring=1 ;;
        *) return 0 ;;
      esac ;;
    Stop)
      fresh=1
      if [ -n "$ask" ]; then
        state=needs-you ring=1
        # The second Stop of one turn (a stop hook blocked the first) must not
        # ring again for the same question.
        [ -n "$again" ] && ring=late
      else
        state=idle
        [ -n "$pending" ] || finished=1
      fi ;;
    Interrupt)
      # The user who pressed Esc knows the turn ended.
      state=idle fresh=1
      case "$source" in ''|user) ;; *) finished=1 ;; esac ;;
    SessionStart) state=idle ;;
    SessionEnd) state=end ;;
    *) return 0 ;;
  esac

  [ -d "$dir" ] || mkdir -p "$dir" 2>/dev/null || return 0

  if [ "$state" = end ]; then
    rm -f "$file" "$rang_file" "$num_file"
    return 0
  fi

  if [ "$event" = SessionStart ]; then
    find "$dir" -maxdepth 1 \( -name '*.json' -o -name '*.rang' -o -name '*.num' -o -name '.tmp.*' \) -mtime +7 -delete 2>/dev/null
    [ -f "$file" ] || old_state=""
  fi

  # The picked up task names the tab. It is kept per session, not per pane: /clear
  # starts a new session and drops the name, a resumed session finds it again, and
  # parallel hooks that rewrite the state file cannot lose it.
  tasks=${SESSION_TRACKER_TASK_DIR:-$HOME/.claude/state/tasks}
  case $sid in
    ''|*[!A-Za-z0-9_-]*) task= ;;
    *)
      if [ -n "$task" ]; then
        # Written aside and moved, so a parallel hook never reads half a file.
        mkdir -p "$tasks" 2>/dev/null &&
          printf '%s\n' "$task" 2>/dev/null > "$tasks/.$sid.$$" &&
          mv -f "$tasks/.$sid.$$" "$tasks/$sid" 2>/dev/null
      elif [ -f "$tasks/$sid" ]; then
        IFS= read -r task 2>/dev/null < "$tasks/$sid" || task=
        # Still in use: keep it out of the prune below.
        [ "$event" = SessionStart ] && touch "$tasks/$sid" 2>/dev/null
      fi ;;
  esac
  if [ "$event" = SessionStart ] && [ -d "$tasks" ]; then
    find "$tasks" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null
  fi

  # Remember when the pane entered its current state: keep the old `since`
  # while the state is unchanged, unless this is a new turn end (fresh). A
  # missing or corrupt old file starts fresh.
  case $old_since in ''|0?*|*[!0-9]*) old_since= ;; esac
  since=$now
  [ -z "$fresh" ] && [ "$old_state" = "$state" ] && [ -n "$old_since" ] && since=$old_since

  # A permission_prompt Notification comes about 6 s after its PermissionRequest,
  # which already rang. Alone (a sandbox network prompt) it is the only signal.
  # The second Stop of a turn follows its first by a few seconds: same rule.
  # The last ring has its own file, which only ringing events write: a tool hook
  # running at the same moment rewrites the state file and would lose it there.
  if [ "$ring" = late ]; then
    rang=$(cat "$rang_file" 2>/dev/null)
    # A leading zero would make the arithmetic fail.
    case $rang in ''|*[!0-9]*|0*) rang=0 ;; esac
    # A ring time in the future means the clock was set back: ignore it.
    [ "$rang" -le "$now" ] && [ $((now - rang)) -lt 30 ] && ring=
  fi

  git_head "$cwd"
  tmp="$dir/.tmp.$$"
  umask 077
  # Plain text needs no escaping, so printf can write it. LC_ALL=C makes the range
  # below mean the printable ASCII characters in every locale.
  LC_ALL=C
  case "$GIT_REPO$GIT_BRANCH$cwd$sid$task" in
    *[!\ -~]*|*\"*|*\\*) write_json=json_with_jq ;;
    *) write_json=json_plain ;;
  esac
  if { "$write_json" > "$tmp"; } 2>/dev/null; then
    mv -f "$tmp" "$file" 2>/dev/null || { rm -f "$tmp"; return 0; }
  else
    rm -f "$tmp"
    return 0
  fi

  if [ -n "$ring" ]; then
    printf '%s\n' "$now" 2>/dev/null > "$rang_file"
    play_sound "${SESSION_TRACKER_SOUND_NEEDS-$HERE/../sounds/needs-you.wav}"
  fi
}

main
exit 0
