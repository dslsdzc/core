#!/usr/bin/env python3
"""V6 T0-05 / M0：旧语法 -> V6 文本的**语法感知**机械迁移工具（第一版）。

出处：
  - docs/superpowers/plans/2026-11-29-core-v6-t0-implementation.md
    「迁移策略 / 迁移工具」与附录 C I9：语法感知、不做大规模正则替换、
    无法安全转换的写法登记而不猜测、每条规则配反向规范化检查。
  - docs/developer/syntax.md（V6 目标语法）§1–§4、§7–§8、§14、§16。
  - docs/archive/syntax-v4.md（迁移前语法）。

纪律：
  * 只改形状，不改语义。工具不进入编译器，不做语言裁决。
  * 词法级扫描：注释、字符串、字符字面量不参与替换；`self`/`continue`/
    `0x` 出现在注释或字符串中不会被改写。
  * 无法安全转换的结构写进 `untranslatable` 登记，并保留原文；不猜测。
  * 每条规则登记可逆性。所有编辑同时写入 ledger，`reverse_with_ledger`
    可逐字节还原（含不可逆规则）；纯文本反向 `reverse_text` 只还原可逆规则，
    其余在 `ambiguous` 中登记。

规则表（`applied` 键 -> 可逆性）：

  | 规则键 | 输入 -> 输出 | 可逆性 |
  |---|---|---|
  | self_receiver_to_this | `self` -> `this` | 文本可逆（接收者位置） |
  | self_type_to_this | `Self` -> `this`（类型位） | 文本可逆（类型位） |
  | continue_to_next | `continue` -> `next` | 文本可逆（无 `next` 标识符冲突时） |
  | fn_pub_tag | 函数尾 `, pub:` -> `@[!pub]` | 文本可逆（规范尾形式） |
  | pub_prefix_to_tag | `pub fn` -> `@[!pub]` | 拼写不可逆（反向取尾形式） |
  | extern_to_tag | `extern fn` -> `@[!extern]` | 文本可逆 |
  | flow_to_tag | `flow f` -> `@[!flow] fn f` | 文本可逆 |
  | ffi_tag | `@ffi(...)` -> `@[!ffi(...)]` | 文本可逆 |
    | hotpatch_tag | `@hotpatch(...)` -> `@[!hotpatch(...)]` | 文本可逆 |
    | unsafe_tag / spec_tag | `@unsafe` / `@spec` -> `@[!unsafe]` / `@[spec]` | 文本可逆 |
    | execution_domain_tag | `@preferredDomain/ @executionDomain` -> `@[executionDomain]` / `@[!executionDomain]` | 文本可逆 |
  | region_domain_tag | 局部 `@preferredDomain` / `@executionDomain` -> `@executionDomain` / `@!executionDomain` | 文本可逆 |
  | next_ident_rename | 旧标识符 `next` -> 文件内唯一新名（如 `next_slot`） | 不可逆（拼写丢失） |
  | struct_decl_to_type_alias | `struct S:` -> `type S = <...>` | 不可逆（名义身份按 D5 消失） |
  | struct_literal_to_named_relation | `S { f = v }` -> `<f: v>` | 不可逆（构造器名消失） |
  | hex/binary/octal_to_decimal | `0x..`/`0b..`/`0o..` -> 十进制 | 不可逆（基数拼写丢失） |
    | pub_binding_dropped / pub_field_dropped / pub_decl_dropped | 去掉 `, pub` | 不可逆（V6 无对应位置） |
  | auto_to_inferred_placeholder | `auto` -> `.` | 不可逆（`. ` 同时是原生推导占位） |
  | multiline_paren_fold | 跨行 `(...)` -> 单行（换行/缩进折叠为空格） | Layout 形变（ledger 可逐字节还原） |
  | paren_line_comment_to_block | 折叠组内 `// ...` -> `/* ... */` | Layout 形变（ledger 可逐字节还原） |
  | match_arm_bar | 跨行 Match 臂首补 `| `（§10.7） | Layout 形变（ledger 可逐字节还原） |
  | arrow_colon_arm | 旧 `=>:` 臂体 -> V6 `:` 过程体臂 | Layout 形变（ledger 可逐字节还原） |

CLI：
    python3 tools/v6_migrate.py migrate FILE [--output OUT] [--ledger-out LEDGER.json] [--json]
    python3 tools/v6_migrate.py check FILE [--json]
    python3 tools/v6_migrate.py reverse FILE [--ledger LEDGER.json] [--output OUT]
    python3 tools/v6_migrate.py report DIR [--details] [--json]

`check` 的判定：
  1. ledger 反向必须与输入逐字节相同（保证编辑没有越界/漏记）；
  2. 纯文本反向：`status == clean` 时必须与输入逐字节相同；
  3. 不可逆规则必须已在 `irreversible` 中逐处登记。
三类都过才 PASS。

注意：本工具是 M0 迁移工具，不是常设回归门。迁移收尾后应冻结或删除，
不得让常设判定面依赖它。
"""

import argparse
import bisect
import json
import os
import re
import sys
from dataclasses import dataclass, field

# ── 规则元数据 ────────────────────────────────────────────────────────────────
RULES = {
    'self_receiver_to_this': ('self -> this', 'text'),
    'self_type_to_this': ('Self -> this (type position)', 'text'),
    'continue_to_next': ('continue -> next', 'text'),
    'fn_pub_tag': ('func tail , pub: -> @[!pub]', 'text'),
    'pub_prefix_to_tag': ('pub fn -> @[!pub] + fn', 'spelling'),
    'extern_to_tag': ('extern fn -> @[!extern] + fn', 'text'),
    'flow_to_tag': ('flow f -> @[!flow] + fn f', 'text'),
    'ffi_tag': ('@ffi(..) -> @[!ffi(..)]', 'text'),
    'hotpatch_tag': ('@hotpatch(..) -> @[!hotpatch(..)]', 'text'),
    'unsafe_tag': ('@unsafe -> @[!unsafe]', 'text'),
    'spec_tag': ('@spec -> @[spec]', 'text'),
    'execution_domain_tag': ('@preferredDomain/@executionDomain -> @[..]', 'text'),
    'region_domain_tag': ('local @preferredDomain/@executionDomain -> region annotation', 'text'),
    'next_ident_rename': ('identifier next -> file-local unique name', 'irreversible'),
    'struct_decl_to_type_alias': ('struct S: -> type S = <..>', 'irreversible'),
    'struct_literal_to_named_relation': ('S { f = v } -> <f: v>', 'irreversible'),
    'hex_to_decimal': ('0x.. -> decimal', 'irreversible'),
    'binary_to_decimal': ('0b.. -> decimal', 'irreversible'),
    'octal_to_decimal': ('0o.. -> decimal', 'irreversible'),
    'pub_binding_dropped': (', pub on binding dropped', 'irreversible'),
    'pub_field_dropped': (', pub on field dropped', 'irreversible'),
    'pub_decl_dropped': (', pub / pub prefix on type/enum/interface dropped', 'irreversible'),
    'auto_to_inferred_placeholder': ('auto -> .', 'irreversible'),
    'multiline_paren_fold': ('multiline (...) -> single line', 'layout'),
    'paren_line_comment_to_block': ('// inside folded (...) -> /* */', 'layout'),
    'match_arm_bar': ('match arm line -> | arm', 'layout'),
    'arrow_colon_arm': ('match arm =>: -> :', 'layout'),
}
IRREVERSIBLE_RULES = {k for k, (_, kind) in RULES.items()
                      if kind in ('irreversible', 'spelling', 'layout')}
TEXT_REVERSIBLE_RULES = {k for k, (_, kind) in RULES.items() if kind == 'text'}

# 旧 `@` 形式的迁移映射（行首注解）。
TAG_TO_LABEL = {
    'ffi': ('!ffi', True),
    'hotpatch': ('!hotpatch', True),
    'flow': ('!flow', True),
    'unsafe': ('!unsafe', True),
    'spec': ('spec', True),
    'pub': ('!pub', True),
}
# V6 §16.2：这些不是 Core 源码标注，不能机械改写成标签组。
REMOVED_SOURCE_ANNOTATIONS = {'inline', 'unroll', 'section', 'fast', 'NoBoundsCheck'}
# 需要按“函数标签 / 局部 Region 注解”分流的执行域注解。
DOMAIN_ANNOTATIONS = {'preferredDomain', 'executionDomain'}

IDENT_START = re.compile(r'[A-Za-z_]')
IDENT_BODY = re.compile(r"[A-Za-z0-9_']")
NUMBER_PREFIX = re.compile(r'0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+')
NUMBER_DECIMAL = re.compile(r'[0-9][0-9_]*(?:\.[0-9][0-9_]*)?(?:[eE][+-]?[0-9]+)?')
MULTI_OPS = (
    '==>', '...', '..=', '->', '=>', ':=', '::', '..', '|>', '>|',
    '&&', '||', '==', '!=', '<=', '>=', '+=', '-=', '*=', '/=',
)


class MigrateError(Exception):
    pass


def has_interpolation_hole(text):
    """字符串字面量里是否有**未转义**的 `${`（`\\${` 是字面量）。"""
    i = text.find('${')
    while i >= 0:
        if i == 0 or text[i - 1] != '\\':
            return True
        i = text.find('${', i + 2)
    return False


# ── 词法 ──────────────────────────────────────────────────────────────────────
@dataclass
class Token:
    kind: str          # IDENT | NUMBER | STRING | CHAR | COMMENT | PUNCT
    text: str
    start: int
    end: int
    line: int          # 0-based
    col: int


class Source:
    def __init__(self, text):
        self.text = text
        starts = [0]
        for i, ch in enumerate(text):
            if ch == '\n':
                starts.append(i + 1)
        self.line_starts = starts

    def line_of(self, offset):
        return bisect.bisect_right(self.line_starts, offset) - 1

    def col_of(self, offset):
        return offset - self.line_starts[self.line_of(offset)]

    def line_start(self, line):
        return self.line_starts[line]

    def line_end(self, line):
        """行尾偏移（不含换行符）。"""
        if line + 1 < len(self.line_starts):
            return self.line_starts[line + 1] - 1
        return len(self.text)

    def line_end_with_nl(self, line):
        if line + 1 < len(self.line_starts):
            return self.line_starts[line + 1]
        return len(self.text)

    def line_text(self, line):
        return self.text[self.line_start(line):self.line_end(line)]

    def line_count(self):
        return len(self.line_starts)


