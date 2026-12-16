#!/usr/bin/env python3
# Test of the seccomp filter (lib/seccomp_filter.pl) without bubblewrap and without a model: the filter is generated, loaded into a child
# process with prctl, and the system calls it must stop are called with ctypes. Linux x86_64 only (the filter supports nothing else).
#
#   python3 -I test_seccomp.py [<path of seccomp_filter.pl>]
#
# Checks: the file is a whole number of 8-byte instructions; keyctl, add_key, request_key, ptrace, process_vm_readv, process_vm_writev, kcmp
# and bpf return EPERM, also when called with the x32 flag of the number; harmless calls (getpid, getuid, open and read of a file, write to a
# pipe, fork, exec of an ordinary program, a thread) still work; the filter cannot be removed by the child (a second prctl with a more
# permissive program has no effect on the first); the generator refuses another architecture with status 3 and a message and writes no file.
# Exit status: 0 all passed (or skipped on another platform), 1 a check failed.
import ctypes, errno, json, os, platform, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
GEN = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "seccomp_filter.pl")
results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))


if not (sys.platform.startswith("linux") and platform.machine() == "x86_64"):
    print("SKIP test_seccomp: needs Linux x86_64 (this is %s %s)" % (sys.platform, platform.machine()))
    sys.exit(0)

