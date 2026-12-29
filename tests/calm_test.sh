#!/bin/sh
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"
CALM="$HERE/../calm/calm.pl"

frame() { /usr/bin/perl "$CALM" --frame "$@"; }

test_frames_are_ascii_and_fit() {
  for scene in 1 2; do
    for size in "80 24" "200 60" "10 4" "1 1"; do
      set -- $size
      for t in 0 2.3 7 13 100; do
        out=$(frame "$scene" "$t" "$1" "$2" | LC_ALL=C awk -v c="$1" '
          /[^ -~]/ { bad = 1 } length($0) != c { bad = 1 } END { print NR, bad + 0 }')
        assert_eq "scene $scene at $size, $t s" "$2 0" "$out"
      done
    done
  done
}

test_hint_goes_away() {
  assert_contains "hint at 2 s" "$(frame 2 2 80 24)" "any other key closes"
  assert_not_contains "no hint at 6 s" "$(frame 2 6 80 24)" "any other key closes"
  assert_not_contains "no hint when narrow" "$(frame 2 2 40 24)" "key"
}

test_scenes_move() {
  for scene in 1 2; do
    assert_eq "scene $scene moves" 1 \
      "$([ "$(frame "$scene" 6 80 24)" != "$(frame "$scene" 8 80 24)" ] && echo 1)"
  done
}

# run KEYS...: starts the scene in a pseudo terminal and sends each argument
# after a pause. $OUT gets the screen output, $CALLS the wezterm calls, and
# $LEFT is 1 when the scene had ended before the input did.
run() {
  D=$(new_tmp)
  OUT="$D/out" CALLS="$D/calls"
  : > "$CALLS"
  printf '#!/bin/sh\necho "$@" >> "%s"\n' "$CALLS" > "$D/wezterm"
  chmod +x "$D/wezterm"
  cat > "$D/inner.sh" <<INNER
stty -g > "$D/before"
WEZTERM_EXECUTABLE_DIR="$D" /usr/bin/perl "$CALM" --origin 42
echo \$? > "$D/rc"
stty -g > "$D/after"
INNER
  {
    sleep 1
    for keys in "$@"; do printf "$keys"; sleep 0.7; done
    [ -e "$D/rc" ] && echo 1 > "$D/left"
    # Ends a scene that should have stayed open.
    printf 'q'; sleep 0.5
  } | script -q "$OUT" sh "$D/inner.sh" > /dev/null 2>&1
  LEFT=$(cat "$D/left" 2>/dev/null || echo 0)
}

test_number_keys_stay_open() {
  run 2 1
  assert_eq "1 2 do not close" 0 "$LEFT"
}

test_any_other_key_goes_back() {
  run q
  assert_eq "q closes" 1 "$LEFT"
  assert_eq "exit 0" 0 "$(cat "$D/rc")"
  assert_eq "origin activated" "cli --no-auto-start activate-pane --pane-id 42" "$(cat "$CALLS")"
  # The kernel sets PENDIN (0x20000000) by itself when raw mode ends.
  assert_eq "terminal restored" "$(cat "$D/before")" "$(sed 's/lflag=20*/lflag=/' "$D/after")"
  esc=$(printf '\033')
  assert_contains "cursor and screen restored" "$(tail -c 300 "$OUT")" "$esc[?25h$esc[?1049l"
}

test_control_keys_go_back() {
  run '\004'
  assert_eq "Ctrl+D closes" 1 "$LEFT"
  assert_eq "Ctrl+D goes back" 1 "$(grep -c activate-pane "$CALLS")"
  run '\003'
  assert_eq "Ctrl+C goes back" 1 "$(grep -c activate-pane "$CALLS")"
}

test_tracker_close_keeps_the_tab() {
  run '\033[calm-close~'
  assert_eq "close sequence closes" 1 "$LEFT"
  assert_eq "no tab change" "" "$(cat "$CALLS")"
}

test_mouse_is_ignored() {
  run '\033[<64;10;5M\033[<64;10;5M' '\033[<0;3;4M\033[<0;3;4m'
  assert_eq "wheel and click do not close" 0 "$LEFT"
  esc=$(printf '\033')
  assert_contains "mouse reports on" "$(cat "$OUT")" "$esc[?1000h$esc[?1006h"
  assert_contains "mouse reports off at the end" "$(tail -c 300 "$OUT")" "$esc[?1006l$esc[?1000l"
}

test_needs_a_terminal() {
  /usr/bin/perl "$CALM" < /dev/null > /dev/null 2>&1
  assert_eq "fails without a terminal" 1 "$([ $? -ne 0 ] && echo 1)"
}

for t in test_frames_are_ascii_and_fit test_hint_goes_away \
  test_scenes_move test_needs_a_terminal; do
  ( "$t" )
done

# These wait on a pseudo terminal, so they run side by side.
for t in test_number_keys_stay_open test_any_other_key_goes_back \
  test_control_keys_go_back test_tracker_close_keeps_the_tab \
  test_mouse_is_ignored; do
  ( "$t" ) &
done
wait
finish
