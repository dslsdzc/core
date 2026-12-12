#!/usr/bin/env python3
"""V6 M0: fileid/mod header rules (S12)."""
import sys

sys.path.insert(0, 'bootstrap')
from corec.frontend.lexer import Lexer
from corec.frontend.parser import Parser

passed = failed = 0


def parse(src, filename="<unknown>"):
    return Parser(Lexer(src).tokenize(), filename=filename).parse_compilation_unit()


def ok(name, fn):
    global passed, failed
    try:
        fn()
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: {e}')
        failed += 1


def bad(name, fn):
    global passed, failed
    try:
        fn()
    except SyntaxError:
        print(f'[PASS] {name}')
        passed += 1
    except Exception as e:
        print(f'[FAIL] {name}: wrong exception {type(e).__name__}: {e}')
        failed += 1
    else:
        print(f'[FAIL] {name}: accepted')
        failed += 1


ok('explicit fileid', lambda: (
    None if parse('fileid "helper"\nfn main() -> int:\n    return 0\n').fileid == 'helper'
    else (_ for _ in ()).throw(AssertionError(parse('fileid "helper"\nfn main() -> int:\n    return 0\n').fileid))
))
ok('default fileid from filename', lambda: (
    None if parse('fn main() -> int:\n    return 0\n', 'pkg/foo.cr').fileid == 'foo'
    else (_ for _ in ()).throw(AssertionError(parse('fn main() -> int:\n    return 0\n', 'pkg/foo.cr').fileid))
))
ok('mod declaration', lambda: (
    None if [m.path for m in parse('mod a::b\nfn main() -> int:\n    return 0\n').modules] == [['a', 'b']]
    else (_ for _ in ()).throw(AssertionError('mod path'))
))
bad('duplicate fileid', lambda: parse('fileid "a"\nfileid "b"\nfn main() -> int:\n    return 0\n'))
bad('duplicate mod', lambda: parse('mod a\nmod b\nfn main() -> int:\n    return 0\n'))
bad('fileid after declaration', lambda: parse('fn main() -> int:\n    return 0\nfileid "a"\n'))
bad('mod after declaration', lambda: parse('fn main() -> int:\n    return 0\nmod a\n'))
bad('invalid fileid identifier', lambda: parse('fileid "a-b"\nfn main() -> int:\n    return 0\n'))

print(f'\n{passed}/{passed + failed} passed')
if failed:
    print(f', {failed} failed')
    sys.exit(1)