def _scan_string(text, i):
    """返回字符串 token 的结束偏移（不含）。支持普通/三重/原始前缀由调用方处理。"""
    n = len(text)
    triple = text.startswith('"""', i)
    quote = '"""' if triple else '"'
    j = i + len(quote)
    while j < n:
        if text[j] == '\\':
            j += 2
            continue
        if text.startswith(quote, j):
            return j + len(quote)
        if not triple and text[j] == '\n':
            return j          # 未闭合：吃到行尾，交给上层报告
        j += 1
    return n


def _scan_char(text, i):
    n = len(text)
    j = i + 1
    while j < n:
        if text[j] == '\\':
            j += 2
            continue
        if text[j] == "'":
            return j + 1
        if text[j] == '\n':
            return j
        j += 1
    return n


def _scan_block_comment(text, i):
    n = len(text)
    depth = 1
    j = i + 2
    while j < n and depth:
        if text.startswith('/*', j):
            depth += 1
            j += 2
        elif text.startswith('*/', j):
            depth -= 1
            j += 2
        else:
            j += 1
    return j


def tokenize(text):
    """词法扫描。返回全部 token（含 COMMENT）；空白与换行不产 token。"""
    src = Source(text)
    toks = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c in ' \t\r\f\v':
            i += 1
            continue
        if c == '\n':
            i += 1
            continue
        if text.startswith('//', i):
            j = text.find('\n', i)
            if j < 0:
                j = n
            toks.append(Token('COMMENT', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        if text.startswith('/*', i):
            j = _scan_block_comment(text, i)
            toks.append(Token('COMMENT', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        # 原始/多行字符串前缀 r"..." / r"""..."""
        if c == 'r' and i + 1 < n and text[i + 1] == '"':
            j = _scan_string(text, i + 1)
            toks.append(Token('STRING', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        if c == '"':
            j = _scan_string(text, i)
            toks.append(Token('STRING', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        if c == "'":
            j = _scan_char(text, i)
            toks.append(Token('CHAR', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        if IDENT_START.match(c):
            j = i + 1
            while j < n and IDENT_BODY.match(text[j]):
                j += 1
            toks.append(Token('IDENT', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        if c.isdigit():
            m = NUMBER_PREFIX.match(text, i)
            if not m:
                m = NUMBER_DECIMAL.match(text, i)
            if not m:
                # Non-ASCII digit or digit followed by an unexpected character:
                # keep scanning instead of crashing; the caller reports syntax.
                i += 1
                continue
            j = m.end()
            toks.append(Token('NUMBER', text[i:j], i, j, src.line_of(i), src.col_of(i)))
            i = j
            continue
        op = None
        for cand in MULTI_OPS:
            if text.startswith(cand, i):
                op = cand
                break
        if op:
            toks.append(Token('PUNCT', op, i, i + len(op), src.line_of(i), src.col_of(i)))
            i += len(op)
            continue
        toks.append(Token('PUNCT', c, i, i + 1, src.line_of(i), src.col_of(i)))
        i += 1
    return toks


# ── 编辑模型 ──────────────────────────────────────────────────────────────────
@dataclass
class Edit:
    start: int
    end: int
    old: str
    new: str
    rule: str
    seq: int = 0


def apply_edits(text, edits):
    # 同起点的插入必须先于替换/删除应用，否则插入会被已前进的 pos 判成重叠。
    ordered = sorted(edits, key=lambda e: (e.start, 0 if e.start == e.end else 1, e.seq))
    out = []
    pos = 0
    for e in ordered:
        if e.start < pos:
            raise MigrateError(
                f'overlapping edits at {e.start}: {e.rule} after pos={pos}')
        out.append(text[pos:e.start])
        out.append(e.new)
        pos = e.end
    out.append(text[pos:])
    return ''.join(out)


@dataclass
class Record:
    rule: str
    line: int          # 1-based
    col: int           # 1-based
    detail: str
    snippet: str = ''

    def to_dict(self):
        return {
            'rule': self.rule,
            'line': self.line,
            'col': self.col,
            'detail': self.detail,
            'snippet': self.snippet,
        }


@dataclass
class MigrationResult:
    text: str
    edits: list
    applied: dict
    irreversible: list
    untranslatable: list
    status: str
    stats: dict = field(default_factory=dict)

    def ledger(self):
        return [{'start': e.start, 'end': e.end, 'old': e.old,
                 'new': e.new, 'rule': e.rule} for e in self.edits]

    def report(self, path=None):
        return {
            'file': path,
            'status': self.status,
            'applied': dict(sorted(self.applied.items())),
            'irreversible': [r.to_dict() for r in self.irreversible],
            'untranslatable': [r.to_dict() for r in self.untranslatable],
            'edits': len(self.edits),
            'stats': dict(sorted(self.stats.items())),
        }


# ── 迁移器 ────────────────────────────────────────────────────────────────────
class Migrator:
    def __init__(self, text):
        self.text = text
        self.src = Source(text)
        self.tokens = tokenize(text)
        self.sig = [t for t in self.tokens if t.kind != 'COMMENT']
        self.pair = self._match_delims()
        self.line_sig = {}
        for idx, t in enumerate(self.sig):
            self.line_sig.setdefault(t.line, []).append(idx)
        self.first = self._line_first_sig()
        self.edits = []
        self.insertions = []
        self.applied = {}
        self.irreversible = []
        self.untranslatable = []
        self.stats = {}
        self._seq = 0
        self.handled_pub_offsets = set()
        self.fn_header_ranges = []
        self.struct_ranges = []       # (header_start, body_end_offset) 仅用于分类
        self.pattern_token_idx = set()
        self.removed_annotation_offsets = set()
        self.has_this_identifier = any(t.text == 'this' for t in self.sig)
        self.has_next_identifier = any(t.text == 'next' for t in self.sig)
        self.has_self = any(t.text in ('self', 'Self') for t in self.sig)
        self.has_continue = any(t.text == 'continue' for t in self.sig)
        # V6 把 `next` 收紧为循环尾关键字；旧 `next` 标识符统一改名。名字在
        # __init__ 里定下，struct 字段行重排也要用同一个名字。
        self.next_new_name = None
        if self.has_next_identifier:
            used = {t.text for t in self.sig}
            base = 'next_slot'
            name = base
            n = 2
            while name in used:
                name = f'{base}_{n}'
                n += 1
            self.next_new_name = name

    # -- 基础工具 ---------------------------------------------------------
    def _match_delims(self):
        opens = {'(': ')', '[': ']', '{': '}'}
        closes = {v: k for k, v in opens.items()}
        stack = []
        pair = {}
        for idx, t in enumerate(self.sig):
            if t.text in opens:
                stack.append((t.text, idx))
            elif t.text in closes:
                if stack and stack[-1][0] == closes[t.text]:
                    _, oi = stack.pop()
                    pair[oi] = idx
                    pair[idx] = oi
                else:
                    # 不配对的定界符：保持可诊断，不在这里抛错。
                    stack.append((t.text, idx))
        return pair

    def _tok(self, idx):
        return self.sig[idx]

    def _is_ident(self, idx):
        return 0 <= idx < len(self.sig) and self.sig[idx].kind == 'IDENT'

    def _next_sig(self, idx):
        return idx + 1 if idx + 1 < len(self.sig) else None

    def _prev_sig(self, idx):
        return idx - 1 if idx > 0 else None

    def _line_first_sig(self):
        """0-based 行号 -> 该行首个 non-comment token 的 sig 下标（无则 None）。"""
        first = {}
        for idx, t in enumerate(self.sig):
            first.setdefault(t.line, idx)
        for line in range(self.src.line_count()):
            first.setdefault(line, None)
        return first

    def _line_sig_indices(self, line):
        return self.line_sig.get(line, [])

    def _line_is_blank(self, line):
        return not self.src.line_text(line).strip()

    def _line_is_comment_only(self, line):
        return self.first.get(line) is None and not self._line_is_blank(line)

    def _indent(self, line):
        text = self.src.line_text(line)
        return text[:len(text) - len(text.lstrip(' \t'))]

    def _line_start_offset(self, line):
        return self.src.line_start(line)

    def record_untranslatable(self, rule, line, col, detail, snippet=''):
        self.untranslatable.append(Record(rule, line + 1, col + 1, detail, snippet))

    def record_irreversible(self, rule, line, col, detail, snippet=''):
        self.irreversible.append(Record(rule, line + 1, col + 1, detail, snippet))

    def add_edit(self, start, end, new, rule, expect=None, count=True):
        old = self.text[start:end]
        if expect is not None and old != expect:
            raise MigrateError(
                f'edit mismatch for {rule}: {old!r} != {expect!r}')
        self.edits.append(Edit(start, end, old, new, rule, self._seq))
        self._seq += 1
        if new != old and count:
            self.applied[rule] = self.applied.get(rule, 0) + 1

    def add_insert(self, offset, text, rule):
        self.insertions.append((offset, len(self.insertions), text, rule))

    def _note_decl_range(self, start_token_idx, end_token_idx):
        self.fn_header_ranges.append((start_token_idx, end_token_idx))

    # -- 预扫描 -----------------------------------------------------------
    def detect_pattern_contexts(self):
        """Match 臂 `| Pattern =>`：Pattern 里的 struct pattern 不做字面量改写。"""
        for line in range(self.src.line_count()):
            idxs = self._line_sig_indices(line)
            if not idxs:
                continue
            if self.sig[idxs[0]].text != '|':
                continue
            arrow = None
            for k in idxs:
                if self.sig[k].text == '=>':
                    arrow = k
                    break
            end = arrow if arrow is not None else idxs[-1]
            for k in idxs:
                self.pattern_token_idx.add(k)
                if k == end:
                    break

    def _in_pattern(self, idx):
        return idx in self.pattern_token_idx

    def detect_conflicts(self):
        if self.has_this_identifier:
            # `this` 在旧语料里是普通标识符。V6 中它是上下文关键字；
            # 文本反向无法区分它是否来自 self/Self，登记为不可安全转换。
            for idx, t in enumerate(self.sig):
                if t.text == 'this':
                    self.record_untranslatable(
                        'this_identifier_ambiguity', t.line, t.col,
                        '旧源码已有 this 标识符；V6 反向无法区分标识符与接收者',
                        self.src.line_text(t.line).strip())
                    break
        if self.has_self and self.has_this_identifier:
            for idx, t in enumerate(self.sig):
                if t.text == 'self':
                    self.record_untranslatable(
                        'self_this_collision', t.line, t.col,
                        'self -> this 与既有 this 标识符冲突', '')
                    break
        # 字符串插值里的表达式不参与本次 token 改写（保守登记）。
        for t in self.tokens:
            if t.kind == 'STRING' and not t.text.startswith('r"') \
                    and has_interpolation_hole(t.text):
                self.record_untranslatable(
                    'string_interpolation', t.line, t.col,
                    '字符串插值内嵌表达式未迁移；需人工检查', t.text[:60])

    def detect_multiline_parens(self):
        """V6 §1.6：任何圆括号组必须完整位于同一行。跨行组折叠为单行。

        规则是 **layout 形变**：只把组内 token 之间的换行/缩进折叠为一个空格，
        不改 token 文本；组内 `//` 行注释会吞掉后续内容，因此同批转成单行块注释
        （`/* ... */`）。注释含 `/*`/`*/` 时无法安全转块注释，登记不可转换并跳过
        该组。ledger 反向可逐字节还原；纯文本反向无法恢复原换行位置，故列为
        layout 不可逆规则。
        """
        seen = set()
        groups = []
        for idx, t in enumerate(self.sig):
            if t.text != '(' or idx not in self.pair:
                continue
            close = self.pair[idx]
            if self.sig[close].line != t.line:
                groups.append((idx, close))
                seen.add((t.line, self.sig[close].line))
        self.stats['multiline_paren_groups'] = len(seen)
        if not groups:
            return
        # 只处理最外层跨行组：嵌套组被外层覆盖（单行的外层不可能含跨行内层）。
        outer = []
        for idx, close in groups:
            nested = any(o < idx and close < c for o, c in groups)
            if not nested:
                outer.append((idx, close))
        seen_gaps = set()
        seen_comments = set()
        folded_groups = 0
        converted_comments = 0
        for idx, close in outer:
            open_tok = self.sig[idx]
            close_tok = self.sig[close]
            inner = [t for t in self.tokens
                     if t.start >= open_tok.start and t.end <= close_tok.end]
            bad_comment = None
            for t in inner:
                if t.kind != 'COMMENT':
                    continue
                if t.text.startswith('//'):
                    if '/*' in t.text or '*/' in t.text:
                        bad_comment = t
                        break
            if bad_comment is not None:
                self.record_untranslatable(
                    'multiline_paren_comment', bad_comment.line, bad_comment.col,
                    '行注释含块注释定界符，无法安全转为单行块注释',
                    self.src.line_text(bad_comment.line).strip())
                continue
            for k in range(len(inner) - 1):
                a, b = inner[k], inner[k + 1]
                gap = self.text[a.end:b.start]
                if '\n' not in gap:
                    continue
                if a.end in seen_gaps:
                    continue
                seen_gaps.add(a.end)
                self.add_edit(a.end, b.start, ' ', 'multiline_paren_fold',
                              expect=gap)
            for t in inner:
                if t.kind != 'COMMENT' or t.start in seen_comments:
                    continue
                if t.text.startswith('//'):
                    seen_comments.add(t.start)
                    body = t.text[2:]
                    self.add_edit(t.start, t.end, '/*' + body + ' */',
                                  'paren_line_comment_to_block', expect=t.text)
                    converted_comments += 1
                elif '\n' in t.text:
                    # 跨行块注释本身也带换行：保留文本、折叠注释内换行。
                    seen_comments.add(t.start)
                    collapsed = re.sub(r'\s*\n\s*', ' ', t.text)
                    self.add_edit(t.start, t.end, collapsed,
                                  'multiline_paren_fold', expect=t.text)
            folded_groups += 1
        if folded_groups:
            self.record_irreversible(
                'multiline_paren_fold', 0, 0,
                f'{folded_groups} 组跨行圆括号折叠为单行（§1.6）；'
                f'原换行/缩进仅存于 ledger', '')
        if converted_comments:
            self.record_irreversible(
                'paren_line_comment_to_block', 0, 0,
                f'{converted_comments} 条组内行注释转为单行块注释；'
                f'原写法仅存于 ledger', '')

    def detect_removed_annotations(self):
        for idx, t in enumerate(self.sig):
            if t.text != '@' or idx + 1 >= len(self.sig):
                continue
            name = self.sig[idx + 1]
            if name.kind == 'IDENT' and name.text in REMOVED_SOURCE_ANNOTATIONS:
                self.removed_annotation_offsets.add(idx)
                self.record_untranslatable(
                    'removed_source_annotation', t.line, t.col,
                    f'@ {name.text} 不是 V6 源码标注（§16.2），无机械等价标签',
                    self.src.line_text(t.line).strip())

    def pass_match_arm_bars(self):
        """§10.7：跨行 Match 的每个臂行首必须写 `|`。

        只处理 Layout 体（`match ...:` 后换行）；单行 `match x: | a => ..`
        本来就有 `|`，不重复添加。臂识别 = 体首行的缩进层级；更深缩进是该臂
        的表达式体，更浅缩进是 Match 结束。
        """
        total = 0
        done_match_lines = set()
        for idx, t in enumerate(self.sig):
            if t.text != 'match' or t.line in done_match_lines:
                continue
            j = idx + 1
            if j < len(self.sig) and self.sig[j].text == '?':
                j += 1
            k = j
            depth = 0
            colon = None
            while k < len(self.sig):
                txt = self.sig[k].text
                if txt in ('(', '['):
                    depth += 1
                elif txt in (')', ']'):
                    depth -= 1
                elif txt == ':' and depth == 0:
                    colon = k
                    break
                elif txt == '=>':
                    break
                k += 1
            if colon is None:
                continue
            if colon + 1 < len(self.sig) and self.sig[colon + 1].line == self.sig[colon].line:
                continue  # 单行体
            done_match_lines.add(t.line)
            arm_indent = None
            line = self.sig[colon].line + 1
            while line < self.src.line_count():
                if not self._line_is_blank(line) and not self._line_is_comment_only(line):
                    text = self.src.line_text(line)
                    arm_indent = len(text) - len(text.lstrip(' \t'))
                    break
                line += 1
            if arm_indent is None:
                continue
            while line < self.src.line_count():
                if self._line_is_blank(line) or self._line_is_comment_only(line):
                    line += 1
                    continue
                text = self.src.line_text(line)
                indent = len(text) - len(text.lstrip(' \t'))
                if indent < arm_indent:
                    break
                if indent > arm_indent:
                    line += 1
                    continue
                idxs = self._line_sig_indices(line)
                if idxs and self.sig[idxs[0]].text != '|':
                    pos = self.src.line_start(line) + indent
                    self.add_insert(pos, '| ', 'match_arm_bar')
                    total += 1
                line += 1
        if total:
            self.applied['match_arm_bar'] = total
            self.record_irreversible(
                'match_arm_bar', 0, 0,
                f'{total} 个跨行 Match 臂补 `|` 前缀（§10.7）；原布局仅存于 ledger', '')

    def pass_arrow_colon_arms(self):
        """v4 兼容形 `| Pattern =>:` -> V6 过程体臂 `| Pattern:`。"""
        total = 0
        for idx, t in enumerate(self.sig):
            if t.text != '=>' or idx + 1 >= len(self.sig):
                continue
            nxt = self.sig[idx + 1]
            if nxt.text != ':' or nxt.line != t.line:
                continue
            start = t.start
            if idx > 0 and self.sig[idx - 1].line == t.line:
                start = self.sig[idx - 1].end
            old = self.text[start:nxt.end]
            self.add_edit(start, nxt.end, ':', 'arrow_colon_arm', expect=old)
            total += 1
        if total:
            self.applied['arrow_colon_arm'] = total
            self.record_irreversible(
                'arrow_colon_arm', 0, 0,
                f'{total} 个旧 `=>:` 臂体改为 V6 过程体 `:`；原拼写仅存于 ledger', '')

    # -- struct 声明 ------------------------------------------------------
    def _canonical_struct_field_line(self, line, indent):
        """把一行旧 struct 字段拆成 V6 Layout 成员（每行一个 `IDENT : Type`）。

        支持 `a: int, b: int`、行尾 `, pub,` 与行尾注释；无法拆分时返回 None。
        """
        src = self.src
        idxs = self._line_sig_indices(line)
        line_end = src.line_end(line)
        comment = None
        for t in self.tokens:
            if t.kind == 'COMMENT' and t.line == line:
                comment = t
                break
        limit = comment.start if comment is not None else line_end
        toks = [self.sig[k] for k in idxs if self.sig[k].start < limit]
        fields = []
        seg_start = 0
        i = 0
        depth = 0
        while i < len(toks):
            txt = toks[i].text
            if txt in ('(', '[', '{'):
                depth += 1
            elif txt in (')', ']', '}'):
                depth -= 1
            elif depth == 0 and txt == ',':
                seg = toks[seg_start:i]
                if seg:
                    fields.append(seg)
                i += 1
                if i < len(toks) and toks[i].text == 'pub':
                    i += 1
                    if i < len(toks) and toks[i].text == ',':
                        i += 1
                seg_start = i
                continue
            i += 1
        if seg_start < len(toks):
            fields.append(toks[seg_start:])
        if not fields:
            return None
        out = []
        for seg in fields:
            if len(seg) < 3 or seg[0].kind != 'IDENT' or seg[1].text != ':':
                return None
            # 字段名里的旧标识符 `next` 与 token 改名保持同一新名（这些行由
            # 本 pass 整行重建，不能被 pass_next_idents 的 token 编辑覆盖）。
            parts = []
            pos = seg[0].start
            for tok in seg:
                parts.append(self.text[pos:tok.start])
                if tok.kind == 'IDENT' and tok.text == 'next' \
                        and self.next_new_name is not None:
                    parts.append(self.next_new_name)
                else:
                    parts.append(tok.text)
                pos = tok.end
            parts.append(self.text[pos:seg[-1].end])
            text = ''.join(parts).strip()
            out.append(f'{indent}{text}')
        if comment is not None:
            out[-1] += ' ' + self.text[comment.start:line_end]
        return '\n'.join(out)

    def pass_struct_decls(self):
        first = self.first
        for line in range(self.src.line_count()):
            idx = first.get(line)
            if idx is None:
                continue
            toks = [self.sig[idx]]
            j = idx
            # 允许旧兼容前缀 `pub struct`。
            if toks[0].text == 'pub' and idx + 1 < len(self.sig) and self.sig[idx + 1].text == 'struct':
                j = idx + 1
                toks = [self.sig[j]]
            if self.sig[j].text != 'struct':
                continue
            self._convert_struct_decl(j, line)

    def _convert_struct_decl(self, struct_idx, header_line):
        src = self.src
        # 头部必须在本行用 `:` 结束。
        colon = None
        k = struct_idx + 1
        while k < len(self.sig) and self.sig[k].line == header_line:
            if self.sig[k].text == ':':
                colon = k
                break
            k += 1
        if colon is None:
            self.record_untranslatable(
                'struct_decl_shape', header_line, 0,
                'struct 头部未在单行内以 : 结束，不猜测', src.line_text(header_line).strip())
            return
        name_tok = self.sig[struct_idx + 1] if struct_idx + 1 < len(self.sig) else None
        if name_tok is None or name_tok.kind != 'IDENT' or name_tok.line != header_line:
            self.record_untranslatable(
                'struct_decl_shape', header_line, 0,
                'struct 缺少类型名', src.line_text(header_line).strip())
            return
        header_tokens = self.sig[struct_idx:colon + 1]
        has_layout = any(t.text == 'layout' for t in header_tokens)
        if has_layout:
            self.record_untranslatable(
                'struct_layout_clause', header_line, 0,
                'struct layout(...) 在 V6 中无等价声明；不丢弃布局语义',
                src.line_text(header_line).strip())
            return

        indent = self._indent(header_line)
        body_start = header_line + 1
        body_lines = []
        end_line = body_start
        while end_line < src.line_count():
            if self._line_is_blank(end_line) or self._line_is_comment_only(end_line):
                body_lines.append(end_line)
                end_line += 1
                continue
            line_indent = len(self._indent(end_line).expandtabs())
            if line_indent <= len(indent.expandtabs()):
                break
            body_lines.append(end_line)
            end_line += 1

        field_lines = []
        field_rebuild = {}
        for line in body_lines:
            if self._line_is_blank(line) or self._line_is_comment_only(line):
                continue
            idxs = self._line_sig_indices(line)
            if len(idxs) < 2 or self.sig[idxs[0]].kind != 'IDENT' or self.sig[idxs[1]].text != ':':
                self.record_untranslatable(
                    'struct_field_shape', line, 0,
                    'struct 体不是可机械转换的字段行（IDENT : Type）',
                    src.line_text(line).strip())
                return
            rebuilt = self._canonical_struct_field_line(line, self._indent(line))
            if rebuilt is None:
                self.record_untranslatable(
                    'struct_field_shape', line, 0,
                    'struct 字段行无法机械拆分为 IDENT : Type',
                    src.line_text(line).strip())
                return
            field_rebuild[line] = rebuilt
            for k in idxs:
                if self.sig[k].text == ',':
                    self.handled_pub_offsets.add(self.sig[k].start)
                elif self.sig[k].text == 'pub':
                    self.applied['pub_field_dropped'] = \
                        self.applied.get('pub_field_dropped', 0) + 1
                    self.record_irreversible(
                        'pub_field_dropped', line, self.sig[k].col,
                        'struct 字段 , pub 在 V6 具名关系中无对应位置',
                        src.line_text(line).strip())
            field_lines.append(line)

        # 记录范围，供后续 pub 分类与重叠检查。
        range_end = src.line_start(end_line) if end_line < src.line_count() else len(self.text)
        self.struct_ranges.append((src.line_start(header_line), range_end))

        # 头部替换：保留 `:` 之后的行尾注释。
        total_pub = 0
        for t in header_tokens:
            if t.text == 'pub':
                total_pub += 1
        header_rest = self.text[self.sig[colon].end:src.line_end(header_line)]
        new_header = f'{indent}type {name_tok.text} = <{header_rest}'
        self.add_edit(src.line_start(header_line), src.line_end(header_line),
                      new_header, 'struct_decl_to_type_alias',
                      expect=self.text[src.line_start(header_line):src.line_end(header_line)])
        self.record_irreversible(
            'struct_decl_to_type_alias', header_line, 0,
            f'struct {name_tok.text} -> type {name_tok.text} = <...>（D5：别名不创建名义身份）',
            src.line_text(header_line).strip())
        if total_pub:
            self.record_irreversible(
                'pub_decl_dropped', header_line, 0,
                'struct 的 pub 无 V6 对应位置；按 §2.6 由公开 API 闭包决定可见性',
                src.line_text(header_line).strip())
        # struct 头中的 `, pub` 已被整段替换，不再交给通用 pub 扫描。
        for t in header_tokens:
            if t.text == ',':
                self.handled_pub_offsets.add(t.start)

        if field_lines:
            # 旧字段行可以是 `a: int, b: int` 或带 `, pub,` 尾标签；重建为
            # 每行一个 `IDENT : Type` 的 Layout 成员。
            for line, rebuilt in field_rebuild.items():
                line_start = src.line_start(line)
                line_end = src.line_end(line)
                if rebuilt != self.text[line_start:line_end]:
                    self.add_edit(line_start, line_end, rebuilt,
                                  'struct_decl_to_type_alias', count=False)
            # 关闭定界符插在 struct 体之后、下一个同级代码行之前。
            body_end_offset = src.line_end_with_nl(max(field_lines))
            if body_end_offset >= len(self.text) and not self.text.endswith('\n'):
                self.add_insert(body_end_offset, f'\n{indent}>\n',
                                'struct_decl_to_type_alias')
            else:
                self.add_insert(body_end_offset, f'{indent}>\n',
                                'struct_decl_to_type_alias')
        else:
            # 空 struct：把已生成的 `type S = <` 改成 `type S = <>`。
            last = self.edits[-1]
            last.new = f'{indent}type {name_tok.text} = <>{header_rest}'
        self.stats['struct_decls'] = self.stats.get('struct_decls', 0) + 1

    # -- 函数头 / flow / extern ------------------------------------------
    def pass_functions(self):
        first = self.first
        for line in range(self.src.line_count()):
            idx = first.get(line)
            if idx is None:
                continue
            if not self._looks_like_function_start(idx):
                continue
            self._convert_function_header(idx, line)

    def _looks_like_function_start(self, idx):
        toks = self.sig
        j = idx
        if toks[j].text == 'pub' and j + 1 < len(toks) and toks[j + 1].text == 'fn':
            return True
        if toks[j].text == 'extern' and j + 1 < len(toks) and toks[j + 1].text == 'fn':
            return True
        return toks[j].text in ('fn', 'flow')

    def _convert_function_header(self, idx, header_line):
        src = self.src
        j = idx
        pub_prefix = False
        extern_prefix = False
        flow_decl = False
        if self.sig[j].text == 'pub' and self.sig[j + 1].text == 'fn':
            pub_prefix = True
            j += 1
        if self.sig[j].text == 'extern' and self.sig[j + 1].text == 'fn':
            extern_prefix = True
            j += 1
        if self.sig[j].text == 'flow':
            flow_decl = True
            fn_idx = j
        elif self.sig[j].text == 'fn':
            fn_idx = j
        else:
            return
        # 找参数表。
        if fn_idx + 2 >= len(self.sig):
            return
        name_idx = fn_idx + 1
        if not self._is_ident(name_idx):
            return
        open_idx = name_idx + 1
        if self.sig[open_idx].text != '(' or open_idx not in self.pair:
            return
        close_idx = self.pair[open_idx]
        # 找函数体 `:`（位于右括号之后、同一逻辑头部内）。
        body_colon = None
        k = close_idx + 1
        while k < len(self.sig):
            t = self.sig[k]
            if t.text == ':':
                body_colon = k
                break
            # 头部不应跨到另一个顶层声明。
            if t.text in ('fn', 'struct', 'enum', 'interface', 'impl', 'import', 'type'):
                break
            k += 1
        if body_colon is None:
            # 无体函数（extern 签名）没有 `:`：尾部标签在声明行末。
            tail_limit = close_idx + 1
            while tail_limit < len(self.sig) and self.sig[tail_limit].line == header_line:
                tail_limit += 1
        else:
            tail_limit = body_colon
        tag_items = []
        # 尾部 `, pub:`（也可能 `, pub` 后直接换行）。
        m = close_idx + 1
        while m < tail_limit:
            if self.sig[m].text == ',' and m + 1 < len(self.sig) and self.sig[m + 1].text == 'pub':
                tag_items.append('!pub')
                self.handled_pub_offsets.add(self.sig[m].start)
                comma_start = self.sig[m].start
                pub_end = self.sig[m + 1].end
                self.add_edit(comma_start, pub_end, '', 'fn_pub_tag',
                              expect=self.text[comma_start:pub_end])
                m += 2
                continue
            m += 1
        if pub_prefix:
            tag_items.append('!pub')
            self.record_irreversible(
                'pub_prefix_to_tag', header_line, 0,
                '旧 `pub fn` 前缀反向规范化为尾形式 `, pub:`，原拼写不可恢复',
                src.line_text(header_line).strip())
            start = self.sig[idx].start
            end = self.sig[j].start
            self.add_edit(start, end, '', 'pub_prefix_to_tag',
                          expect=self.text[start:end])
        if extern_prefix:
            tag_items.append('!extern')
            start = self.sig[idx].start
            end = self.sig[j].start
            self.add_edit(start, end, '', 'extern_to_tag',
                          expect=self.text[start:end])
        if flow_decl:
            tag_items.append('!flow')
            flow_tok = self.sig[idx]
            self.add_edit(flow_tok.start, flow_tok.end, 'fn', 'flow_to_tag',
                          expect=flow_tok.text)
        self._note_decl_range(idx, body_colon if body_colon is not None
                              else max(close_idx, tail_limit - 1))
        if tag_items:
            deduped = []
            for item in tag_items:
                if item not in deduped:
                    deduped.append(item)
            tag_items = deduped
            indent = self._indent(header_line)
            lines = ''.join(f'{indent}@[{item}]\n' for item in tag_items)
            self.add_insert(src.line_start(header_line), lines, 'function_tags')

    # -- 行首旧注解 -------------------------------------------------------
    def pass_annotations(self):
        first = self.first
        for line in range(self.src.line_count()):
            idx = first.get(line)
            if idx is None or self.sig[idx].text != '@':
                continue
            if idx + 1 < len(self.sig) and self.sig[idx + 1].text == '[':
                continue  # 已是 V6 标签组
            self._convert_annotation_line(line, idx)

    def _next_code_line(self, line):
        """跳过空行、注释行、注解行后的第一个代码行。"""
        cur = line + 1
        while cur < self.src.line_count():
            if self._line_is_blank(cur) or self._line_is_comment_only(cur):
                cur += 1
                continue
            idx = self.first.get(cur)
            if idx is not None and self.sig[idx].text == '@':
                cur += 1
                continue
            return cur
        return None

    def _is_function_line(self, line):
        if line is None:
            return False
        idx = self.first.get(line)
        if idx is None:
            return False
        return self._looks_like_function_start(idx)

    def _convert_annotation_line(self, line, at_idx):
        src = self.src
        if at_idx in self.removed_annotation_offsets:
            return
        name_idx = at_idx + 1
        if name_idx >= len(self.sig) or self.sig[name_idx].kind != 'IDENT':
            return
        name = self.sig[name_idx].text
        # 参数文本 `(...)`；没有参数时为空。
        args = ''
        end_idx = name_idx
        if name_idx + 1 < len(self.sig) and self.sig[name_idx + 1].text == '(':
            op = name_idx + 1
            if op not in self.pair:
                return
            cp = self.pair[op]
            args = self.text[self.sig[op].start:self.sig[cp].end]
            end_idx = cp
        line_end = src.line_end(line)
        old_line = self.text[self.sig[at_idx].start:line_end]
        indent = self._indent(line)
        target_line = self._next_code_line(line)
        fn_target = self._is_function_line(target_line)
        new_line = None
        rule = None
        if name == 'comptime':
            # `@comptime:` 块与 `@comptime(expr)` 是 V6 保留的内建形式。
            return
        if name in TAG_TO_LABEL and name not in DOMAIN_ANNOTATIONS:
            label, _ = TAG_TO_LABEL[name]
            if not fn_target:
                self.record_untranslatable(
                    'annotation_target', line, 0,
                    f'@{name} 不在函数声明前；V6 的 @[] 只标记函数',
                    src.line_text(line).strip())
                return
            new_line = f'@[{label}{args}]'
            rule = {'ffi': 'ffi_tag', 'hotpatch': 'hotpatch_tag',
                    'flow': 'flow_to_tag', 'unsafe': 'unsafe_tag',
                    'spec': 'spec_tag', 'pub': 'fn_pub_tag'}[name]
        elif name in DOMAIN_ANNOTATIONS:
            if name == 'preferredDomain':
                label = f'executionDomain{args}'
                region = f'@{label}'
                rule = 'execution_domain_tag' if fn_target else 'region_domain_tag'
            else:
                label = f'!executionDomain{args}'
                region = f'@!executionDomain{args}'
                rule = 'execution_domain_tag' if fn_target else 'region_domain_tag'
            new_line = f'@[{label}]' if fn_target else region
        elif name in REMOVED_SOURCE_ANNOTATIONS:
            self.removed_annotation_offsets.add(at_idx)
            self.record_untranslatable(
                'removed_source_annotation', line, 0,
                f'@ {name} 不是 V6 源码标注（§16.2）',
                src.line_text(line).strip())
            return
        else:
            # 未知 `@name`：只在它看起来是在修饰函数时登记；表达式内建不碰。
            if fn_target:
                self.record_untranslatable(
                    'unknown_function_annotation', line, 0,
                    f'未知函数注解 @{name}；无确定 V6 标签映射',
                    src.line_text(line).strip())
            return
        if new_line is None:
            return
        self.add_edit(self.sig[at_idx].start, line_end, new_line, rule,
                      expect=old_line)

    # -- 剩余 `, pub` / `pub` 前缀 ---------------------------------------
    def pass_pub_leftovers(self):
        src = self.src
        first = self.first
        # `pub enum/interface/type` 兼容前缀。
        for line in range(src.line_count()):
            idx = first.get(line)
            if idx is None or self.sig[idx].text != 'pub':
                continue
            if idx + 1 >= len(self.sig):
                continue
            nxt = self.sig[idx + 1]
            if nxt.text in ('enum', 'interface', 'type'):
                start = self.sig[idx].start
                end = nxt.start
                self.add_edit(start, end, '', 'pub_decl_dropped',
                              expect=self.text[start:end])
                self.record_irreversible(
                    'pub_decl_dropped', line, 0,
                    f'pub {nxt.text} 的可见性在 V6 中无声明位，按公开 API 闭包处理',
                    src.line_text(line).strip())
                self.handled_pub_offsets.add(start)
        # 其余 `, pub`：函数/struct 头已处理；这里处理字段、全局绑定、
        # enum/interface/type 尾标签。
        for idx, t in enumerate(self.sig):
            if t.text != ',' or idx + 1 >= len(self.sig):
                continue
            if self.sig[idx + 1].text != 'pub':
                continue
            if t.start in self.handled_pub_offsets:
                continue
            line = t.line
            line_idx = first.get(line)
            first_text = self.sig[line_idx].text if line_idx is not None else ''
            in_struct_body = any(a <= t.start < b for a, b in self.struct_ranges)
            if first_text in ('enum', 'interface', 'type'):
                rule = 'pub_decl_dropped'
                detail = f'{first_text} 声明尾标签 , pub 无 V6 对应位置'
            elif in_struct_body:
                rule = 'pub_field_dropped'
                detail = 'struct 字段 , pub 在 V6 具名关系中无对应位置'
            elif self._line_has_type_colon(line, t.start):
                # V6 §2.6 没有给全局绑定单独的公开标记位；但参考 V6 parser 接受
                # 绑定标签 `, pub`，且库可见性实现（公开 API 闭包属 M1）仍需要它。
                # Λ0 保留该标签，避免迁移后跨库常量不可见（登记为规范缺口）。
                continue
            else:
                rule = 'pub_decl_dropped'
                detail = ', pub 在 V6 中无对应位置'
            start = t.start
            end = self.sig[idx + 1].end
            self.add_edit(start, end, '', rule, expect=self.text[start:end])
            self.record_irreversible(rule, line, t.col, detail,
                                     src.line_text(line).strip())

    def _line_has_type_colon(self, line, before_offset):
        for t in self.sig:
            if t.start >= before_offset:
                break
            if t.line != line:
                continue
            if t.text == ':':
                return True
        return False

    # -- self / Self / continue ------------------------------------------
    def pass_self_continue(self):
        if self.has_self and not self.has_this_identifier:
            for t in self.sig:
                if t.text == 'self':
                    self.add_edit(t.start, t.end, 'this', 'self_receiver_to_this',
                                  expect=t.text)
                elif t.text == 'Self':
                    self.add_edit(t.start, t.end, 'this', 'self_type_to_this',
                                  expect=t.text)
        if self.has_continue:
            for t in self.sig:
                if t.text == 'continue':
                    self.add_edit(t.start, t.end, 'next', 'continue_to_next',
                                  expect=t.text)

    def pass_next_idents(self):
        """旧标识符 `next` 改名：V6 把 `next` 收紧为循环尾关键字。

        逐个标识符改名（不是正则），文件内所有出现同时改，保证定义/使用一致；
        新名在文件内不存在同名 token。若 `next` 是跨文件导出名，构建会暴露，
        此处不猜测跨文件可见性。
        """
        if self.next_new_name is None:
            return
        name = self.next_new_name
        # struct 字段行由 pass_struct_decls 整行重建（重建时用同一新名），
        # 这里跳过这些 token，避免整行编辑与 token 编辑重叠。
        idents = []
        for t in self.sig:
            if t.kind != 'IDENT' or t.text != 'next':
                continue
            inside = any(start <= t.start < end for start, end in self.struct_ranges)
            if not inside:
                idents.append(t)
        if not idents:
            return
        for t in idents:
            self.add_edit(t.start, t.end, name, 'next_ident_rename', expect=t.text)
        self.record_irreversible(
            'next_ident_rename', idents[0].line, idents[0].col,
            f'V6 关键字 next 与旧标识符冲突：本文件 {len(idents)} 处标识符 '
            f'next -> {name}（原拼写仅存于 ledger）',
            self.src.line_text(idents[0].line).strip())

    # -- 数值字面量 -------------------------------------------------------
    def pass_numbers(self):
        for t in self.sig:
            if t.kind != 'NUMBER':
                continue
            text = t.text
            rule = None
            if text[:2].lower() == '0x':
                rule = 'hex_to_decimal'
            elif text[:2].lower() == '0b':
                rule = 'binary_to_decimal'
            elif text[:2].lower() == '0o':
                rule = 'octal_to_decimal'
            if rule is None:
                continue
            try:
                value = int(text.replace('_', ''), 0)
            except ValueError:
                self.record_untranslatable(
                    'invalid_numeric_literal', t.line, t.col,
                    f'非法数值字面量 {text!r}', self.src.line_text(t.line).strip())
                continue
            new = str(value)
            self.add_edit(t.start, t.end, new, rule, expect=text)
            self.record_irreversible(
                rule, t.line, t.col,
                f'{text} -> {new}（V6 只接受十进制，基数拼写不可恢复）',
                self.src.line_text(t.line).strip())

    # -- struct 字面量 ----------------------------------------------------
    def pass_struct_literals(self):
        for idx, t in enumerate(self.sig):
            if t.text != '{' or idx not in self.pair:
                continue
            self._convert_struct_literal(idx)

    def _name_span_before(self, brace_idx):
        """`Type {` / `mod::Type {` 的类型名起止；不是则 None。"""
        j = brace_idx - 1
        if j < 0 or not self._is_ident(j):
            return None
        start = self.sig[j].start
        k = j
        while k >= 2 and self.sig[k - 1].text == '::' and self._is_ident(k - 2):
            start = self.sig[k - 2].start
            k -= 2
        return (start, self.sig[j].end)

    def _convert_struct_literal(self, brace_idx):
        name_span = self._name_span_before(brace_idx)
        if name_span is None:
            return
        close_idx = self.pair[brace_idx]
        inner = list(range(brace_idx + 1, close_idx))
        # 顶层成员：按 , 或换行分隔；先判断是不是 `field = value` 形。
        depth = 0
        top = []
        for k in inner:
            txt = self.sig[k].text
            if txt in ('(', '[', '{'):
                depth += 1
            elif txt in (')', ']', '}'):
                depth -= 1
            if depth == 0:
                top.append(k)
        has_eq = False
        field_eqs = []
        for pos, k in enumerate(top):
            if self.sig[k].text != '=':
                continue
            if k - 1 < 0 or not self._is_ident(k - 1):
                continue
            prev = self.sig[k - 1]
            # 字段名必须紧跟在 `{`/`,`/换行（顶层）之后。
            before = None
            for q in range(k - 2, brace_idx, -1):
                if q in top or self.sig[q].text in ('(', '[', '{'):
                    before = self.sig[q]
                    break
            if before is None:
                before = self.sig[brace_idx]
            if before.text in ('{', ',') or before.line != prev.line:
                has_eq = True
                field_eqs.append(k)
        empty = (brace_idx + 1 == close_idx)
        if not has_eq and not empty:
            # 可能是 V6 动态映射 `{}`/已有 `<>`，不碰。
            return
        if self._in_pattern(brace_idx):
            tt = self.sig[brace_idx]
            self.record_untranslatable(
                'struct_pattern', tt.line, tt.col,
                'struct Pattern 的构造器名会消失，不做机械改写',
                self.src.line_text(tt.line).strip())
            return
        if self._has_type_syntax_inside(top):
            tt = self.sig[brace_idx]
            self.record_untranslatable(
                'struct_literal_shape', tt.line, tt.col,
                '字面量内出现类型语法，拒绝猜测', self.src.line_text(tt.line).strip())
            return
        brace = self.sig[brace_idx]
        close = self.sig[close_idx]
        # 去掉 `Type ` / `mod::Type `。
        self.add_edit(name_span[0], brace.start, '', 'struct_literal_to_named_relation',
                      expect=self.text[name_span[0]:brace.start])
        first_inner = self.sig[brace_idx + 1] if brace_idx + 1 < close_idx else None
        last_inner = self.sig[close_idx - 1] if brace_idx + 1 < close_idx else None
        if first_inner is not None and first_inner.line == brace.line:
            self.add_edit(brace.start, first_inner.start, '<',
                          'struct_literal_to_named_relation',
                          expect=self.text[brace.start:first_inner.start], count=False)
        else:
            self.add_edit(brace.start, brace.end, '<',
                          'struct_literal_to_named_relation',
                          expect='{', count=False)
        if last_inner is not None and last_inner.line == close.line:
            self.add_edit(last_inner.end, close.end, '>',
                          'struct_literal_to_named_relation',
                          expect=self.text[last_inner.end:close.end], count=False)
        else:
            # 关闭定界符独占一行时，把它对齐到表达式起始行缩进，而不是沿用
            # 旧源码里可能更深/更浅的 `}` 缩进。
            close_line = close.line
            first_on_line = self.first.get(close_line)
            if first_on_line == close_idx:
                close_indent = self._indent(brace.line)
                self.add_edit(self.src.line_start(close_line), close.end,
                              f'{close_indent}>',
                              'struct_literal_to_named_relation',
                              expect=self.text[self.src.line_start(close_line):close.end],
                              count=False)
            else:
                self.add_edit(close.start, close.end, '>',
                              'struct_literal_to_named_relation',
                              expect='}', count=False)
        for eq_idx in field_eqs:
            eq = self.sig[eq_idx]
            name_end = self.sig[eq_idx - 1].end
            self.add_edit(name_end, eq.end, ':',
                          'struct_literal_to_named_relation',
                          expect=self.text[name_end:eq.end], count=False)
        # 多行 Layout 用换行分隔成员：去掉行尾逗号，避免把旧单行分隔符
        # 带进 V6 多行具名关系。
        if brace.line != close.line:
            for pos, k in enumerate(top):
                if self.sig[k].text != ',':
                    continue
                nxt = top[pos + 1] if pos + 1 < len(top) else None
                if nxt is None or self.sig[nxt].line > self.sig[k].line:
                    self.add_edit(self.sig[k].start, self.sig[k].end, '',
                                  'struct_literal_to_named_relation',
                                  expect=',', count=False)
        self.record_irreversible(
            'struct_literal_to_named_relation', brace.line, brace.col,
            f'{self.text[name_span[0]:name_span[1]]} {{...}} -> <...>；构造器名在 V6 结构关系中没有位置',
            self.src.line_text(brace.line).strip())
        self.stats['struct_literals'] = self.stats.get('struct_literals', 0) + 1

    def _has_type_syntax_inside(self, top):
        # old struct literal 成员值不应以 `:` 出现在顶层（那是类型/映射）。
        return any(self.sig[k].text == ':' for k in top)

    # -- 其他不可转换的旧关键字 ------------------------------------------
    def pass_auto_placeholder(self):
        """`auto` 是旧的推导占位拼写；V6 只保留 `.`（§5.4/§5.3）。"""
        for t in self.sig:
            if t.text != 'auto':
                continue
            self.add_edit(t.start, t.end, '.', 'auto_to_inferred_placeholder',
                          expect='auto')
            self.record_irreversible(
                'auto_to_inferred_placeholder', t.line, t.col,
                'auto -> .（V6 不保留 auto；. 同时是原生推导占位，拼写不可恢复）',
                self.src.line_text(t.line).strip())

    def detect_unmapped_keywords(self):
        for t in self.sig:
            if t.text == 'cast':
                self.record_untranslatable(
                    'cast_conversion', t.line, t.col,
                    'cast 需要标准库转换函数与类型信息；不做机械改写',
                    self.src.line_text(t.line).strip())

    # -- 汇总 -------------------------------------------------------------
    def run(self):
        self.detect_pattern_contexts()
        self.detect_conflicts()
        self.detect_multiline_parens()
        self.pass_match_arm_bars()
        self.pass_arrow_colon_arms()
        self.detect_removed_annotations()
        self.pass_struct_decls()
        self.pass_functions()
        self.pass_annotations()
        self.pass_pub_leftovers()
        self.pass_self_continue()
        self.pass_next_idents()
        self.pass_numbers()
        self.pass_auto_placeholder()
        self.pass_struct_literals()
        self.detect_unmapped_keywords()

        edits = list(self.edits)
        # 插入按 (offset, 注册顺序) 合并为一个插入编辑，减少同点冲突。
        grouped = {}
        order = []
        for offset, seq, text, rule in sorted(self.insertions, key=lambda x: (x[0], x[1])):
            if offset not in grouped:
                grouped[offset] = []
                order.append(offset)
            grouped[offset].append((text, rule))
        for offset in order:
            pieces = grouped[offset]
            combined = ''.join(p[0] for p in pieces)
            rule = pieces[0][1]
            edits.append(Edit(offset, offset, '', combined, rule, self._seq))
            self._seq += 1

        new_text = apply_edits(self.text, edits)
        ordered = sorted(edits, key=lambda e: (e.start, 0 if e.start == e.end else 1, e.seq))
        if self.untranslatable:
            status = 'untranslatable'
        elif self.irreversible:
            status = 'irreversible'
        else:
            status = 'clean'
        self.stats['edits'] = len(ordered)
        return MigrationResult(new_text, ordered, self.applied,
                               self.irreversible, self.untranslatable, status,
                               self.stats)


def migrate_text(text):
    return Migrator(text).run()


# ── 反向：ledger 精确还原 ────────────────────────────────────────────────────
def reverse_with_ledger(text, ledger):
    """按前向 ledger 逐字节还原（对任何规则都精确）。"""
    ordered = sorted(ledger, key=lambda e: (e['start'], 0 if e['start'] == e['end'] else 1))
    inv = []
    delta = 0
    for e in ordered:
        ns = e['start'] + delta
        new = e['new']
        ne = ns + len(new)
        if text[ns:ne] != new:
            raise MigrateError(
                f'ledger slice mismatch at {ns}: {text[ns:ne]!r} != {new!r}')
        inv.append(Edit(ns, ne, new, e['old'], 'inverse', len(inv)))
        delta += len(new) - (e['end'] - e['start'])
    return apply_edits(text, inv)


# ── 反向：纯文本规范化（只还原可逆规则） ────────────────────────────────────
@dataclass
class ReverseResult:
    text: str
    applied: dict
    ambiguous: list

    def report(self):
        return {
            'applied': dict(sorted(self.applied.items())),
            'ambiguous': [r.to_dict() for r in self.ambiguous],
        }


class ReverseMigrator:
    """把 V6 文本按可逆规则还原为旧形；不可逆规则留在 `ambiguous`。"""

    def __init__(self, text):
        self.text = text
        self.src = Source(text)
        self.tokens = tokenize(text)
        self.sig = [t for t in self.tokens if t.kind != 'COMMENT']
        self.pair = self._match_delims()
        self.edits = []
        self.applied = {}
        self.ambiguous = []
        self._seq = 0
        self.first = {}
        for idx, t in enumerate(self.sig):
            self.first.setdefault(t.line, idx)
        self.body_colons = set()
        self.type_ranges = self._collect_type_ranges()
        self.receiver_this = self._collect_receivers()

    def _match_delims(self):
        opens = {'(': ')', '[': ']', '{': '}'}
        closes = {v: k for k, v in opens.items()}
        stack = []
        pair = {}
        for idx, t in enumerate(self.sig):
            if t.text in opens:
                stack.append((t.text, idx))
            elif t.text in closes and stack and stack[-1][0] == closes[t.text]:
                _, oi = stack.pop()
                pair[oi] = idx
                pair[idx] = oi
        return pair

    def add_edit(self, start, end, new, rule, expect=None):
        old = self.text[start:end]
        if expect is not None and old != expect:
            raise MigrateError(f'reverse edit mismatch: {old!r} != {expect!r}')
        self.edits.append(Edit(start, end, old, new, rule, self._seq))
        self._seq += 1
        self.applied[rule] = self.applied.get(rule, 0) + 1

    def add_insert(self, pos, text, rule):
        self.edits.append(Edit(pos, pos, '', text, rule, self._seq))
        self._seq += 1
        self.applied[rule] = self.applied.get(rule, 0) + 1

    def _amb(self, rule, tok, detail):
        self.ambiguous.append(Record(rule, tok.line + 1, tok.col + 1, detail,
                                     self.src.line_text(tok.line).strip()))

    def _indent(self, line):
        text = self.src.line_text(line)
        return text[:len(text) - len(text.lstrip(' \t'))]

    def _collect_type_ranges(self):
        """返回 token 下标集合：位于类型位。用于 this -> Self 的位置判定。"""
        ranges = set()
        # 函数签名：参数 `:` 之后、返回 `->` 之后。
        for idx, t in enumerate(self.sig):
            if t.text != 'fn' or idx + 2 >= len(self.sig):
                continue
            name = idx + 1
            if not (self.sig[name].kind == 'IDENT' and self.sig[name + 1].text == '('):
                continue
            op = name + 1
            cp = self.pair.get(op)
            if cp is None:
                continue
            depth = 0
            in_type = False
            for k in range(op + 1, cp):
                txt = self.sig[k].text
                if txt in ('(', '[', '{'):
                    depth += 1
                elif txt in (')', ']', '}'):
                    depth -= 1
                if depth == 0 and txt == ':':
                    in_type = True
                    continue
                if depth == 0 and txt == ',':
                    in_type = False
                    continue
                if in_type:
                    ranges.add(k)
            # 返回类型
            k = cp + 1
            if k < len(self.sig) and self.sig[k].text == '->':
                k += 1
                while k < len(self.sig) and self.sig[k].text != ':':
                    ranges.add(k)
                    k += 1
            if k < len(self.sig) and self.sig[k].text == ':':
                self.body_colons.add(k)
        # 绑定标注 `name: Type`，到 `=`/`,`/行尾为止。
        for idx, t in enumerate(self.sig):
            if t.text != ':':
                continue
            if idx in self.body_colons:
                continue
            # 排除 `::`（词法器已合并）与 label 参数中的 `name: value`。
            k = idx + 1
            depth = 0
            while k < len(self.sig):
                txt = self.sig[k].text
                if txt in ('(', '[', '{'):
                    depth += 1
                elif txt in (')', ']', '}'):
                    if depth == 0:
                        break
                    depth -= 1
                if depth == 0 and txt in ('=', ',', '\n'):
                    break
                if self.sig[k].line != t.line and depth == 0:
                    break
                if self.sig[k].line != t.line:
                    break
                ranges.add(k)
                k += 1
        return ranges

    def _collect_receivers(self):
        found = set()
        for idx, t in enumerate(self.sig):
            if t.text != 'fn' or idx + 2 >= len(self.sig):
                continue
            name = idx + 1
            if not (self.sig[name].kind == 'IDENT' and self.sig[name + 1].text == '('):
                continue
            op = name + 1
            cp = self.pair.get(op)
            if cp is None:
                continue
            # 首参数 = `this` / `&this` / `&mut this`。
            k = op + 1
            if k < cp and self.sig[k].text == '&':
                k += 1
                if k < cp and self.sig[k].text == 'mut':
                    k += 1
            if k < cp and self.sig[k].text == 'this':
                nextk = k + 1
                if nextk == cp or (nextk < cp and self.sig[nextk].text == ','):
                    found.add(k)
        return found

    def _is_type_pos(self, idx):
        return idx in self.type_ranges or idx in self.receiver_this

    def reverse_this(self):
        for idx, t in enumerate(self.sig):
            if t.text != 'this':
                continue
            if idx in self.receiver_this:
                self.add_edit(t.start, t.end, 'self', 'self_receiver_to_this', expect='this')
            elif self._is_type_pos(idx):
                self.add_edit(t.start, t.end, 'Self', 'self_type_to_this', expect='this')
            else:
                prev = self.sig[idx - 1].text if idx else ''
                if prev in ('[', '<', ',', '(', '|'):
                    self._amb('this_position_ambiguous', t,
                              'this 出现在无法唯一判定值位/类型位的位置；按值位还原')
                self.add_edit(t.start, t.end, 'self', 'self_receiver_to_this', expect='this')

    def reverse_next(self):
        for idx, t in enumerate(self.sig):
            if t.text != 'next':
                continue
            prev = self.sig[idx - 1].text if idx else ''
            if self.first.get(t.line) == idx or (prev == ':' and idx > 0
                                                 and self.sig[idx - 1].line == t.line):
                self.add_edit(t.start, t.end, 'continue', 'continue_to_next', expect='next')
            else:
                self._amb('next_not_statement_start', t,
                          'next 不在语句起点；无法判定是关键字还是标识符')

    def reverse_labels(self):
        for line in range(self.src.line_count()):
            idx = self.first.get(line)
            if idx is None or self.sig[idx].text != '@':
                continue
            if idx + 1 >= len(self.sig) or self.sig[idx + 1].text != '[':
                continue
            op = idx + 1
            cp = self.pair.get(op)
            if cp is None:
                continue
            item = self.text[self.sig[op].end:self.sig[cp].start].strip()
            target_line = self._next_code_line(line)
            fn_target = self._is_function_line(target_line)
            indent = self._indent(line)
            at = self.sig[idx]
            end = self.sig[cp].end
            line_end = self.src.line_end(line)
            trailing = self.text[end:line_end]
            if trailing.strip():
                continue  # 行尾还有别的内容：不猜
            mapped = None
            rule = None
            if item == '!pub' and fn_target:
                # 删除整行，恢复尾部 `, pub`。
                self._delete_line(line)
                self._insert_pub_tail(target_line)
                rule = 'fn_pub_tag'
            elif item == '!extern' and fn_target:
                self._delete_line(line)
                tgt = self.first[target_line]
                self.add_insert(self.sig[tgt].start, 'extern ', 'extern_to_tag')
                rule = 'extern_to_tag'
            elif item == '!flow' and fn_target:
                self._delete_line(line)
                tgt = self.first[target_line]
                fn_tok = self.sig[tgt]
                if fn_tok.text == 'fn':
                    self.add_edit(fn_tok.start, fn_tok.end, 'flow', 'flow_to_tag',
                                  expect='fn')
                    rule = 'flow_to_tag'
            elif item.startswith('!ffi') and item.endswith(')'):
                args = item[len('!ffi'):]
                mapped = f'@ffi{args}'
                rule = 'ffi_tag'
            elif item == '!hotpatch':
                mapped = f'@hotpatch'
                rule = 'hotpatch_tag'
            elif item.startswith('!hotpatch') and item.endswith(')'):
                mapped = f'@hotpatch{item[len("!hotpatch"):]}'
                rule = 'hotpatch_tag'
            elif item.startswith('executionDomain') and item.endswith(')') and fn_target:
                mapped = f'@preferredDomain{item[len("executionDomain"):]}'
                rule = 'execution_domain_tag'
            elif item.startswith('!executionDomain') and item.endswith(')') and fn_target:
                mapped = f'@executionDomain{item[len("!executionDomain"):]}'
                rule = 'execution_domain_tag'
            if mapped is not None:
                self.add_edit(at.start, line_end, mapped, rule,
                              expect=self.text[at.start:line_end])
            elif rule is None:
                self._amb('unrecognized_label', at,
                          f'标签组 {item!r} 无已知旧形映射')

    def reverse_region_domains(self):
        """局部 Region 注解：`@executionDomain(x)` / `@!executionDomain(x)`。"""
        for line in range(self.src.line_count()):
            idx = self.first.get(line)
            if idx is None or self.sig[idx].text != '@':
                continue
            j = idx + 1
            bang = False
            if j < len(self.sig) and self.sig[j].text == '!':
                bang = True
                j += 1
            if j >= len(self.sig) or self.sig[j].text != 'executionDomain':
                continue
            name = j
            args = ''
            last = name
            if name + 1 < len(self.sig) and self.sig[name + 1].text == '(':
                op = name + 1
                if op not in self.pair:
                    continue
                cp = self.pair[op]
                args = self.text[self.sig[op].start:self.sig[cp].end]
                last = cp
            line_end = self.src.line_end(line)
            old = self.text[self.sig[idx].start:line_end]
            if bang:
                new = f'@executionDomain{args}'
            else:
                new = f'@preferredDomain{args}'
            self.add_edit(self.sig[idx].start, line_end, new,
                          'region_domain_tag', expect=old)

    def _delete_line(self, line):
        start = self.src.line_start(line)
        end = self.src.line_end_with_nl(line)
        self.add_edit(start, end, '', 'label_line_removed',
                      expect=self.text[start:end])

    def _insert_pub_tail(self, target_line):
        idx = self.first.get(target_line)
        if idx is None:
            return
        # 定位函数体冒号：先跳过 pub/extern 前缀，再匹配参数表。
        k = idx
        while k < len(self.sig) and self.sig[k].text in ('pub', 'extern', 'flow'):
            k += 1
        if k >= len(self.sig) or self.sig[k].text != 'fn':
            return
        name = k + 1
        if name >= len(self.sig) or self.sig[name].kind != 'IDENT':
            return
        op = name + 1
        if op >= len(self.sig) or self.sig[op].text != '(' or op not in self.pair:
            return
        k = self.pair[op] + 1
        while k < len(self.sig):
            if self.sig[k].line != target_line:
                break
            if self.sig[k].text == ':':
                self.add_insert(self.sig[k].start, ', pub', 'fn_pub_tag')
                return
            k += 1
        # 无函数体的 extern 签名：标签追加在声明行最后一个 token 之后。
        last = k - 1
        if last >= 0:
            self.add_insert(self.sig[last].end, ', pub', 'fn_pub_tag')

    def _next_code_line(self, line):
        cur = line + 1
        while cur < self.src.line_count():
            text = self.src.line_text(cur)
            if not text.strip():
                cur += 1
                continue
            idx = self.first.get(cur)
            if idx is None:
                cur += 1
                continue
            if self.sig[idx].text == '@':
                cur += 1
                continue
            return cur
        return None

    def _is_function_line(self, line):
        if line is None:
            return False
        idx = self.first.get(line)
        if idx is None:
            return False
        j = idx
        if self.sig[j].text == 'pub' and j + 1 < len(self.sig) and self.sig[j + 1].text == 'fn':
            return True
        if self.sig[j].text == 'extern' and j + 1 < len(self.sig) and self.sig[j + 1].text == 'fn':
            return True
        return self.sig[j].text in ('fn', 'flow')

    def detect_irreversible_survivors(self):
        for idx, t in enumerate(self.sig):
            if t.text == '<':
                # `<` 既可能是比较也可能是具名关系；只在 `= <` 或 `( <` 等
                # 明确表达式起始位置登记可能的具名关系字面量。
                prev = self.sig[idx - 1].text if idx else ''
                if prev in ('=', ':=', '(', ',', ':', 'return') \
                        and idx + 2 < len(self.sig) \
                        and self.sig[idx + 1].kind == 'IDENT' \
                        and self.sig[idx + 2].text == ':':
                    self._amb('named_relation_literal_irreversible', t,
                              '<...> 可能来自 struct 字面量；构造器名无法从文本恢复')
                    break
        for line in range(self.src.line_count()):
            idx = self.first.get(line)
            if idx is None or self.sig[idx].text != 'type':
                continue
            # type S = < ... > 可能来自 struct 声明；别名与 struct 文本同形。
            j = idx + 1
            if j + 2 < len(self.sig) and self.sig[j].kind == 'IDENT' \
                    and self.sig[j + 1].text == '=' and self.sig[j + 2].text == '<':
                self._amb('struct_decl_alias_irreversible', self.sig[idx],
                          'type S = <...> 与旧 struct 声明同形；需 ledger 或人工确认')
                break

    def run(self):
        self.reverse_this()
        self.reverse_next()
        self.reverse_labels()
        self.reverse_region_domains()
        self.detect_irreversible_survivors()
        if self.edits:
            self.edits.sort(key=lambda e: (e.start, e.seq))
            text = apply_edits(self.text, self.edits)
        else:
            text = self.text
        return ReverseResult(text, self.applied, self.ambiguous)


def reverse_text(text):
    return ReverseMigrator(text).run()


# ── 校验 ──────────────────────────────────────────────────────────────────────
def verify_roundtrip(original, result):
    """返回 (ok, messages)。

    1. ledger 反向逐字节相等（任何规则都适用）；
    2. clean 状态下纯文本反向逐字节相等；
    3. 不可逆规则逐处登记（有转换就必有记录）。
    """
    msgs = []
    ok = True
    try:
        restored = reverse_with_ledger(result.text, result.ledger())
    except MigrateError as exc:
        ok = False
        msgs.append(f'ledger 反向异常：{exc}')
        restored = None
    if restored is not None and restored != original:
        ok = False
        msgs.append('ledger 反向与输入不逐字节相等')
    if result.status == 'clean':
        rev = reverse_text(result.text)
        if rev.text != original:
            ok = False
            msgs.append('纯文本反向与输入不逐字节相等（clean 状态要求精确可逆）')
        if rev.ambiguous:
            ok = False
            msgs.append('clean 状态出现反向歧义登记：'
                        + ', '.join(r.rule for r in rev.ambiguous))
    # 不可逆规则：applied 中出现就必须有 irreversible 记录。
    irrev_seen = {r.rule for r in result.irreversible}
    for rule in IRREVERSIBLE_RULES:
        if result.applied.get(rule) and rule not in irrev_seen:
            ok = False
            msgs.append(f'不可逆规则 {rule} 已应用但没有登记')
    if ok:
        msgs.append(f'ledger 反向逐字节相等；status={result.status}；'
                    f'不可逆登记 {len(result.irreversible)} 处；'
                    f'不可转换登记 {len(result.untranslatable)} 处')
    return ok, msgs


# ── CLI ───────────────────────────────────────────────────────────────────────
def _read(path):
    with open(path, encoding='utf-8') as fh:
        return fh.read()


def _write(path, text):
    with open(path, 'w', encoding='utf-8', newline='') as fh:
        fh.write(text)


def cmd_migrate(args):
    text = _read(args.file)
    res = migrate_text(text)
    if args.output:
        _write(args.output, res.text)
        print(f'[PASS] 已写出 {args.output}（status={res.status}，edits={len(res.edits)}）')
    else:
        sys.stdout.write(res.text)
    if args.ledger_out:
        _write(args.ledger_out,
               json.dumps(res.ledger(), ensure_ascii=False, indent=2))
        print(f'[PASS] 已写出 ledger {args.ledger_out}（edits={len(res.edits)}）')
    if args.json:
        print(json.dumps(res.report(args.file), ensure_ascii=False, indent=2))
    if args.check:
        ok, msgs = verify_roundtrip(text, res)
        print(('[PASS] ' if ok else '[FAIL] ') + '；'.join(msgs), file=sys.stderr)
        return 0 if ok else 1
    return 0


def cmd_check(args):
    text = _read(args.file)
    res = migrate_text(text)
    ok, msgs = verify_roundtrip(text, res)
    if args.json:
        report = res.report(args.file)
        report['roundtrip'] = {'ok': ok, 'messages': msgs}
        print(json.dumps(report, ensure_ascii=False, indent=2))
    print(('[PASS] ' if ok else '[FAIL] ') + args.file + '：' + '；'.join(msgs))
    return 0 if ok else 1


def cmd_reverse(args):
    text = _read(args.file)
    if args.ledger:
        ledger = json.loads(_read(args.ledger))
        restored = reverse_with_ledger(text, ledger)
        if args.output:
            _write(args.output, restored)
            print(f'[PASS] ledger 反向已写出 {args.output}')
        else:
            sys.stdout.write(restored)
        return 0
    rev = reverse_text(text)
    if args.output:
        _write(args.output, rev.text)
        print(f'[PASS] 文本反向已写出 {args.output}（ambiguous={len(rev.ambiguous)}）')
    else:
        sys.stdout.write(rev.text)
    if args.json:
        print(json.dumps(rev.report(), ensure_ascii=False, indent=2))
    return 0


def iter_cr_files(root):
    if os.path.isfile(root):
        yield root
        return
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in
                             ('.hg', '.git', 'build', '__pycache__', 'external'))
        for name in sorted(filenames):
            if name.endswith('.cr'):
                yield os.path.join(dirpath, name)


def cmd_report(args):
    rows = []
    totals = {'files': 0, 'clean': 0, 'irreversible': 0, 'untranslatable': 0}
    rule_totals = {}
    category_totals = {}
    for path in iter_cr_files(args.path):
        try:
            text = _read(path)
            res = migrate_text(text)
        except MigrateError as exc:
            print(f'[FAIL] {path}: {exc}', file=sys.stderr)
            return 1
        totals['files'] += 1
        totals[res.status] += 1
        for k, v in res.applied.items():
            rule_totals[k] = rule_totals.get(k, 0) + v
        for rec in res.untranslatable:
            category_totals[rec.rule] = category_totals.get(rec.rule, 0) + 1
        rows.append(res.report(os.path.relpath(path, args.path if os.path.isdir(args.path) else '.')))
    out = {
        'totals': totals,
        'rules': dict(sorted(rule_totals.items())),
        'untranslatable_categories': dict(sorted(category_totals.items())),
        'files': rows,
    }
    if args.json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        print(f"扫描 {totals['files']} 档：clean={totals['clean']} "
              f"irreversible={totals['irreversible']} untranslatable={totals['untranslatable']}")
        for k, v in sorted(rule_totals.items()):
            print(f'  {k}: {v}')
        if category_totals:
            print('不可转换类别：')
            for k, v in sorted(category_totals.items()):
                print(f'  {k}: {v}')
        if args.details:
            print('逐档（非 clean）：')
            for row in rows:
                if row['status'] == 'clean':
                    continue
                cats = {}
                for rec in row['untranslatable']:
                    cats[rec['rule']] = cats.get(rec['rule'], 0) + 1
                detail = ', '.join(f'{k}×{v}' for k, v in sorted(cats.items()))
                print(f"  [{row['status']}] {row['file']}"
                      + (f"：{detail}" if detail else ''))
    return 0


def build_parser():
    p = argparse.ArgumentParser(description='V6 旧语法机械迁移工具（T0-05/M0）')
    sub = p.add_subparsers(dest='cmd', required=True)

    m = sub.add_parser('migrate', help='输出迁移后的 V6 文本')
    m.add_argument('file')
    m.add_argument('--output')
    m.add_argument('--ledger-out', help='把逐编辑 ledger 写成 JSON（供 reverse --ledger 精确还原）')
    m.add_argument('--json', action='store_true')
    m.add_argument('--check', action='store_true', help='同时做反向规范化检查')
    m.set_defaults(func=cmd_migrate)

    c = sub.add_parser('check', help='迁移 + 反向规范化检查')
    c.add_argument('file')
    c.add_argument('--json', action='store_true')
    c.set_defaults(func=cmd_check)

    r = sub.add_parser('reverse', help='反向规范化（默认纯文本；--ledger 精确）')
    r.add_argument('file')
    r.add_argument('--ledger')
    r.add_argument('--output')
    r.add_argument('--json', action='store_true')
    r.set_defaults(func=cmd_reverse)

    rep = sub.add_parser('report', help='目录/文件的迁移面试算报告')
    rep.add_argument('path')
    rep.add_argument('--json', action='store_true')
    rep.add_argument('--details', action='store_true', help='另列逐档不可转换类别')
    rep.set_defaults(func=cmd_report)
    return p


def main(argv=None):
    args = build_parser().parse_args(argv)
    return args.func(args)


if __name__ == '__main__':
    sys.exit(main())
