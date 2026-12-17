#!/usr/bin/env perl
# Runs a command with its standard input from /dev/null and its standard output and standard error connected to two UNIX socket pairs
# whose other ends this process reads. What it reads goes to two files as it arrives, and the number of lines, the number of bytes and
# the SHA-256 of each stream as received are recorded.
#
#   capture.pl --out <file> --err <file> [--record <file>] [--timeout <seconds>] -- <command> [<arguments>]
#
# Why sockets and not files or pipes (docs/ISOLATION.md section 11): the session that runs under this process must hold no handle on a file
# of the results folder (/proc/<pid>/fd would name the file and a write through it would change the evidence), and a pipe can still be
# opened for writing through /proc/<pid>/fd/1 by any process that can see the pid, which appends a forged line to the stream. The open of
# a socket through /proc fails (ENXIO), and the session has no name for the socket, so it cannot connect to it either.
#
# Before the command starts, every descriptor above 2 is closed. The command runs in a process group of its own; when the time limit
# passes it receives TERM and, 20 seconds later, KILL (exit status 124, as the `timeout` command; the interval lets the command end by itself).
# When the command has ended but another process still holds a stream open, the streams are given 10 seconds to close, then the group is
# killed (a process left in the background must not keep the capture open).
#
# Exit status: that of the command; 124 on the time limit; 143 when this script received TERM or INT while the command was running; 128 + n when
# the command was ended by signal n; 125 when this script failed.
# The record is a JSON file: {"mode", "stdin", "readers", "transcript": {file, lines, bytes, sha256}, "stderr": {...}} (the keys are
# named after the files: the first stream is the transcript, the second the error output).

use strict;
use warnings;
use Socket;
use POSIX ();
use IO::Select;
use IPC::Open2;

my ($out, $err, $record, $timeout) = ('', '', '', 0);
while (@ARGV && $ARGV[0] ne '--') {
  my $o = shift @ARGV;
  if    ($o eq '--out')     { $out = shift @ARGV }
  elsif ($o eq '--err')     { $err = shift @ARGV }
  elsif ($o eq '--record')  { $record = shift @ARGV }
  elsif ($o eq '--timeout') { $timeout = shift @ARGV }
  else { print STDERR "capture.pl: unknown option $o\n"; exit 125 }
}
shift @ARGV if @ARGV && $ARGV[0] eq '--';
if (!@ARGV || $out eq '' || $err eq '') { print STDERR "usage: capture.pl --out F --err F [--record F] [--timeout S] -- command...\n"; exit 125 }

