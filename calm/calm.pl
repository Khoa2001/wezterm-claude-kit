#!/usr/bin/perl
# Calm tab: a slow ASCII scene to look at while Claude works. Opened by the
# "calm-tab" event in wezterm/tracker.lua, which also decides when it closes by
# itself. This script only draws and reads keys: 1 is rain, 2 is stars, any other
# key goes back to the tab it was opened from.
#
#   calm.pl [--origin PANE_ID]            run in the current terminal
#   calm.pl --frame SCENE SECONDS COLS ROWS   print one plain frame (for tests)
use strict;
use warnings;
use Time::HiRes qw(time);

# Sent by the tracker to close the tab without changing tabs (it did that
# itself). Not a sequence any key produces.
my $CLOSE = "\e[calm-close~";
my $FRAME_SECONDS = 0.1;
my $HINT_SECONDS  = 5;
my $HINT = '1 rain   2 stars   any other key closes';
my $PI   = atan2(0, -1);

# One Dark, from faint to bright.
my @COLORS = map { "\e[38;2;${_}m" } '62;68;81', '92;99;112', '86;128;160', '97;175;239', '215;218;224';

# Same whole number for the same input, spread over 0 .. 2^32-1.
sub noise {
    my ($i, $n) = @_;
    my $h = ($i * 374761393 + $n * 668265263 + 1013904223) & 0xffffffff;
    $h = (($h ^ ($h >> 13)) * 1274126177) & 0xffffffff;
    return $h ^ ($h >> 16);
}

# A frame is a list of rows, each a list of [character, color index].
sub put {
    my ($grid, $x, $y, $char, $color) = @_;
    return if $y < 0 || $y > $#$grid || $x < 0 || $x > $#{ $grid->[$y] };
    $grid->[$y][$x] = [$char, $color];
}

sub put_text {
    my ($grid, $y, $text, $color) = @_;
    my $x = int((@{ $grid->[0] } - length $text) / 2);
    put($grid, $x + $_, $y, substr($text, $_, 1), $color) for 0 .. length($text) - 1;
}

sub rain {
    my ($grid, $t, $cols, $rows) = @_;
    for my $i (0 .. int($cols * $rows / 70)) {
        my $layer = $i % 3;
        my $speed = 4 + 3 * $layer + (noise($i, 1) % 100) / 60;
        my $trip  = $rows + 4 + noise($i, 2) % 12;
        my $far   = $t * $speed + noise($i, 3) % $trip;
        my $n     = int($far / $trip);
        my $y     = int($far - $n * $trip);
        my $x     = noise($i, $n + 10) % $cols;
        if ($y < $rows - 1) {
            put($grid, $x, $y, ('.', "'", '|')[$layer], $layer);
        }
        elsif ($y < $rows + 2) {
            put($grid, $x, $rows - 1, $y < $rows ? '.' : '_', $layer ? 1 : 0);
        }
    }
}

sub stars {
    my ($grid, $t, $cols, $rows) = @_;
    for my $i (0 .. int($cols * $rows / 45)) {
        my $life = 8 + noise($i, 1) % 13;
        my $age  = $t / $life + (noise($i, 2) % 1000) / 1000;
        my $n    = int($age);
        my $glow = sin($PI * ($age - $n))**2 * (0.4 + (noise($i, 3) % 61) / 100);
        next if $glow < 0.08;
        my $level = $glow < 0.3 ? 0 : $glow < 0.5 ? 1 : $glow < 0.8 ? 2 : 3;
        put($grid, noise($i, 2 * $n + 10) % $cols, noise($i, 2 * $n + 11) % $rows,
            ('.', '.', '+', '*')[$level], (0, 1, 2, 4)[$level]);
    }
    # A shooting star about every 17 seconds.
    my $n    = int($t / 17);
    my $step = int(($t - 17 * $n - 12) * 14);
    if ($step >= 0 && $step < 16) {
        my $x = noise(7, $n) % $cols;
        my $y = noise(8, $n) % (int($rows / 2) || 1);
        for my $tail (0 .. 4) {
            my $k = $step - $tail;
            put($grid, $x + $k, $y + $k, '\\', $tail == 0 ? 4 : $tail < 3 ? 2 : 0) if $k >= 0 && $k < 12;
        }
    }
}

