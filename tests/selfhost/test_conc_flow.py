#!/usr/bin/env python3
"""CP-6: complete coroutine flow (yield as a stage boundary)."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parents[2]
COREC = BASE / "build" / "corec"
COREARCH = BASE / "build" / "corearch"

STRAIGHT = """\
import sched
import chan

flow fn gen(x: int) -> int:
    yield x + 1
    yield x + 2
    return x + 3

fn main() -> int:
    sched_init()
    out := alloc(16 * 8)
    n := conc_flow_run(fn.gen, 10, out)
    if n != 2:
        return n
    if cell_load(out, 0) != 11:
        return 2
    if cell_load(out, 8) != 12:
        return 3
    return 0
"""

LOOP = """\
import sched
import chan

flow fn counter(n: int) -> int:
    i : ., mut = 0
    loop:
        if i >= n:
            break
        yield i
        i = i + 1
    return n

fn main() -> int:
    sched_init()
    out := alloc(16 * 8)
    n := conc_flow_run(fn.counter, 3, out)
    if n != 3:
        return n
    if cell_load(out, 0) != 0:
        return 2
    if cell_load(out, 8) != 1:
        return 3
    if cell_load(out, 16) != 2:
        return 4
    return 0
"""

TOKEN = """\
import sched
import chan

g_t1 : int, mut = 0
g_t2 : int, mut = 0
g_r1 : string, mut
g_r2 : string, mut

flow fn endless(x: int) -> int:
    i : ., mut = 0
    loop:
        yield i
        i = i + 1
    return 0

flow fn once(x: int) -> int:
    yield 1
    return 0

fn drive1(x: int) -> int:
    out := alloc(4096)
    r := conc_flow_run_token(fn.endless, 0, out, g_t1)
    chan_send(g_r1, r)
    return 0

fn drive2(x: int) -> int:
    out := alloc(4096)
    r := conc_flow_run_token(fn.once, 0, out, g_t2)
    chan_send(g_r2, r)
    return 0

fn main() -> int:
    sched_init_n(2)
    g_t1 = conc_cancel_new()
    g_t2 = conc_cancel_new()
    if g_t1 < 0 || g_t2 < 0:
        return 1
    g_r1 = chan_make(8, 1)
    g_r2 = chan_make(8, 1)
    c1 := go drive1(0)
    c2 := go drive2(0)
    r2 := chan_recv(g_r2)
    if r2 != 1:
        return r2
    if conc_cancelled(g_t2) != 0:
        return 2
    conc_cancel_token(g_t1)
    r1 := chan_recv(g_r1)
    if r1 != concResultCancelled():
        return r1
    if conc_cancelled(g_t1) == 0:
        return 3
    conc_cancel_free(g_t1)
    conc_cancel_free(g_t2)
    return 0
"""

TIMEOUT = """\
import sched
import chan

g_ch : string, mut

flow fn stuck(x: int) -> int:
    return chan_recv(g_ch)

fn main() -> int:
    sched_init()
    g_ch = chan_make(8, 0)
    out := alloc(64)
    r := conc_flow_run_timeout(fn.stuck, 0, out, 20)
    if r != concResultTimeout():
        return r
    conc_flow_reset()
    return 0
"""

CANCEL = """\
import sched
import chan

flow fn gen(x: int) -> int:
    i : ., mut = 0
    loop:
        if i >= 1000:
            break
        yield i
        i = i + 1
    return 0

fn canceler(x: int) -> int:
    i : ., mut = 0
    loop:
        if i >= 10000:
            break
        i = i + 1
    conc_flow_cancel()
    return 0

fn main() -> int:
    sched_init_n(2)
    conc_flow_reset()
    c := go canceler(0)
    out := alloc(8192)
    r := conc_flow_run(fn.gen, 0, out)
    if r != concResultCancelled():
        return r
    if conc_flow_cancelled() == 0:
        return 2
    conc_flow_reset()
    return 0
"""

NESTED = """\
import sched
import chan

flow fn f(n: int) -> int:
    acc : ., mut = 0
    i : ., mut = 0
    loop:
        if i >= n:
            break
        if i % 2 == 0:
            acc = acc + i
            yield acc
        i = i + 1
    return acc

fn main() -> int:
    sched_init()
    out := alloc(16 * 8)
    n := conc_flow_run(fn.f, 6, out)
    if n != 3:
        return n
    if cell_load(out, 0) != 0:
        return 2
    if cell_load(out, 8) != 2:
        return 3
    if cell_load(out, 16) != 6:
        return 4
    return 0
"""


MULTI = """\
import sched
import chan

flow fn gen(x: int) -> int:
    yield 7
    yield 8
    yield 9
    return 0

fn main() -> int:
    sched_init()
    out := alloc(16 * 8)
    n := conc_flow_run(fn.gen, 0, out)
    if n != 3:
        return 10 + n
    if cell_load(out, 0) != 7:
        return 20
    if cell_load(out, 8) != 8:
        return 30
    if cell_load(out, 16) != 9:
        return 40
    return 0
"""

TOKEN_INTERLEAVE = """\
import sched
import chan

g_t1 : int, mut = 0
g_t2 : int, mut = 0
g_r1 : string, mut
g_r2 : string, mut

flow fn seq(base: int) -> int:
    yield base
    yield base + 1
    yield base + 2
    return 0