sub sha_cmd { for my $d (split /:/, ($ENV{PATH} // '')) { return ('sha256sum') if -x "$d/sha256sum"; } return ('shasum', '-a', '256'); }

socketpair(my $or, my $ow, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or do { print STDERR "capture.pl: socketpair: $!\n"; exit 125 };
socketpair(my $er, my $ew, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or do { print STDERR "capture.pl: socketpair: $!\n"; exit 125 };

my $pid = fork();
if (!defined $pid) { print STDERR "capture.pl: fork: $!\n"; exit 125 }
if ($pid == 0) {
  close $or; close $er;
  shutdown($ow, 0); shutdown($ew, 0);          # the command only writes
  POSIX::setpgid(0, 0);
  open(STDIN, '<', '/dev/null') or POSIX::_exit(125);
  POSIX::dup2(fileno($ow), 1) or POSIX::_exit(125);
  POSIX::dup2(fileno($ew), 2) or POSIX::_exit(125);
  my @fds;
  if (opendir(my $d, '/proc/self/fd')) { @fds = grep { /^\d+$/ } readdir $d; closedir $d; } else { @fds = (3 .. 255); }
  for my $fd (@fds) { POSIX::close($fd) if $fd > 2; }
  { no warnings 'exec'; exec { $ARGV[0] } @ARGV; }
  print STDERR "capture.pl: cannot execute $ARGV[0]: $!\n";
  POSIX::_exit(127);
}
close $ow; close $ew;
shutdown($or, 1); shutdown($er, 1);            # this side only reads

my @sha = sha_cmd();
my %st;
for my $s (['out', $or, $out], ['err', $er, $err]) {
  my ($name, $sock, $file) = @$s;
  open(my $fh, '>', $file) or do { print STDERR "capture.pl: cannot write $file: $!\n"; kill 'KILL', -$pid; exit 125 };
  binmode $fh;
  $fh->autoflush(1);
  my ($rd, $wr);
  my $hp = open2($rd, $wr, @sha);
  $st{$name} = { sock => $sock, fh => $fh, file => $file, rd => $rd, wr => $wr, hp => $hp, lines => 0, bytes => 0 };
}
my %by_sock = map { fileno($st{$_}{sock}) => $st{$_} } keys %st;

my $term = 0;
$SIG{TERM} = sub { $term = 1 };
$SIG{INT}  = sub { $term = 1 };
my $sel = IO::Select->new($or, $er);
my $deadline = $timeout > 0 ? time() + $timeout : 0;
my ($killed, $kill_at, $status, $exit_at) = (0, 0, undef, 0);

while ($sel->count) {
  my @ready = $sel->can_read(1);
  for my $s (@ready) {
    my $r = $by_sock{fileno($s)};
    my $n = sysread($s, my $buf, 65536);
    if (!defined $n) { next if $!{EINTR} || $!{EAGAIN}; $n = 0; }
    if ($n == 0) { $sel->remove($s); close $s; next; }
    my $fh = $r->{fh};
    print {$fh} $buf;
    my $w = $r->{wr};
    print {$w} $buf;
    $r->{bytes} += $n;
    $r->{lines} += ($buf =~ tr/\n//);
  }
  my $now = time();
  if (!defined $status) {
    my $w = waitpid($pid, POSIX::WNOHANG());
    if ($w == $pid) { $status = $?; $exit_at = $now; }
  }
  if (!$killed && (($deadline && $now >= $deadline) || $term) && !defined $status) {
    kill 'TERM', -$pid;
    $killed = $term ? 2 : 1;
    $kill_at = $now + 20;
  }
  if ($killed && $kill_at && $now >= $kill_at) { kill 'KILL', -$pid; $kill_at = 0; }
  if (defined $status && $exit_at && $now - $exit_at > 10) {
    # the command has ended and something else still holds a stream: end it
    kill 'KILL', -$pid;
    for my $s ($sel->handles) { $sel->remove($s); close $s; }
    last;
  }
}
# the streams are closed but the command may still run: the time limit holds until it has ended
while (!defined $status) {
  my $w = waitpid($pid, POSIX::WNOHANG());
  if ($w == $pid) { $status = $?; last; }
  my $now = time();
  if (!$killed && (($deadline && $now >= $deadline) || $term)) { kill 'TERM', -$pid; $killed = $term ? 2 : 1; $kill_at = $now + 20; }
  if ($killed && $kill_at && $now >= $kill_at) { kill 'KILL', -$pid; $kill_at = 0; }
  select(undef, undef, undef, 0.5);
}

for my $name (keys %st) {
  my $r = $st{$name};
  close $r->{fh};
  close $r->{wr};
  my $line = readline($r->{rd});
  $r->{sha} = (defined $line && $line =~ /^([0-9a-f]{64})/) ? $1 : '';
  close $r->{rd};
  waitpid($r->{hp}, 0);
}

if ($record ne '') {
  if (open(my $rf, '>', $record)) {
    my $j = sub { my ($k, $f, $r) = @_; sprintf('"%s": {"file": "%s", "lines": %d, "bytes": %d, "sha256": "%s"}', $k, $f, $r->{lines}, $r->{bytes}, $r->{sha}) };
    my $tf = $out; $tf =~ s{.*/}{};
    my $ef = $err; $ef =~ s{.*/}{};
    print $rf "{\n  \"mode\": \"socket pairs\",\n  \"stdin\": \"/dev/null\",\n  \"readers\": \"outside the sandbox\",\n  ",
      $j->('transcript', $tf, $st{out}), ",\n  ", $j->('stderr', $ef, $st{err}), "\n}\n";
    close $rf;
  }
}

my $code;
if ($killed == 1) { $code = 124 }
elsif ($killed == 2) { $code = 143 }
elsif (POSIX::WIFEXITED($status)) { $code = POSIX::WEXITSTATUS($status) }
elsif (POSIX::WIFSIGNALED($status)) { $code = 128 + POSIX::WTERMSIG($status) }
else { $code = 125 }
exit $code;
