#!/usr/bin/env perl
# Writes the seccomp filter of the agent session as a binary file for `bwrap --seccomp FD`: an array of `struct sock_filter`
# (classic BPF, 8 bytes per instruction: u16 code, u8 jt, u8 jf, u32 k, in the byte order of the machine).
#
#   seccomp_filter.pl --out <file> [--arch <name>] [--describe]
#
# What the filter does (docs/ISOLATION.md sections 2 and 3): for every process of the session, the system calls of the table below return
# EPERM and nothing else changes; every other system call is allowed. The filter is loaded by bubblewrap just before the session starts, it
# is inherited by every child, and it cannot be removed (the process holds no_new_privs).
#
#   keyctl, add_key, request_key           the kernel keyring: it may hold a ticket cache or a token of the user, and the keys of the user are
#                                          reachable by any process of the same user id, whatever file system it sees
#   ptrace, process_vm_readv, process_vm_writev, kcmp
#                                          looking into, or comparing the open files of, other processes
#   bpf                                    loading programs into the kernel
#
# The program: a call from another system call ABI than the one of the table (the 32 bit interface of a 64 bit kernel) ends the process; a call
# that carries the x32 flag (bit 30 of the number) returns EPERM, because the numbers of the table would not apply to it. Only x86_64 is supported:
# on another architecture this script writes nothing, says so, and exits with status 3, and the driver then refuses to start the sandbox
# (set EVAL_SANDBOX_SECCOMP=off to run without the filter; the record of the run says so).
# Exit status: 0 written; 2 usage; 3 architecture not supported; 4 the file could not be written.

use strict;
use warnings;
use POSIX ();

# the table: syscall name => number, per architecture (arch/x86/entry/syscalls/syscall_64.tbl)
my %TABLE = (
  x86_64 => {
    arch_word => 0xC000003E,        # AUDIT_ARCH_X86_64
    x32_bit   => 0x40000000,
    calls     => { add_key => 248, request_key => 249, keyctl => 250, ptrace => 101,
                   process_vm_readv => 310, process_vm_writev => 311, kcmp => 312, bpf => 321 },
  },
);

# classic BPF opcodes and the return values of seccomp
use constant {
  BPF_LD_W_ABS => 0x20,             # BPF_LD | BPF_W | BPF_ABS
  BPF_JEQ_K    => 0x15,             # BPF_JMP | BPF_JEQ | BPF_K
  BPF_JGE_K    => 0x35,             # BPF_JMP | BPF_JGE | BPF_K
  BPF_RET_K    => 0x06,             # BPF_RET | BPF_K
  RET_ALLOW    => 0x7fff0000,       # SECCOMP_RET_ALLOW
  RET_KILL     => 0x80000000,       # SECCOMP_RET_KILL_PROCESS
  RET_EPERM    => 0x00050001,       # SECCOMP_RET_ERRNO | EPERM
  OFF_NR       => 0,                # offsetof(struct seccomp_data, nr)
  OFF_ARCH     => 4,                # offsetof(struct seccomp_data, arch)
};

my ($out, $arch, $describe) = ('', '', 0);
while (@ARGV) {
  my $o = shift @ARGV;
  if    ($o eq '--out')      { $out = shift @ARGV // '' }
  elsif ($o eq '--arch')     { $arch = shift @ARGV // '' }
  elsif ($o eq '--describe') { $describe = 1 }
  else { print STDERR "seccomp_filter.pl: unknown option $o\n"; exit 2 }
}
if ($arch eq '') { my @u = POSIX::uname(); $arch = $u[4]; }
if (!exists $TABLE{$arch}) {
  print STDERR "seccomp_filter.pl: the architecture '$arch' is not supported (supported: " . join(', ', sort keys %TABLE) . "). No filter was written. " .
               "A session without the filter could read the kernel keyring of the user, so the sandbox is not started; " .
               "set EVAL_SANDBOX_SECCOMP=off to run without it (the record of the run says so).\n";
  exit 3;
}
if (!$describe && $out eq '') { print STDERR "usage: seccomp_filter.pl --out <file> [--arch <name>] [--describe]\n"; exit 2 }
my $t = $TABLE{$arch};
my @calls = sort { $t->{calls}{$a} <=> $t->{calls}{$b} } keys %{ $t->{calls} };

# the program. Index of the instructions: 0 load arch; 1 compare; 2 kill; 3 load nr; 4 x32 test; 5.. one test per call; then allow, then deny.
my @ins;
my $n = scalar @calls;
my $i_allow = 5 + $n;
my $i_deny  = $i_allow + 1;
push @ins, [BPF_LD_W_ABS, 0, 0, OFF_ARCH];
push @ins, [BPF_JEQ_K, 1, 0, $t->{arch_word}];          # the expected architecture: skip the kill
push @ins, [BPF_RET_K, 0, 0, RET_KILL];
push @ins, [BPF_LD_W_ABS, 0, 0, OFF_NR];
push @ins, [BPF_JGE_K, $i_deny - 4 - 1, 0, $t->{x32_bit}];   # x32 flag set: deny
my $idx = 5;
for my $name (@calls) {
  push @ins, [BPF_JEQ_K, $i_deny - $idx - 1, 0, $t->{calls}{$name}];
  $idx++;
}
push @ins, [BPF_RET_K, 0, 0, RET_ALLOW];
push @ins, [BPF_RET_K, 0, 0, RET_EPERM];
for my $x (@ins) { die "jump too long\n" if $x->[1] > 255 }

if ($describe) {
  printf "architecture %s, %d instructions, return EPERM for: %s\n", $arch, scalar @ins, join(' ', map { "$_($t->{calls}{$_})" } @calls);
  exit 0 if $out eq '';
}
my $bin = join('', map { pack('S C C L', @$_) } @ins);       # struct sock_filter in native byte order
open(my $fh, '>:raw', $out) or do { print STDERR "seccomp_filter.pl: cannot write $out: $!\n"; exit 4 };
print {$fh} $bin;
close($fh) or do { print STDERR "seccomp_filter.pl: cannot write $out: $!\n"; exit 4 };
exit 0;
