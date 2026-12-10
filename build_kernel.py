#!/usr/bin/env python3
"""build_kernel.py —— 构建 McTT→Core 内核 CLI（build/kernel）

内核文件列表 = src/kernel/*.cr（term_io/mctt/subst/nbe/subtype/check/kernel_main）
+ 依赖（rt.cr 的 argv 全局、io.cr/fmt.cr 的输出与字符串操作）。
复用 build_selfhost_native.py 的 Python bootstrap 管线（compile_and_assemble）。
"""
import sys

sys.path.insert(0, '.')

import build_selfhost_native as b

b.build_runtime()  # build/runtime.o（幂等）

src = b.concat(
    [
            'src/os/linux/runtime/rt.cr',
        'src/stdlib/io.cr',
        'src/stdlib/fmt.cr',
        'src/stdlib/toml.cr',
        'src/stdlib/os.cr',
        'src/stdlib/hotpatch.cr',    # rt.s 的 _hotpatch_sighup 引用 hp_load_config
        'src/stdlib/panic.cr',
        'src/stdlib/arena.cr',       # rt.s 引用 g_free
        'src/stdlib/conc.cr',        # CP-4 conc runtime
        # Runtime-side scheduler/chan moved to the OS axis (see
        # compiler_manifest.py COREC_FILES); keep this list in sync or the link
        # fails on sched_worker_run/chan_send.
        'src/os/linux/runtime/conc_cpu.cr',
        'src/os/linux/runtime/sched.cr',  # rt.s worker_entry 引用 sched_worker_run
        'src/os/linux/runtime/chan.cr',   # rt.s 引用 chan_send
        'src/kernel/bytes.cr',       # 字节辅助（w64/r64/_dyncpy，自包含——信任根不依赖编译器全局）
        'src/kernel/term_io.cr',
        'src/kernel/mctt.cr',
        'src/kernel/subst.cr',
        'src/kernel/nbe.cr',
        'src/kernel/subtype.cr',
        'src/kernel/check.cr',
        'src/kernel/kernel_main.cr',
    ],
    wrapper_fn='kernel_main',
)

b.compile_and_assemble(src, label='kernel', out_name='kernel')

# Exact kernel build identity for CSR1 CERT.kernel_build_id. Hashing the binary
# in Core (pure-arithmetic SHA-256) is too slow for every -s build, so the build
# writes the raw 32-byte SHA-256 next to the kernel; the verifier recomputes it
# from the binary and requires a match.
import hashlib, os
_kernel = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build', 'kernel')
with open(_kernel, 'rb') as _fh:
    _digest = hashlib.sha256(_fh.read()).digest()
with open(_kernel + '.buildid', 'wb') as _fh:
    _fh.write(_digest)
print(f'  build id: {_digest.hex()} -> build/kernel.buildid')