fn drive(base: int, token: int, ch: string) -> int:
    out := alloc(64)
    n := conc_flow_run_token(fn.seq, base, out, token)
    chan_send(ch, n)
    chan_send(ch, cell_load(out, 0))
    chan_send(ch, cell_load(out, 8))
    chan_send(ch, cell_load(out, 16))
    return 0

fn main() -> int:
    sched_init_n(2)
    g_t1 = conc_cancel_new()
    g_t2 = conc_cancel_new()
    if g_t1 < 0 || g_t2 < 0:
        return 1
    g_r1 = chan_make(8, 8)
    g_r2 = chan_make(8, 8)
    c1 := go drive(10, g_t1, g_r1)
    c2 := go drive(100, g_t2, g_r2)
    n1 := chan_recv(g_r1)
    a0 := chan_recv(g_r1)
    a1 := chan_recv(g_r1)
    a2 := chan_recv(g_r1)
    n2 := chan_recv(g_r2)
    b0 := chan_recv(g_r2)
    b1 := chan_recv(g_r2)
    b2 := chan_recv(g_r2)
    if n1 != 3 || n2 != 3:
        return 10 + n1 * 10 + n2
    if a0 != 10 || a1 != 11 || a2 != 12:
        return 20 + a0 * 100 + a1 * 10 + a2
    if b0 != 100 || b1 != 101 || b2 != 102:
        return 30 + b0 * 100 + b1 * 10 + b2
    return 0
"""

CANCEL_AFTER_YIELD = """\
import sched
import chan

g_tok : int, mut = 0
g_sig : string, mut
g_done : string, mut
g_out : string, mut

flow fn yielder(x: int) -> int:
    yield 1
    conc_yield()
    chan_send(g_sig, 1)
    loop:
        if conc_cancelled(g_tok) != 0:
            break
        conc_yield()
    return 0

fn driver(x: int) -> int:
    g_out = alloc(64)
    n := conc_flow_run_token(fn.yielder, 0, g_out, g_tok)
    chan_send(g_done, n)
    return 0

fn main() -> int:
    sched_init_n(2)
    g_tok = conc_cancel_new()
    if g_tok < 0:
        return 1
    g_sig = chan_make(8, 1)
    g_done = chan_make(8, 1)
    c := go driver(0)
    sig := chan_recv(g_sig)
    if sig != 1:
        return 2
    i : ., mut = 0
    loop:
        if i >= 1000000:
            break
        if cell_load(g_out, 0) == 1:
            break
        syscall3(24, 0, 0, 0)
        i = i + 1
    conc_cancel_token(g_tok)
    r := chan_recv(g_done)
    if r != concResultCancelled():
        return 10 + r
    if cell_load(g_out, 0) != 1:
        return 20
    conc_cancel_free(g_tok)
    return 0
"""

NESTED_FLOW = """\
import sched
import chan

flow fn inner(x: int) -> int:
    yield x
    yield x + 1
    return 0

flow fn outer(x: int) -> int:
    yield 0
    inner(x)
    yield 3
    return 0

fn main() -> int:
    sched_init()
    out := alloc(32 * 8)
    n := conc_flow_run(fn.outer, 10, out)
    if n != 4:
        return 10 + n
    if cell_load(out, 0) != 0:
        return 20
    if cell_load(out, 8) != 10:
        return 30
    if cell_load(out, 16) != 11:
        return 40
    if cell_load(out, 24) != 3:
        return 50
    return 0
"""

def run(cmd: list[str], timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=BASE, capture_output=True, text=True,
                          timeout=timeout)


def build_run(name: str, source: str) -> bool:
    with tempfile.TemporaryDirectory(prefix=f"{name}_") as td:
        root = Path(td)
        src = root / f"{name}.cr"
        ccr = root / f"{name}.ccr"
        elf = root / f"{name}.elf"
        src.write_text(source, encoding="utf-8")
        c = run([str(COREC), "ccr", str(src), "-o", str(ccr)])
        if c.returncode != 0:
            print(f"FAIL {name} corec")
            print(c.stdout[-1600:])
            print(c.stderr[-1600:])
            return False
        a = run([str(COREARCH), "--raw-int", "--elf", str(ccr), "-o", str(elf)])
        if a.returncode != 0:
            print(f"FAIL {name} corearch")
            print(a.stdout[-1600:])
            print(a.stderr[-1600:])
            return False
        r = run([str(elf)], timeout=60)
        if r.returncode != 0:
            print(f"FAIL {name} run rc={r.returncode}")
            print(r.stdout[-1600:])
            print(r.stderr[-1600:])
            return False
    print(f"PASS {name}")
    return True


def main() -> int:
    cases = [
        ("flow_straight", STRAIGHT),
        ("flow_loop", LOOP),
        ("flow_nested", NESTED),
        ("flow_cancel", CANCEL),
        ("flow_timeout", TIMEOUT),
        ("flow_token_isolation", TOKEN),
        ("flow_multi_yield", MULTI),
        ("flow_token_interleave", TOKEN_INTERLEAVE),
        ("flow_cancel_after_yield", CANCEL_AFTER_YIELD),
        ("flow_nested_call", NESTED_FLOW),
    ]
    ok = True
    for name, source in cases:
        ok = build_run(name, source) and ok
    print(f"{len(cases) if ok else 0}/{len(cases)} passed")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