my %SCENES = (1 => \&rain, 2 => \&stars);

sub frame {
    my ($scene, $t, $cols, $rows, $hint) = @_;
    my @grid = map { [ map { [' ', 0] } 1 .. $cols ] } 1 .. $rows;
    $SCENES{$scene}->(\@grid, $t, $cols, $rows);
    put_text(\@grid, $rows - 1, " $HINT ", 1) if $hint && $rows >= 8 && $cols >= length($HINT) + 2;
    return \@grid;
}

sub paint {
    my ($grid) = @_;
    my $out = "\e[?2026h";
    my $color = -1;
    for my $y (0 .. $#$grid) {
        $out .= sprintf "\e[%d;1H", $y + 1;
        for my $cell (@{ $grid->[$y] }) {
            if ($cell->[0] ne ' ' && $cell->[1] != $color) {
                $color = $cell->[1];
                $out .= $COLORS[$color];
            }
            $out .= $cell->[0];
        }
    }
    return "$out\e[?2026l";
}

if (@ARGV && $ARGV[0] eq '--frame') {
    my (undef, $scene, $t, $cols, $rows) = @ARGV;
    die "usage: calm.pl --frame SCENE SECONDS COLS ROWS\n" unless defined $rows && $SCENES{$scene};
    print map({ $_->[0] } @$_), "\n" for @{ frame($scene, $t, $cols, $rows, $t < $HINT_SECONDS) };
    exit 0;
}

my $origin = @ARGV > 1 && $ARGV[0] eq '--origin' && $ARGV[1] =~ /^(\d+)$/ ? $1 : undef;

chomp(my $saved = `stty -g 2>/dev/null` // '');
die "calm.pl needs a terminal\n" if $saved eq '';

my ($quit, $resized) = (0, 1);
$SIG{$_} = sub { $quit = 1 } for qw(INT TERM HUP);
$SIG{WINCH} = sub { $resized = 1 };
$| = 1;

# raw: Ctrl+C and Ctrl+D are keys like any other.
system 'stty', 'raw', '-echo';
# Mouse reports are on only to be ignored: without them WezTerm sends the wheel
# as arrow keys, and a scroll would close the tab.
print "\e[?1049h\e[?25l\e[?7l\e[?1000h\e[?1006h\e[2J";
END {
    if (defined $saved && $saved ne '') {
        my $code = $?;
        print "\e[0m\e[?1006l\e[?1000l\e[?7h\e[?25h\e[?1049l";
        system 'stty', $saved;
        $? = $code;
    }
}

# The tab WezTerm would show next is a neighbour, not the one we came from.
sub go_back {
    my $dir = $ENV{WEZTERM_EXECUTABLE_DIR};
    return unless defined $origin && defined $dir && -x "$dir/wezterm";
    my $pid = fork;
    return unless defined $pid;
    if (!$pid) {
        open STDOUT, '>', '/dev/null';
        open STDERR, '>', '/dev/null';
        # _exit in the child on failure, so END does not run twice.
        exec "$dir/wezterm", 'cli', '--no-auto-start', 'activate-pane', '--pane-id', $origin
            or do { require POSIX; POSIX::_exit(1) };
    }
    waitpid $pid, 0;
}

my ($scene, $cols, $rows) = (1, 80, 24);
my $opened = time;
my $began  = $opened;
while (!$quit) {
    if ($resized) {
        $resized = 0;
        my ($r, $c) = split ' ', `stty size 2>/dev/null` // '';
        ($rows, $cols) = ($r, $c) if $r && $c;
        print "\e[2J";
    }
    my $now = time;
    print paint(frame($scene, $now - $began, $cols, $rows, $now - $opened < $HINT_SECONDS));

    my $ready = '';
    vec($ready, fileno(STDIN), 1) = 1;
    next unless select($ready, undef, undef, $FRAME_SECONDS) > 0;
    my $got = sysread STDIN, my $keys, 1024;
    next unless defined $got;
    last if $got == 0 || index($keys, $CLOSE) >= 0;
    $keys =~ s/\e\[<[\d;]*[Mm]//g;
    next if $keys eq '';
    if ($keys =~ /^[12]+$/) {
        $scene = substr $keys, -1;
        $began = $now;
        next;
    }
    go_back();
    last;
}
exit 0;