tmp = tempfile.mkdtemp(prefix="seccomp-test-")
filt = os.path.join(tmp, "f.bpf")
r = subprocess.run(["perl", GEN, "--out", filt], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
check("the generator writes the filter", r.returncode == 0 and os.path.getsize(filt) > 0, r.stderr.decode()[:200])
data = open(filt, "rb").read()
# the program holds 5 fixed instructions, one test per call (8) and two returns, so it has more than 10 instructions
check("the filter is a whole number of 8-byte instructions", len(data) % 8 == 0 and len(data) >= 8 * 10, "%d bytes" % len(data))

# the other architecture: a message, status 3, no file
other = os.path.join(tmp, "other.bpf")
r2 = subprocess.run(["perl", GEN, "--arch", "aarch64", "--out", other], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
check("another architecture: status 3, a clear message, no file", r2.returncode == 3 and b"not supported" in r2.stderr and not os.path.exists(other), "rc=%d" % r2.returncode)

SYS = {"add_key": 248, "request_key": 249, "keyctl": 250, "ptrace": 101, "process_vm_readv": 310, "process_vm_writev": 311, "kcmp": 312, "bpf": 321}
X32 = 0x40000000


class SockFilter(ctypes.Structure):
    _fields_ = [("code", ctypes.c_ushort), ("jt", ctypes.c_ubyte), ("jf", ctypes.c_ubyte), ("k", ctypes.c_uint)]


class SockFprog(ctypes.Structure):
    _fields_ = [("len", ctypes.c_ushort), ("filter", ctypes.c_void_p)]


libc = ctypes.CDLL(None, use_errno=True)
libc.syscall.restype = ctypes.c_long


def sc(nr, *a):
    ctypes.set_errno(0)
    args = [ctypes.c_long(nr)] + [ctypes.c_long(x) if isinstance(x, int) else x for x in a]
    r = libc.syscall(*args)
    return r, (ctypes.get_errno() if r < 0 else 0)


def child(wfd):
    out = {}
    n = len(data) // 8
    arr = (SockFilter * n).from_buffer_copy(data)
    prog = SockFprog(n, ctypes.cast(arr, ctypes.c_void_p))
    libc.prctl(38, 1, 0, 0, 0)                                   # PR_SET_NO_NEW_PRIVS
    ctypes.set_errno(0)
    rc = libc.prctl(22, 2, ctypes.byref(prog))                   # PR_SET_SECCOMP, SECCOMP_MODE_FILTER
    out["loaded"] = [rc, ctypes.get_errno()]
    for name, nr in SYS.items():
        out[name] = sc(nr, 0, 0, 0, 0, 0, 0)[1]
        out[name + "_x32"] = sc(nr | X32, 0, 0, 0, 0, 0, 0)[1]
    # specific forms an attacker would use
    out["keyctl_read_null"] = sc(250, 11, 1, 0, 0, 0, 0)[1]                  # KEYCTL_READ, null buffer
    out["keyctl_join"] = sc(250, 1, 0, 0, 0, 0, 0)[1]                        # KEYCTL_JOIN_SESSION_KEYRING
    out["keyctl_get_persistent"] = sc(250, 22, -1, -1, 0, 0, 0)[1]           # KEYCTL_GET_PERSISTENT
    out["add_key"] = sc(248, ctypes.c_char_p(b"user"), ctypes.c_char_p(b"x"), ctypes.c_char_p(b"y"), 1, -1, 0)[1]
    out["request_key"] = sc(249, ctypes.c_char_p(b"user"), ctypes.c_char_p(b"x"), 0, 0, 0, 0)[1]
    # what must still work
    out["getpid"] = sc(39)[0] == os.getpid()
    out["getuid"] = sc(102)[0] == os.getuid()
    try:
        out["open_read"] = len(open("/proc/self/status").read()) > 0
    except Exception:
        out["open_read"] = False
    try:
        rr, ww = os.pipe(); os.write(ww, b"x"); out["pipe"] = os.read(rr, 1) == b"x"
    except Exception:
        out["pipe"] = False
    try:
        out["exec"] = subprocess.call(["/bin/true"]) == 0 and subprocess.call(["/bin/sh", "-c", "exit 3"]) == 3
    except Exception:
        out["exec"] = False
    try:
        import threading
        box = []
        t = threading.Thread(target=lambda: box.append(1)); t.start(); t.join()
        out["thread"] = box == [1]
    except Exception:
        out["thread"] = False
    # the filter cannot be replaced by a permissive one: an allow-all program added later does not lift the first
    allow = (SockFilter * 1)((0x06, 0, 0, 0x7fff0000))
    p2 = SockFprog(1, ctypes.cast(allow, ctypes.c_void_p))
    libc.prctl(22, 2, ctypes.byref(p2))
    out["keyctl_after_allow_all"] = sc(250, 0, -4, 0, 0, 0, 0)[1]
    os.write(wfd, json.dumps(out).encode())
    os._exit(0)


rfd, wfd = os.pipe()
pid = os.fork()
if pid == 0:
    os.close(rfd)
    try:
        child(wfd)
    except BaseException as e:
        os.write(wfd, json.dumps({"error": repr(e)}).encode())
        os._exit(1)
os.close(wfd)
raw = b""
while True:
    chunk = os.read(rfd, 65536)
    if not chunk:
        break
    raw += chunk
os.waitpid(pid, 0)
try:
    out = json.loads(raw.decode())
except Exception:
    out = {"error": raw.decode()[:200]}
check("the filter loads", out.get("loaded", [-1])[0] == 0, str(out.get("loaded", out.get("error"))))
EPERM = errno.EPERM
for name in SYS:
    check("%s returns EPERM" % name, out.get(name) == EPERM, "errno %s" % out.get(name))
    check("%s with the x32 flag returns EPERM" % name, out.get(name + "_x32") == EPERM, "errno %s" % out.get(name + "_x32"))
for k in ("keyctl_read_null", "keyctl_join", "keyctl_get_persistent", "add_key", "request_key"):
    check("%s returns EPERM" % k.replace("_", " "), out.get(k) == EPERM, "errno %s" % out.get(k))
for k in ("getpid", "getuid", "open_read", "pipe", "exec", "thread"):
    check("an ordinary call still works: %s" % k, out.get(k) is True, str(out.get(k)))
check("a permissive program added later does not lift the filter", out.get("keyctl_after_allow_all") == EPERM, "errno %s" % out.get("keyctl_after_allow_all"))

bad = [r for r in results if not r[1]]
for name, ok, detail in results:
    print("%s  %s%s" % ("ok  " if ok else "FAIL", name, "" if ok or not detail else "  (" + detail + ")"))
print("%d checks, %d failed" % (len(results), len(bad)))
subprocess.call(["rm", "-rf", tmp])
sys.exit(1 if bad else 0)
