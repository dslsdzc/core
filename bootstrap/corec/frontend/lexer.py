from corec.syntax.tokens import (
    Token, TokenType, KEYWORDS,
    V6_KEYWORDS, V6_CONTEXTUAL_KEYWORDS, V6_LITERALS, v6_keyword_class,
)

class Lexer:
    def __init__(self, source: str, filename: str = "<unknown>", v6: bool = False):
        self.source = source
        self.filename = filename
        # v6=False 是 v4 兼容默认值（现有语料/测试/工具全部走 v4 路径）；
        # v6=True 才走 V6 词法与布局规则（`docs/developer/syntax.md` §1.1–1.6）。
        self.v6 = bool(v6)
        self.pos = 0
        self.line = 1
        self.col = 1
        self.tokens = []
        # ── v4 布局状态（施工计划 §四.1 项 3；判定出处 = T0 布局规格 §1/§2）──
        # 缩进栈：**空栈起**，由首个非空行的首个 token 建立基准 anchor（规格 §1.1 ①-1 第 3 条）
        # —— 基准层不出 INDENT/DEDENT，故它不在栈里占一层。
        self.indent_stack = []
        # 括号/花括号深度：>0 时**不参与布局**（隐式续行）。`{ }` 一并计入 ⇒
        # 结构体字面量内部不产生 layout（规格 §4.1「字面量内部不参与 layout region」）。
        self.bracket_depth = 0
        # 当前逻辑行是否已产出 token（决定换行时是否发 NEWLINE；纯空行/纯注释行不发）。
        self.line_has_token = False
        # 上一个「属于某个 token」的物理行号 —— 换行判定用（比跨行空白标志更稳）。
        self.last_tok_line = 0
        # ── v6 布局状态（与 v4 的 bracket_depth 正交）──
        # `()` 必须完整位于同一源码行（§1.6）；`[`/`{`/`<>` 不抑制 layout（v6 开 region）。
        self.paren_depth = 0
        self.paren_line = 0
        # v6 标签组 `@[...]`（§1.3.5）：每层 `[` 记录是否为标签组开启者。
        # 标签组只支持单行 ⇒ 栈中任一项为 True 时禁止跨物理行。
        self.bracket_stack_v6 = []

    def current(self) -> str:
        if self.pos < len(self.source):
            return self.source[self.pos]
        return '\0'

    def advance(self):
        ch = self.current()
        self.pos += 1
        if ch == '\n':
            self.line += 1
            self.col = 1
        else:
            self.col += 1
        return ch

    def peek(self, offset: int = 1) -> str:
        idx = self.pos + offset
        if idx < len(self.source):
            return self.source[idx]
        return '\0'

    # ── v4 布局（layout）：共享扫描器 + 发射 ──────────────────────────────
    # 实现约束（T0 布局规格 §2.3，写死）：判定 ① 的 anchor 计算与判定 ② 的
    # 行尾判定**必须共用同一个**注释/字符串感知扫描器——两处各写一份必然漂。
    # ⇒ 本类里注释/空白的跳过**只有** `_scan_blank_comment` 一个实现：
    #    `skip_whitespace_and_comments`（改写 self.pos）与 `_colon_is_line_end`
    #    （只读前瞻，不动状态）都建在它之上。
    def _scan_blank_comment(self, idx: int):
        """从 idx 起跳过空白与注释（`//` 行注释 · `/* */` 块注释，**可跨行**）。

        不识别字符串字面量 —— 字符串是 **token**，两个调用方都在「遇真字符即停」的
        语义下使用本函数，故无需（也不应）在此吞掉字符串。
        返回 `(新下标, 是否跨过至少一个物理行边界)`。**纯函数**：不读不写实例状态。
        """
        src = self.source
        n = len(src)
        saw_nl = False
        while idx < n:
            ch = src[idx]
            if ch in ' \t\r':
                idx += 1
            elif ch == '\n':
                saw_nl = True
                idx += 1
            elif ch == '/' and idx + 1 < n and src[idx + 1] == '/':
                while idx < n and src[idx] != '\n':
                    idx += 1
            elif ch == '/' and idx + 1 < n and src[idx + 1] == '*':
                idx += 2
                while idx < n and not (src[idx] == '*' and idx + 1 < n and src[idx + 1] == '/'):
                    if src[idx] == '\n':
                        saw_nl = True
                    idx += 1
                idx = min(idx + 2, n)
            else:
                break
        return idx, saw_nl

    def skip_whitespace_and_comments(self):
        target, _ = self._scan_blank_comment(self.pos)
        while self.pos < target:
            self.advance()

    def _colon_is_line_end(self) -> bool:
        """裁定 ②（词法位置决定，T0 布局规格 §2.1/§2.3）：

        `:` **是行尾的** ⟺ 该 `:` 之后、到该物理行行尾为止，**不存在任何 token**
        （空白不计 · 注释不计 ⇒ §2.3 的四格：`// note` / `/* note */` / 跨行块注释
        都判**行尾**；`x : int = 5 // note` 判**行内**）。
        调用点保证 `self.pos` 正好在 `:` 之后。
        """
        idx, saw_nl = self._scan_blank_comment(self.pos)
        if saw_nl:
            # 跨过行边界（含跨行块注释）⇒ 本物理行 `:` 之后已无余物
            return True
        # 未跨行 ⇒ 要么撞上真字符（行内），要么到了源尾（行尾）
        return idx >= len(self.source)

    def _layout_break(self):
        """越过物理行边界（且不在括号内）时，发出 NEWLINE 与 INDENT/DEDENT。

        判定出处（T0 布局规格）：§1.1 ①-1/①-2 —— 空行与只含注释的行**不产生 token**、
        不改变 anchor（故本函数只在「上一逻辑行确实产出了 token」时被调用，见 `tokenize`）；
        §1.1 ①-3 —— anchor 列 ≡ 该行**首个 token** 的列（不是注释的列，也不是行首空白宽度）；
        ①-1 第 3 条 —— **首个非空行建立 anchor**（故本层不发 INDENT，基准由首行给定，
        与 `tools/v4_layout_probe.py` 的布局模型逐条同构：栈空 ⇒ 建基）。
        """
        self.tokens.append(Token(TokenType.NEWLINE, '', self.line, self.col))
        self.line_has_token = False
        col = self.col
        top = self.indent_stack[-1]
        if col > top:
            self.indent_stack.append(col)
            self.tokens.append(Token(TokenType.INDENT, '', self.line, col))
        elif col < top:
            while len(self.indent_stack) > 1 and self.indent_stack[-1] > col:
                self.indent_stack.pop()
                self.tokens.append(Token(TokenType.DEDENT, '', self.line, col))
            if self.indent_stack[-1] != col:
                if len(self.indent_stack) == 1:
                    # 「比单元基准锚点更浅」——正是 T0 §6.1 A2 定义的那个 layout 错误
                    self.error("layout anchor %d is shallower than the unit base anchor %d"
                               % (col, self.indent_stack[-1]))
                # 不匹配任何外层列 ⇒ 响亮报错（**不得**静默对齐到最近一层——那是猜）
                self.error("inconsistent dedent: column %d matches no open indent level" % col)

    def _finish_layout(self):
        """源尾收尾：补发最后一个 NEWLINE，并弹出全部未闭合的缩进层（各发一个 DEDENT）。

        基准层（栈底 = 首行 anchor）**不发 DEDENT** —— 它没有对应的 INDENT。
        """
        if self.line_has_token:
            self.tokens.append(Token(TokenType.NEWLINE, '', self.line, self.col))
            self.line_has_token = False
        while len(self.indent_stack) > 1:
            self.indent_stack.pop()
            self.tokens.append(Token(TokenType.DEDENT, '', self.line, self.col))

    def read_string(self, quote: str) -> Token:
        start_line, start_col = self.line, self.col
        self.advance()
        s = ""
        while self.current() != quote and self.current() != '\0':
            if self.current() == '\\':
                self.advance()
                esc = self.advance()
                if esc == 'n': s += '\n'
                elif esc == 't': s += '\t'
                elif esc == 'r': s += '\r'
                elif esc == '0': s += '\0'
                elif esc == '\\': s += '\\'
                elif esc == '"': s += '"'
                elif esc == '\'': s += '\''
                elif esc == 'x':
                    h = self.advance() + self.advance()
                    s += chr(int(h, 16))
                else:
                    s += esc
            else:
                s += self.advance()
        if self.current() == '\0':
            self.error("Unterminated string literal")
        self.advance()
        tok_type = TokenType.STRING_LIT if quote == '"' else TokenType.CHAR_LIT
        return Token(tok_type, s, start_line, start_col)

    def read_number(self, first: str) -> Token:
        start_line, start_col = self.line, self.col
        n = first
        base = 10
        is_prefixed = False
        if first == '0' and self.current() in 'xXoObB':
            prefix = self.advance()
            n += prefix
            base = {'x': 16, 'X': 16, 'o': 8, 'O': 8,
                    'b': 2, 'B': 2}[prefix]
            is_prefixed = True
        is_float = False
        if is_prefixed:
            digits = '0123456789abcdefABCDEF' if base == 16 else (
                '01234567' if base == 8 else '01')
            while self.current() in digits:
                c = self.current()
                if c in digits:
                    n += self.advance()
                else:
                    break
            # 数字词法收窄（2026-09-10 语言面收窄 §2）：'_' 分隔符不支持——响亮报错，
            # 不再消费（与 self-hosted lexer 同款；修复前被静默并入词素）。
            if self.current() == '_':
                self.error("invalid character '_' in numeric literal (digit separators not supported)")
            if n[-1] in 'xXoObB' or not any(c != '_' for c in n[2:]):
                self.error("invalid integer literal")
            if self.current().isalnum() or self.current() == '_':
                self.error("invalid digit in integer literal")
        else:
            while self.current().isdigit():
                n += self.advance()
            if self.current() == '_':
                self.error("invalid character '_' in numeric literal (digit separators not supported)")
            if self.current() == '.' and self.peek().isdigit():
                is_float = True
                n += self.advance()
                while self.current().isdigit():
                    n += self.advance()
                if self.current() == '_':
                    self.error("invalid character '_' in numeric literal (digit separators not supported)")
            if self.current().isalpha():
                # 宽度后缀退役（2026-09-10 语言面收窄 §2）——与 self-hosted lexer 同款
                # 响亮报错；此前后缀被并入词素（'10f32'）→ parser int() 抛 ValueError。
                self.error("invalid suffix on numeric literal (width suffixes retired 2026-09-10)")
        n = n.replace('_', '')
        # 前缀进制（0x/0o/0b）整数字面量超形状拒绝——与 self-hosted lexer 的
        # base 校准守卫一致（P2）。层语义（int-unbounded-semantics 定稿）：
        # 语言 int = 无上限数学整数，本守卫是编码层限制错误（本编译器内部
        # 表示 = 经典 64 位机器字投影；超形状 = 该投影无表示），非语义溢出。
        # 十进制保持原样词法（Python int 任意精度 = 同语义的另一份投影实例）：
        # self-hosted 对十进制幅值边界有既有处理（-9223372036854775808），
        # 不一致处理——两编译器差异 = 各自投影形状差异，非语义分歧。
        if is_prefixed:
            val = int(n[2:], base)
            return Token(TokenType.INT_LIT, str(val), start_line, start_col)
        if is_float:
            return Token(TokenType.FLOAT_LIT, n, start_line, start_col)
        return Token(TokenType.INT_LIT, n, start_line, start_col)

    def read_ident(self, first: str) -> Token:
        start_line, start_col = self.line, self.col
        ident = first
        while self.current().isalnum() or self.current() == '_' or self.current() == '\'':
            ident += self.advance()
        if ident in KEYWORDS:
            return Token(KEYWORDS[ident], ident, start_line, start_col)
        return Token(TokenType.IDENT, ident, start_line, start_col)

    def error(self, msg: str):
        raise SyntaxError(f"{self.filename}:{self.line}:{self.col}: {msg}")

    def tokenize(self) -> list:
        if self.v6:
            return self._tokenize_v6()
        self.tokens = []
        self.indent_stack = []
        self.bracket_depth = 0
        self.line_has_token = False
        self.last_tok_line = 0
        while self.pos < len(self.source):
            self.skip_whitespace_and_comments()
            if self.pos >= len(self.source):
                break

            # 布局发射（判定出处 = T0 布局规格 §1/§2）：
            #  - 只在括号外（`()`/`[]`/`{}` 内是隐式续行，不参与 layout）；
            #  - 只在「上一逻辑行确实产出过 token」时发 NEWLINE ⇒ 纯空行与纯注释行
            #    天然成为 no-op（规格 ①-1/①-2，**不需要**另写一份「本行是否只有注释」的判定）；
            #  - anchor 列 = 本 token 的列（规格 ①-3），由 `advance()` 的既有列维护给出。
            if self.bracket_depth == 0 and self.line_has_token and self.line != self.last_tok_line:
                self._layout_break()
            self.line_has_token = True
            self.last_tok_line = self.line
            if not self.indent_stack:
                # ①-1 第 3 条：**首个非空行建立 anchor**（该行的首个 token 即基准列）。
                # 基准层不发 INDENT —— 否则顶层代码会整体被多包一层。
                self.indent_stack.append(self.col)

            ch = self.current()
            start_line, start_col = self.line, self.col

            # 单字符 token
            # 阶段 6（裁-S7，bounded）：`#` = 规约标注 sigil（`#check(...)` / `#ensure(...)`）。
            # 修复前 `#` 走末尾 `self.error("Unexpected character")`（**响亮拒收**）——
            # 而 self-hosted 侧是**静默丢弃**（`lexer.cr` Unknown 分支）⇒ 两前端分歧；
            # 现两侧同判：都产出一个 `#` token，语义面由各自的 parser 消费（**接受并跳过**）。
            # 注：`:287` 的未知字符报错**保留**——`#` 之外仍需它做最后一道响亮防线。
            single_char_map = {
                '+': TokenType.PLUS, '-': TokenType.MINUS,
                '*': TokenType.STAR, '/': TokenType.SLASH,
                '%': TokenType.PERCENT, ',': TokenType.COMMA,
                ';': TokenType.SEMI, '@': TokenType.AT,
                '#': TokenType.HASH,
                '(': TokenType.LPAREN, ')': TokenType.RPAREN,
                '[': TokenType.LBRACK, ']': TokenType.RBRACK,
                '{': TokenType.LBRACE, '}': TokenType.RBRACE,
            }

            if ch in single_char_map:
                self.advance()

                # 括号深度：`{}` 一并计入 ⇒ 结构体字面量内部不产生 layout
                # （规格 §4.1「字面量内部不参与 layout region」）
                if ch in '([{':
                    self.bracket_depth += 1
                elif ch in ')]}':
                    if self.bracket_depth > 0:
                        self.bracket_depth -= 1

                # 检查 ->
                if ch == '-' and self.current() == '>':
                    self.advance()
                    self.tokens.append(Token(TokenType.ARROW, '->', start_line, start_col))
                    continue

                self.tokens.append(Token(single_char_map[ch], ch, start_line, start_col))
                continue

            # 双字符
            if ch == '=':
                self.advance()
                if self.current() == '=':
                    self.advance()
                    self.tokens.append(Token(TokenType.EQ_EQ, '==', start_line, start_col))
                elif self.current() == '>':
                    self.advance()
                    self.tokens.append(Token(TokenType.FAT_ARROW, '=>', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.EQ, '=', start_line, start_col))
                continue

            if ch == '!':
                self.advance()
                if self.current() == '=':
                    self.advance()
                    self.tokens.append(Token(TokenType.NOT_EQ, '!=', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.BANG, '!', start_line, start_col))
                continue

            if ch == '<':
                self.advance()
                if self.current() == '=':
                    self.advance()
                    self.tokens.append(Token(TokenType.LT_EQ, '<=', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.LT, '<', start_line, start_col))
                continue

            if ch == '>':
                self.advance()
                if self.current() == '=':
                    self.advance()
                    self.tokens.append(Token(TokenType.GT_EQ, '>=', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.GT, '>', start_line, start_col))
                continue

            if ch == '&':
                self.advance()
                if self.current() == '&':
                    self.advance()
                    self.tokens.append(Token(TokenType.AND_AND, '&&', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.AMPERSAND, '&', start_line, start_col))
                continue

            if ch == '|':
                self.advance()
                if self.current() == '|':
                    self.advance()
                    self.tokens.append(Token(TokenType.PIPE_PIPE, '||', start_line, start_col))
                elif self.current() == '>':
                    self.advance()
                    self.tokens.append(Token(TokenType.PIPE_GT, '|>', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.PIPE, '|', start_line, start_col))
                continue

            if ch == ':':
                self.advance()
                if self.current() == '=':
                    self.advance()
                    self.tokens.append(Token(TokenType.COLON_EQ, ':=', start_line, start_col))
                elif self.current() == ':':
                    self.advance()
                    self.tokens.append(Token(TokenType.PATH_SEP, '::', start_line, start_col))
                elif self._colon_is_line_end():
                    # 裁定 ②：行尾 `:` = region 开启（唯一措辞见 T0 布局规格 §2.1）
                    self.tokens.append(Token(TokenType.COLON_BLOCK, ':', start_line, start_col))
                else:
                    # 行内 `:` = 类型标注 / import 别名 / 字段 / 形参分隔符
                    self.tokens.append(Token(TokenType.COLON_DECL, ':', start_line, start_col))
                continue

            if ch == '.':
                self.advance()
                if self.current() == '.':
                    self.advance()
                    if self.current() == '.':
                        self.advance()
                        self.tokens.append(Token(TokenType.DOT_DOT_DOT, '...', start_line, start_col))
                    else:
                        self.tokens.append(Token(TokenType.DOT_DOT, '..', start_line, start_col))
                else:
                    self.tokens.append(Token(TokenType.DOT, '.', start_line, start_col))
                continue

            if ch == '?':
                self.advance()
                self.tokens.append(Token(TokenType.QUESTION, '?', start_line, start_col))
                continue

            # 字符串
            if ch in ('"', '\''):
                self.tokens.append(self.read_string(ch))
                continue

            # 数字
            if ch.isdigit():
                self.tokens.append(self.read_number(self.advance()))
                continue

            # 标识符
            if ch.isalpha() or ch == '_':
                self.tokens.append(self.read_ident(self.advance()))
                continue

            self.error(f"Unexpected character: '{ch}'")

        self._finish_layout()
        self.tokens.append(Token(TokenType.EOF, '', self.line, self.col))
        return self.tokens

    # ═══════════════════════════════════════════════════════════════════════
    # v6 词法与布局（`Lexer(..., v6=True)`；判定出处 = docs/developer/syntax.md
    # §1.1–1.6）。与 v4 路径完全隔离：v4 的 `tokenize` 与 `_scan_blank_comment`
    # 等实现不读取任何 v6 状态。
    # ═══════════════════════════════════════════════════════════════════════

    def _tokenize_v6(self) -> list:
        self.tokens = []
        self.indent_stack = []
        self.line_has_token = False
        self.last_tok_line = 0
        self.paren_depth = 0
        self.paren_line = 0
        self.bracket_stack_v6 = []
        while self.pos < len(self.source):
            self._skip_ws_comments_v6()
            if self.pos >= len(self.source):
                break
            # §1.6：任何圆括号定界组必须完整位于同一源码行。
            if self.paren_depth > 0 and self.line != self.paren_line:
                self.error("parenthesized group must be written on a single line")
            # §1.3.5：函数标签组 `@[...]` 只支持单行。
            if any(self.bracket_stack_v6) and self.line != self.last_tok_line:
                self.error("function label group must be written on a single line")
            if self.line_has_token and self.line != self.last_tok_line:
                # 复用 v4 的缩进栈算法：空行/纯注释行不产生 token 且不改变 anchor。
                self._layout_break()
            self.line_has_token = True
            if not self.indent_stack:
                # 首个非空行建立基准 anchor；基准层不发 INDENT。
                self.indent_stack.append(self.col)
            start_line, start_col = self.line, self.col
            self._lex_one_v6(start_line, start_col)
            # 多行字符串（三引号）本身跨物理行，但其后的同物理行 token 仍属同一
            # 逻辑行 ⇒ 逻辑行号推进到 token 结束行，避免伪 NEWLINE。
            if self.paren_depth > 0 and self.line != self.paren_line:
                self.error("parenthesized group must be written on a single line")
            if any(self.bracket_stack_v6) and self.line != start_line:
                self.error("function label group must be written on a single line")
            self.last_tok_line = self.line
        if self.paren_depth > 0:
            self.error("unclosed parenthesis: parenthesized group must be written on a single line")
        if any(self.bracket_stack_v6):
            self.error("unclosed function label group")
        self._finish_layout()
        self.tokens.append(Token(TokenType.EOF, '', self.line, self.col))
        return self.tokens

    def _lex_one_v6(self, start_line: int, start_col: int):
        """从当前字符起发射恰好一个 v6 token（空白/注释已由调用方跳过）。"""

        def emit(tok_type, lexeme):
            self.tokens.append(Token(tok_type, lexeme, start_line, start_col))

        ch = self.current()

        # ── 最长匹配运算符（§1.5）────────────────────────────────────────
        if ch == '=':
            if self.source.startswith('==>', self.pos):
                self.advance(); self.advance(); self.advance()
                emit(TokenType.IMPLIES, '==>')
            elif self.source.startswith('==', self.pos):
                self.advance(); self.advance()
                emit(TokenType.EQ_EQ, '==')
            elif self.source.startswith('=>', self.pos):
                self.advance(); self.advance()
                emit(TokenType.FAT_ARROW, '=>')
            else:
                self.advance()
                emit(TokenType.EQ, '=')
            return

        if ch == '!':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.NOT_EQ, '!=')
            else:
                emit(TokenType.BANG, '!')
            return

        # §1.5/§1.6：`<`/`>` 各自独立（`<>` 由 parser 按上下文判为具名关系）。
        # 最长匹配 `<=` / `>=` / `>|` 优先（`>|` 与 `|>` 语义不同）。
        if ch == '<':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.LT_EQ, '<=')
            else:
                emit(TokenType.LT, '<')
            return

        if ch == '>':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.GT_EQ, '>=')
            elif self.current() == '|':
                self.advance()
                emit(TokenType.GT_PIPE, '>|')
            else:
                emit(TokenType.GT, '>')
            return

        if ch == '&':
            self.advance()
            if self.current() == '&':
                self.advance()
                emit(TokenType.AND_AND, '&&')
            else:
                emit(TokenType.AMPERSAND, '&')
            return

        if ch == '|':
            self.advance()
            if self.current() == '|':
                self.advance()
                emit(TokenType.PIPE_PIPE, '||')
            elif self.current() == '>':
                self.advance()
                emit(TokenType.PIPE_GT, '|>')
            else:
                emit(TokenType.PIPE, '|')
            return

        if ch == ':':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.COLON_EQ, ':=')
            elif self.current() == ':':
                self.advance()
                emit(TokenType.PATH_SEP, '::')
            elif self._colon_is_line_end_v6():
                emit(TokenType.COLON_BLOCK, ':')
            else:
                emit(TokenType.COLON_DECL, ':')
            return

        if ch == '.':
            if self.source.startswith('...', self.pos):
                self.advance(); self.advance(); self.advance()
                emit(TokenType.DOT_DOT_DOT, '...')
            elif self.source.startswith('..=', self.pos):
                self.advance(); self.advance(); self.advance()
                emit(TokenType.DOT_DOT_EQ, '..=')
            elif self.source.startswith('..', self.pos):
                self.advance(); self.advance()
                emit(TokenType.DOT_DOT, '..')
            elif self.peek().isdigit():
                # §1.4：`.5` 是精确小数字面量（与成员访问的 `.` 由下一字符区分）。
                self.tokens.append(self._read_number_v6())
            else:
                self.advance()
                emit(TokenType.DOT, '.')
            return

        if ch == '?':
            self.advance()
            if self.current() == '?':
                self.advance()
                emit(TokenType.QUESTION_QUESTION, '??')
            elif self.current() == '.':
                self.advance()
                emit(TokenType.QUESTION_DOT, '?.')
            else:
                emit(TokenType.QUESTION, '?')
            return

        if ch == '-':
            self.advance()
            if self.current() == '>':
                self.advance()
                emit(TokenType.ARROW, '->')
            elif self.current() == '=':
                self.advance()
                emit(TokenType.MINUS_EQ, '-=')
            else:
                emit(TokenType.MINUS, '-')
            return

        if ch == '+':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.PLUS_EQ, '+=')
            else:
                emit(TokenType.PLUS, '+')
            return

        if ch == '*':
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.STAR_EQ, '*=')
            else:
                emit(TokenType.STAR, '*')
            return

        if ch == '/':
            # 注释已在 `_skip_ws_comments_v6` 中消费；此处只剩除法/复合赋值。
            self.advance()
            if self.current() == '=':
                self.advance()
                emit(TokenType.SLASH_EQ, '/=')
            else:
                emit(TokenType.SLASH, '/')
            return

        if ch == '%':
            self.advance()
            emit(TokenType.PERCENT, '%')
            return

        if ch == '@':
            # `@[` 按 AT + LBRACK 发射（§1.3.5 允许该切分）；标签组由 parser 组装。
            self.advance()
            emit(TokenType.AT, '@')
            return

        if ch == '#':
            # 规约指令/证明战术 sigil（§1.3.5）：`#check(...)` = HASH + IDENT。
            self.advance()
            emit(TokenType.HASH, '#')
            return

        single = {
            ',': TokenType.COMMA, ';': TokenType.SEMI,
            '(': TokenType.LPAREN, ')': TokenType.RPAREN,
            '[': TokenType.LBRACK, ']': TokenType.RBRACK,
            '{': TokenType.LBRACE, '}': TokenType.RBRACE,
        }
        if ch in single:
            if ch == '(':
                if self.paren_depth == 0:
                    self.paren_line = start_line
                self.paren_depth += 1
            elif ch == ')':
                if self.paren_depth == 0:
                    self.error("unmatched ')'")
                self.paren_depth -= 1
            elif ch == '[':
                # 上一个 token 是 `@` ⇒ 本 `[` 开启标签组（与 parser 的
                # `AT` + `LBRACK` 判定一致；token 层不保留空白差异）。
                self.bracket_stack_v6.append(
                    bool(self.tokens) and self.tokens[-1].type == TokenType.AT)
            elif ch == ']':
                if self.bracket_stack_v6:
                    self.bracket_stack_v6.pop()
            self.advance()
            emit(single[ch], ch)
            return

        # ── 字符串族（§1.4）：普通 / 原始 r"..." / 三引号多行 / 原始三引号 ──
        if ch == '"':
            triple = self.source.startswith('"""', self.pos)
            self.tokens.append(self._read_string_v6(False, triple))
            return
        if ch == 'r' and self.peek() == '"':
            triple = self.source.startswith('"""', self.pos + 1)
            self.tokens.append(self._read_string_v6(True, triple))
            return

        # ── 数值字面量（§1.4：统一十进制，无 0x/0b/0o 前缀）──────────────
        if ch.isdigit():
            self.tokens.append(self._read_number_v6())
            return

        # ── 标识符与关键字两层分类（§1.2/§1.3）──────────────────────────
        if ch.isalpha() or ch == '_':
            self.tokens.append(self._read_ident_v6())
            return

        self.error(f"Unexpected character: '{ch}'")

    # ── v6 注释与空白 ─────────────────────────────────────────────────────
    def _skip_ws_comments_v6(self):
        """跳过空白与注释；块注释**可嵌套**（§1.1），未闭合 = 响亮报错。"""
        while self.pos < len(self.source):
            ch = self.current()
            if ch in ' \t\r\n':
                self.advance()
            elif ch == '/' and self.peek() == '/':
                while self.pos < len(self.source) and self.current() != '\n':
                    self.advance()
            elif ch == '/' and self.peek() == '*':
                self._consume_block_comment_v6()
            else:
                break

    def _consume_block_comment_v6(self):
        """消费一个可嵌套的块注释；未闭合时在注释起点报错（不静默吞到 EOF）。"""
        start_line, start_col = self.line, self.col
        self.advance()  # '/'
        self.advance()  # '*'
        depth = 1
        while depth > 0:
            if self.pos >= len(self.source):
                raise SyntaxError(
                    f"{self.filename}:{start_line}:{start_col}: unterminated block comment")
            if self.current() == '/' and self.peek() == '*':
                self.advance(); self.advance()
                depth += 1
            elif self.current() == '*' and self.peek() == '/':
                self.advance(); self.advance()
                depth -= 1
            else:
                self.advance()

    def _scan_blank_comment_v6(self, idx: int):
        """纯函数前瞻：从 idx 起跳过空白与**可嵌套**注释。

        与 `_skip_ws_comments_v6` 共用同一条注释规则（v4 注释要求的「唯一实现」
        原则在 v6 下延用：`:行尾` 判定与实际跳过不能各写一份）。
        返回 `(新下标, 是否跨过物理行边界)`。
        """
        src = self.source
        n = len(src)
        saw_nl = False
        while idx < n:
            ch = src[idx]
            if ch in ' \t\r':
                idx += 1
            elif ch == '\n':
                saw_nl = True
                idx += 1
            elif ch == '/' and idx + 1 < n and src[idx + 1] == '/':
                while idx < n and src[idx] != '\n':
                    idx += 1
            elif ch == '/' and idx + 1 < n and src[idx + 1] == '*':
                depth = 1
                idx += 2
                while idx < n and depth > 0:
                    if idx + 1 < n and src[idx] == '/' and src[idx + 1] == '*':
                        depth += 1
                        idx += 2
                    elif idx + 1 < n and src[idx] == '*' and src[idx + 1] == '/':
                        depth -= 1
                        idx += 2
                    else:
                        if src[idx] == '\n':
                            saw_nl = True
                        idx += 1
                if depth > 0:
                    # 未闭合块注释：视为延伸到源尾（真正的诊断由跳过路径发出）。
                    return n, True
            else:
                break
        return idx, saw_nl

    def _colon_is_line_end_v6(self) -> bool:
        """v6 裁定：`:` 之后到本物理行行尾无 token ⇒ COLON_BLOCK，否则 COLON_DECL。"""
        idx, saw_nl = self._scan_blank_comment_v6(self.pos)
        if saw_nl:
            return True
        return idx >= len(self.source)

    # ── v6 标识符与关键字 ─────────────────────────────────────────────────
    def _read_ident_v6(self) -> Token:
        start_line, start_col = self.line, self.col
        ident = ""
        while True:
            ch = self.current()
            if ch.isalnum() or ch == '_' or ch == "'":
                ident += self.advance()
            else:
                break
        if ident == '_':
            # §1.2：单独的 `_` 是通配符，不是普通标识符。
            return Token(TokenType.UNDERSCORE, ident, start_line, start_col)
        if ident in V6_KEYWORDS:
            return Token(V6_KEYWORDS[ident], ident, start_line, start_col)
        if ident in V6_LITERALS:
            return Token(V6_LITERALS[ident], ident, start_line, start_col)
        # 上下文关键字（in/and/as/this/...）也走 IDENT：不硬占全局关键字；
        # parser 用 `v6_keyword_class(lexeme)` 或语法位置判定。
        return Token(TokenType.IDENT, ident, start_line, start_col)

    # ── v6 数值字面量（§1.4）─────────────────────────────────────────────
    def _consume_digits_v6(self, what: str = "numeric literal"):
        """消费十进制数字序列；`_` 只能出现在两个数字之间（否则 fail-loud）。"""
        saw_digit = False
        while True:
            ch = self.current()
            if ch.isdigit():
                saw_digit = True
                self.advance()
            elif ch == '_':
                if not saw_digit or not self.peek().isdigit():
                    self.error(
                        f"invalid '_' separator in {what}: must be between digits")
                self.advance()
            else:
                break
        if not saw_digit:
            self.error(f"expected decimal digit in {what}")

    def _read_number_v6(self) -> Token:
        start_line, start_col = self.line, self.col
        start = self.pos
        if self.current() == '0' and self.peek() in 'xXoObB':
            self.error(
                "base-prefixed integer literals (0x/0o/0b) are not supported in v6; "
                "use decimal form")
        if self.current() == '.':
            self.advance()
            self._consume_digits_v6("fractional part")
        else:
            self._consume_digits_v6("integer literal")
            if self.current() == '.' and self.peek().isdigit():
                self.advance()
                self._consume_digits_v6("fractional part")
            elif self.current() == '.' and self.peek() != '.':
                # `1.` / `1.e3` / `1.foo`：小数点后缺数字 ⇒ 词法错误（不是
                # `<int> <dot> ...` 的静默切分；范围 `1..2` 由 `.` `.` 排除）。
                self.error("expected digit after decimal point in decimal literal")
        if self.current() in ('e', 'E'):
            self.advance()
            if self.current() in ('+', '-'):
                self.advance()
            if not self.current().isdigit():
                self.error("invalid exponent in decimal literal")
            self._consume_digits_v6("exponent")
        if self.current() == '.' and self.peek().isdigit():
            self.error("invalid numeric literal: multiple decimal points")
        if self.current().isalpha() or self.current() == '_':
            self.error("invalid suffix on numeric literal")
        lexeme = self.source[start:self.pos].replace('_', '')
        is_decimal = ('.' in lexeme) or ('e' in lexeme) or ('E' in lexeme)
        tok_type = TokenType.FLOAT_LIT if is_decimal else TokenType.INT_LIT
        return Token(tok_type, lexeme, start_line, start_col)

    # ── v6 字符串族（§1.4/§9.9）──────────────────────────────────────────
    _V6_ESCAPES = {
        'n': '\n', 't': '\t', 'r': '\r', '0': '\0',
        '\\': '\\', '"': '"', '$': '$',
    }

    def _decode_escape_v6(self) -> str:
        """解码一个普通字符串转义；未知转义 fail-loud（不静默吞字符）。"""
        self.advance()  # '\\'
        esc = self.current()
        if esc == '\0' or esc == '\n':
            self.error("unterminated escape sequence in string literal")
        self.advance()
        if esc in self._V6_ESCAPES:
            return self._V6_ESCAPES[esc]
        self.error(f"invalid escape sequence '\\{esc}' in string literal")

    def _read_string_v6(self, raw: bool, triple: bool) -> Token:
        start_line, start_col = self.line, self.col
        if raw:
            self.advance()  # 'r'
        self.advance()      # 首个引号
        if triple:
            self.advance(); self.advance()
        out = []
        out_len = 0
        has_interp = False
        interp_spans = []
        while True:
            if self.pos >= len(self.source):
                self.error("unterminated string literal")
            ch = self.current()
            if triple:
                if self.source.startswith('"""', self.pos):
                    self.advance(); self.advance(); self.advance()
                    break
            else:
                if ch == '"':
                    self.advance()
                    break
                if ch == '\n':
                    self.error(
                        "unterminated string literal (use triple quotes for multiline strings)")
            if raw:
                # 原始字符串：反斜杠、换行与 `${...}` 均按字面内容保留。
                piece = self.advance()
                out.append(piece)
                out_len += len(piece)
                continue
            if ch == '\\':
                piece = self._decode_escape_v6()
                out.append(piece)
                out_len += len(piece)
                continue
            if ch == '$' and self.peek() == '{':
                has_interp = True
                hole = self._read_interp_hole_v6(allow_newline=triple)
                interp_spans.append((out_len, out_len + len(hole)))
                out.append(hole)
                out_len += len(hole)
                continue
            piece = self.advance()
            out.append(piece)
            out_len += len(piece)
        if raw and triple:
            kind = 'raw_multiline'
        elif raw:
            kind = 'raw'
        elif triple:
            kind = 'multiline'
        else:
            kind = 'normal'
        return Token(
            TokenType.STRING_LIT, ''.join(out), start_line, start_col,
            string_kind=kind, has_interpolation=has_interp,
            interpolation_spans=tuple(interp_spans))

    def _read_interp_hole_v6(self, allow_newline: bool) -> str:
        """消费 `${ ... }` 插值洞并返回**源文本**（含定界符）。

        洞内按普通 Core 表达式边界处理：嵌套分组、字符串字面量与注释中的
        `}` 不结束插值洞；洞为空（或只有空白）⇒ 语法错误（§9.9）。
        复杂插值表达式的语义留给 parser，本层只保证 token 边界正确。
        """
        start = self.pos
        hole_line, hole_col = self.line, self.col
        self.advance()  # '$'
        self.advance()  # '{'
        depth = 0
        # 洞内表达式仍受 §1.6 的圆括号单行规则约束（括号定界组必须同一行）。
        paren_depth = 0
        while True:
            if self.pos >= len(self.source):
                raise SyntaxError(
                    f"{self.filename}:{hole_line}:{hole_col}: unterminated string interpolation hole")
            ch = self.current()
            if ch == '}' and depth == 0:
                if paren_depth > 0:
                    self.error("unclosed parenthesis in string interpolation hole")
                self.advance()
                break
            if ch == '{':
                depth += 1
                self.advance()
            elif ch == '}':
                depth -= 1
                self.advance()
            elif ch == '(':
                paren_depth += 1
                self.advance()
            elif ch == ')':
                if paren_depth > 0:
                    paren_depth -= 1
                self.advance()
            elif ch == '"' or (ch == 'r' and self.peek() == '"'):
                self._consume_string_source_v6()
                if not allow_newline and self.line != hole_line:
                    self.error(
                        "newline inside interpolation hole of a single-line string")
            elif ch == '/' and self.peek() == '/':
                while self.pos < len(self.source) and self.current() != '\n':
                    self.advance()
            elif ch == '/' and self.peek() == '*':
                self._consume_block_comment_v6()
                if not allow_newline and self.line != hole_line:
                    self.error(
                        "newline inside interpolation hole of a single-line string")
            elif ch == '\n':
                if paren_depth > 0:
                    self.error(
                        "parenthesized group must be written on a single line")
                if not allow_newline:
                    self.error(
                        "newline inside interpolation hole of a single-line string")
                self.advance()
            else:
                self.advance()
        text = self.source[start:self.pos]
        if not text[2:-1].strip():
            self.error("empty string interpolation hole")
        return text

    def _consume_string_source_v6(self):
        """在插值洞内消费一个嵌套字符串字面量（只推进位置 + 校验边界）。"""
        raw = self.current() == 'r' and self.peek() == '"'
        triple = self.source.startswith('"""', self.pos + (1 if raw else 0))
        self._read_string_v6(raw, triple)
