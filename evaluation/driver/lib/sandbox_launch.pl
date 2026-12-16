#!/usr/bin/env perl
# Starts the sandbox command with the seccomp filter on descriptor 9 (what `bwrap --seccomp 9` reads), and, when asked, in a fresh empty
# session keyring. It runs outside the sandbox, as the first step after the scheduler prefix and the scrubbed environment, and replaces itself
# by the command (bubblewrap), so no descriptor and no process of it remains.
#
#   sandbox_launch.pl [--seccomp <file>] [--new-session-keyring] -- <command> [<arguments>]
#
# Why a program and not a redirection in the argument list: the capture (lib/capture.pl) closes every descriptor above 2 before it starts the
# command, so the filter file has to be opened below it. The session keyring: a process of the sandbox inherits the session keyring of the
# login or job step; a fresh one holds nothing of it (docs/ISOLATION.md section 3: this is a third, weaker layer, after the filter of
# lib/seccomp_filter.pl and the mask of /proc/keys). The call is made with syscall(2) (x86_64 number 250, KEYCTL_JOIN_SESSION_KEYRING with a
# null name); on another architecture it is skipped, with a note on standard error.
# Exit status: that of the command; 125 when this script failed before the command started; 127 when the command cannot be executed.

use strict;
use warnings;
use POSIX ();
use Fcntl;

my ($filter, $keyring) = ('', 0);
while (@ARGV && $ARGV[0] ne '--') {
  my $o = shift @ARGV;
  if    ($o eq '--seccomp')             { $filter = shift @ARGV // '' }
  elsif ($o eq '--new-session-keyring') { $keyring = 1 }
  else { print STDERR "sandbox_launch.pl: unknown option $o\n"; exit 125 }
}
shift @ARGV if @ARGV && $ARGV[0] eq '--';
if (!@ARGV) { print STDERR "usage: sandbox_launch.pl [--seccomp FILE] [--new-session-keyring] -- command...\n"; exit 125 }

if ($keyring) {
  my @u = POSIX::uname();
  if ($u[4] eq 'x86_64') {
    my $r = syscall(250, 1, 0);
    if ($r < 0) { print STDERR "sandbox_launch.pl: note: no fresh session keyring ($!)" . ($filter ne '' ? "; the filter still blocks the keyring calls" : "") . "\n" }
  } else {
    print STDERR "sandbox_launch.pl: note: no fresh session keyring on $u[4]\n";
  }
}
if ($filter ne '') {
  sysopen(my $fh, $filter, O_RDONLY) or do { print STDERR "sandbox_launch.pl: cannot open the filter $filter: $!\n"; exit 125 };
  my $fd = fileno($fh);
  if ($fd != 9) {
    # dup2 leaves the new descriptor open across exec
    POSIX::dup2($fd, 9) or do { print STDERR "sandbox_launch.pl: dup2: $!\n"; exit 125 };
    POSIX::close($fd);
  } else {
    fcntl($fh, F_SETFD, 0) or do { print STDERR "sandbox_launch.pl: cannot clear close-on-exec on 9: $!\n"; exit 125 };
  }
}
{ no warnings 'exec'; exec { $ARGV[0] } @ARGV; }
print STDERR "sandbox_launch.pl: cannot execute $ARGV[0]: $!\n";
exit 127;
