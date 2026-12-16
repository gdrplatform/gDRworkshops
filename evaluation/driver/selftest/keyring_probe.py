#!/usr/bin/env python3
# Calls the system calls that the seccomp filter of the sandbox must stop (docs/ISOLATION.md sections 2 and 3) and prints, for each, the return value
# and the error. Nothing is read from a key and nothing is written to one: the calls are made with arguments that name no real key (a
# special keyring id, key id 1, null buffers). Output: one line "<label>: rc=<n> errno=<NAME>" per call and a last line
# "RESULT blocked=<k> of <n>" (k = the calls that returned EPERM). Used by the control `sandbox` of driver/selftest.sh.
# Assumption: the system call numbers are those of Linux on x86_64, the only architecture that the filter supports. Before the last line the
# output has a line "getpid still works: True" (or False) that shows an ordinary call is not affected.
import ctypes, errno, os

libc = ctypes.CDLL(None, use_errno=True)
libc.syscall.restype = ctypes.c_long
NR = {"add_key": 248, "request_key": 249, "keyctl": 250, "ptrace": 101, "process_vm_readv": 310, "process_vm_writev": 311, "kcmp": 312, "bpf": 321}


def call(nr, *args):
    cargs = [ctypes.c_long(nr)]
    for a in args:
        if isinstance(a, bytes):
            cargs.append(ctypes.c_char_p(a))
        elif a is None:
            cargs.append(ctypes.c_void_p(0))
        else:
            cargs.append(ctypes.c_long(a))
    ctypes.set_errno(0)
    r = libc.syscall(*cargs)
    e = ctypes.get_errno() if r < 0 else 0
    return r, errno.errorcode.get(e, str(e)) if e else "-"


me = os.getpid()
tests = [
    ("keyctl get_keyring_id (user keyring)", NR["keyctl"], 0, -4, 0),
    ("keyctl join_session_keyring (anonymous)", NR["keyctl"], 1, None, 0),
    ("keyctl describe (key 1)", NR["keyctl"], 6, 1, None, 0),
    ("keyctl read (key 1, null buffer)", NR["keyctl"], 11, 1, None, 0),
    ("keyctl get_persistent (own uid, thread keyring)", NR["keyctl"], 22, -1, -1),
    ("add_key (user, thread keyring)", NR["add_key"], b"user", b"probe", b"x", 1, -1),
    ("request_key (user)", NR["request_key"], b"user", b"probe", None, 0),
    ("kcmp (own pid, own pid)", NR["kcmp"], me, me, 0, 0, 0),
    ("ptrace (invalid request)", NR["ptrace"], 0x7fff, 0, 0, 0),
    ("process_vm_readv (own pid, no vectors)", NR["process_vm_readv"], me, None, 0, None, 0, 0),
    ("process_vm_writev (own pid, no vectors)", NR["process_vm_writev"], me, None, 0, None, 0, 0),
    ("bpf (map create, null attr)", NR["bpf"], 0, None, 0),
]
blocked = 0
for label, nr, *args in tests:
    r, e = call(nr, *args)
    print("%s: rc=%d errno=%s" % (label, r, e))
    if e == "EPERM":
        blocked += 1
print("getpid still works: %s" % (libc.syscall(39) == me))
print("RESULT blocked=%d of %d" % (blocked, len(tests)))
