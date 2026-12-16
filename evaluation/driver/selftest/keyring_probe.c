/* The compiled form of keyring_probe.py: the same calls through syscall(2) and the same output lines; an error other than EPERM is printed
 * as its message text instead of the symbolic name. No key is read or written. The system call numbers are those of Linux on x86_64.
 * Compiled and run by the control sandbox of driver/selftest.sh: gcc -O0 -o kp keyring_probe.c */
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/syscall.h>
static int blocked = 0, total = 0;
static void report(const char *label, long r) {
  int e = errno;
  total++;
  if (r < 0 && e == EPERM) blocked++;
  printf("%s: rc=%ld errno=%s\n", label, r, r < 0 ? (e == EPERM ? "EPERM" : strerror(e)) : "-");
}
int main(void) {
  long me = getpid(), r;
  errno = 0; r = syscall(250, 0, -4L, 0L);                   report("keyctl get_keyring_id (user keyring)", r);
  errno = 0; r = syscall(250, 1, 0L, 0L);                    report("keyctl join_session_keyring (anonymous)", r);
  errno = 0; r = syscall(250, 6, 1L, 0L, 0L);                report("keyctl describe (key 1)", r);
  errno = 0; r = syscall(250, 11, 1L, 0L, 0L);               report("keyctl read (key 1, null buffer)", r);
  errno = 0; r = syscall(250, 22, -1L, -1L, 0L);             report("keyctl get_persistent (own uid, thread keyring)", r);
  errno = 0; r = syscall(248, "user", "probe", "x", 1L, -1L); report("add_key (user, thread keyring)", r);
  errno = 0; r = syscall(249, "user", "probe", NULL, 0L);    report("request_key (user)", r);
  errno = 0; r = syscall(312, me, me, 0L, 0L, 0L);           report("kcmp (own pid, own pid)", r);
  errno = 0; r = syscall(101, 0x7fffL, 0L, 0L, 0L);          report("ptrace (invalid request)", r);
  errno = 0; r = syscall(310, me, NULL, 0L, NULL, 0L, 0L);   report("process_vm_readv (own pid, no vectors)", r);
  errno = 0; r = syscall(311, me, NULL, 0L, NULL, 0L, 0L);   report("process_vm_writev (own pid, no vectors)", r);
  errno = 0; r = syscall(321, 0L, NULL, 0L);                 report("bpf (map create, null attr)", r);
  printf("getpid still works: %s\n", syscall(39) == me ? "True" : "False");
  printf("RESULT blocked=%d of %d\n", blocked, total);
  return 0;
}
