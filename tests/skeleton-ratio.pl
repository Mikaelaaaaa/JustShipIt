#!/usr/bin/env perl
# skeleton-ratio.pl <cmd-skeleton.pl> <kind> <dir>: builds an input of about 16KB and one of twice that length,
# runs the skeleton on each 3 times, and prints "<min n> <min 2n> <ok|slow> <both|missing>".
# Each run is timed in CPU seconds (user + sys of the finished child), so a busy machine does not change the result.
# ok means min 2n < 3 * min n + 0.2 seconds; both means both skeletons still hold "git commit".
use strict;
use warnings;

my ($sk, $kind, $dir) = @ARGV;
die "usage: skeleton-ratio.pl <skeleton> <kind> <dir>\n" unless defined $dir;
my %piece = (
    heredoc  => sub { "<<a\n" },
    dollar   => sub { q{"$(} },
    arith    => sub { "<<a" },
    distinct => sub { "<<a$_[0]\n" },
);
die "unknown kind: $kind\n" unless $piece{$kind};
my $head = $kind eq 'arith' ? "git commit -m x; (( " : "git commit -m x; :\n";
my $tail = $kind eq 'arith' ? "\n" : '';

sub build {
    my ($len) = @_;
    my ($s, $i) = ($head, 0);
    $s .= $piece{$kind}->($i++) while length($s) + length($tail) < $len;
    return $s . $tail;
}

sub fastest {
    my ($len) = @_;
    my $in = "$dir/ratio-$kind-$len.in";
    my $out = "$dir/ratio-$kind-$len.out";
    open my $fh, '>', $in or die "cannot write $in: $!\n";
    print $fh build($len);
    close $fh;
    my $best;
    # shortcut: n and 2n are not pinned to the same kind of core (performance or efficiency), so the same work can cost different CPU seconds; if the ratio check in cmd-skeleton.test.sh again reports slow under load, sample n and 2n interleaved.
    for (1 .. 3) {
        my (undef, undef, $cu0, $cs0) = times;
        system("perl \"$sk\" < \"$in\" > \"$out\" 2>/dev/null") == 0 or die "skeleton failed on $in\n";
        my (undef, undef, $cu1, $cs1) = times;
        my $t = ($cu1 - $cu0) + ($cs1 - $cs0);
        $best = $t if !defined $best || $t < $best;
    }
    open my $rf, '<', $out or die "cannot read $out: $!\n";
    my $sk_out = do { local $/; <$rf> };
    close $rf;
    return ($best, index($sk_out, 'git commit') >= 0);
}

my ($t1, $c1) = fastest(16000);
my ($t2, $c2) = fastest(32000);
printf "%.3f %.3f %s %s\n", $t1, $t2, $t2 < 3 * $t1 + 0.2 ? 'ok' : 'slow', $c1 && $c2 ? 'both' : 'missing';
