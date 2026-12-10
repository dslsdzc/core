"""V6 前端 parser（bootstrap，M0 语法面）。

入口：`corec.frontend.parser.Parser(tokens, filename=..., v6=True)` 委托本模块。
默认 `v6=False` 走 `parser.py` 的 v4 递归下降实现，行为完全不变。

判定出处 = `docs/developer/syntax.md`（V6 唯一权威语法文档）：
  §1.5–1.7 运算符/布局/连续声明组；§2 文件头与导入；§3 数据关系；§4 变量声明；
  §6–§8 泛型/Enum/函数（标签组、`this`、单表达式体、过程体、extern）；
  §9 表达式与优先级；§10 条件/循环/Pattern/Guard；§11 `catch`；§12 Interface/Impl；
  §13 规约指令（M0 只接受语法并保留原文）；§14 `go`/`await`/`yield`；§15 `unsafe` Region。

M0 边界：本模块**只建 AST / 接受语法**。类型检查、关系语义、穷尽性、错误集合推导、
HDFG 与执行映射属于 M1+；本模块不为这些语义拒绝合法语法，也不伪造语义。
显式标注的 M0 降级（仅限既有 bootstrap M0 约定）：
  * `a |> f` 降为 `f(a)`（与 `tests/bootstrap/test_v6_expr.py` 的既有 M0 约定一致）；
  * `next` 产生 `ContinueStmt`（AST 复用，语义等同下一轮迭代）；
  * `base... { ... }` 产生 `RelationUpdate`，不在此阶段求值。
"""

import re

from corec.syntax.tokens import TokenType
from corec.syntax.ast import *
from corec.frontend.parser import _str_to_scaled

# v6 词法层把 `fileid` / `in` / `and` / `as` / `this` 等上下文关键字发射为 IDENT
# （§1.3.2），因此 parser 必须按上下文与词素判定。
LINE_END = (TokenType.NEWLINE, TokenType.DEDENT, TokenType.EOF)
BASE_TYPES = {
    'int', 'dex', 'bool', 'string', 'unit', 'never', 'dyn', 'none',
    # `char` 不是 §1.3.3 的公开基类型，但既有 bootstrap 语料/工具仍使用；M0 接受语法。
    'char',
}
# §8.1 的标签命名空间。未列出的标签名不凭空获得语义（fail-loud）。
KNOWN_LABELS = {
    'pub', 'extern', 'flow', 'comptime', 'lazy', 'apx', 'ffi',
    'hotpatch', 'executionDomain', 'syntax', 'spec', 'unsafe', 'builtin',
}
FORMAT_SPEC_RE = re.compile(r'^(?:[dxb]|\.\d+f|[<>^]\d+)$')


def _dex_scaled(text: str) -> int:
    """V6 精确小数字面量 → 10^6 定点值（支持十进制指数，§1.4）。

    `_str_to_scaled` 只处理普通十进制形状；V6 允许 `1e-3` / `1.25e3`，先按十进制
    展开成普通小数串，再交给同一条缩放规则（保持 bootstrap 既有舍入行为）。
    """
    if 'e' not in text and 'E' not in text:
        return _str_to_scaled(text)
    mantissa, _, exp_text = text.replace('E', 'e').partition('e')
    exp = int(exp_text)
    int_part, _, frac_part = mantissa.partition('.')
    digits = (int_part + frac_part) or '0'
    new_frac_len = len(frac_part) - exp
    if new_frac_len <= 0:
        expanded = digits + '0' * (-new_frac_len)
    else:
        if len(digits) <= new_frac_len:
            digits = '0' * (new_frac_len - len(digits) + 1) + digits
        expanded = digits[:-new_frac_len] + '.' + digits[-new_frac_len:]
    return _str_to_scaled(expanded)

# 成员/字段名可以复用关键字词素（V6 文档 §1.7 的 `<value: int, next: ExprNode?>`
# 就是 `next` 作为字段名）。关键字 token 只在名字位置按词素接收。
NAME_KEYWORD_TYPES = frozenset({
    TokenType.FN, TokenType.STRUCT, TokenType.ENUM, TokenType.INTERFACE,
    TokenType.IMPL, TokenType.TYPE, TokenType.MUT, TokenType.GO,
    TokenType.AWAIT, TokenType.FLOW, TokenType.YIELD, TokenType.IF,
    TokenType.ELSE, TokenType.MATCH, TokenType.FOR, TokenType.IN,
    TokenType.LOOP, TokenType.WHILE, TokenType.RETURN, TokenType.BREAK,
    TokenType.CONTINUE, TokenType.PUB, TokenType.MOD, TokenType.IMPORT,
    TokenType.FILEID, TokenType.CAST, TokenType.AUTO, TokenType.UNSAFE,
    TokenType.SELF, TokenType.CATCH, TokenType.FAIL, TokenType.SPEC,
    TokenType.EXTERN, TokenType.NEXT,
})

# 表达式可以跨行续写：更深的缩进行以这些二元/后缀记号开头时属于同一表达式
# （§1.6「更深缩进表示从属内容」；§9.8 的 pipeline 多行示例）。
CONT_BINARY_OPS = frozenset({
    TokenType.PIPE_GT, TokenType.GT_PIPE, TokenType.IMPLIES,
    TokenType.QUESTION_QUESTION, TokenType.PIPE_PIPE, TokenType.AND_AND,
    TokenType.EQ_EQ, TokenType.NOT_EQ, TokenType.LT, TokenType.LT_EQ,
    TokenType.GT, TokenType.GT_EQ, TokenType.PLUS, TokenType.SLASH,
    TokenType.PERCENT, TokenType.DOT_DOT, TokenType.DOT_DOT_EQ,
})
CONT_POSTFIX_OPS = frozenset({
    TokenType.DOT, TokenType.QUESTION_DOT, TokenType.LBRACK,
    TokenType.DOT_DOT_DOT,
})
# 这些记号不能作为一条新语句的开头；同层缩进的行以它们开头时仍属上一表达式。
# `LT` 例外：`<a: 1>` 可以是一条具名关系表达式语句，必须靠缩进区分。
UNAMBIGUOUS_CONT_OPS = frozenset({
    TokenType.PIPE_GT, TokenType.GT_PIPE, TokenType.IMPLIES,
    TokenType.QUESTION_QUESTION, TokenType.PIPE_PIPE, TokenType.AND_AND,
    TokenType.EQ_EQ, TokenType.NOT_EQ, TokenType.GT, TokenType.GT_EQ,
    TokenType.LT_EQ, TokenType.PLUS, TokenType.SLASH, TokenType.PERCENT,
    TokenType.DOT_DOT, TokenType.DOT_DOT_EQ,
})


class V6Parser:
    def __init__(self, tokens: list, filename: str = "<unknown>"):
        self.tokens = tokens
        self.pos = 0
        self.filename = filename
        # 关系成员值的顶层裸 `>` 是关系结束符（S1）；括号/实参/序列/映射内恢复比较。
        self._stop_gt = 0
        # 表达式跨行续写时打开的缩进层数；语句收尾时逐层消费对应 DEDENT。
        self._cont_indents = 0

    # ════════════════════════════════════════════════════════════════════
    # token / 布局基础
    # ════════════════════════════════════════════════════════════════════
    def cur(self):
        return self.tokens[self.pos]

    def peek(self, n: int = 1):
        i = self.pos + n
        if i >= len(self.tokens):
            return self.tokens[-1]
        return self.tokens[i]

    def advance(self):
        t = self.tokens[self.pos]
        self.pos += 1
        return t

    def check(self, typ) -> bool:
        return self.cur().type == typ

    def check_word(self, word: str) -> bool:
        t = self.cur()
        return t.type == TokenType.IDENT and t.lexeme == word

    def expect(self, typ):
        if self.check(typ):
            return self.advance()
        self.error(f"Expected {typ.name}, got {self.cur().type.name} '{self.cur().lexeme}'")

    def expect_word(self, word: str):
        if self.check_word(word):
            return self.advance()
        self.error(f"Expected '{word}', got '{self.cur().lexeme}'")

    def _is_name_token(self, tok) -> bool:
        return tok.type == TokenType.IDENT or tok.type in NAME_KEYWORD_TYPES

    def _expect_name(self, what: str = "name"):
        if self._is_name_token(self.cur()):
            return self.advance().lexeme
        self.error(f"expected {what}, got '{self.cur().lexeme}'")

    def error(self, msg: str):
        t = self.cur()
        raise SyntaxError(f"{t.line}:{t.col}: {msg}")

    def _prev_type(self):
        if self.pos > 0:
            return self.tokens[self.pos - 1].type
        return None

    def _at_line_end(self) -> bool:
        if self.check(TokenType.NEWLINE) or self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
            return True
        # 已在本函数内消费过行尾（例如空 region/空 match），当前 token 已经是下一行首。
        return self._prev_type() in (TokenType.NEWLINE, TokenType.DEDENT)

    def _skip_newlines(self):
        while self.check(TokenType.NEWLINE):
            self.advance()

    def _end_stmt(self):
        if not self._at_line_end():
            self.error(f"expected end of line, got '{self.cur().lexeme}'")
        if self.check(TokenType.NEWLINE):
            self.advance()
        self._close_cont_indents()

    def _close_cont_indents(self):
        """关闭表达式跨行续写打开的缩进层（§1.6）。"""
        while self._cont_indents > 0:
            self._skip_newlines()
            if self.check(TokenType.DEDENT):
                self.advance()
                self._cont_indents -= 1
            else:
                break

    def _maybe_continue_expr(self, ops=None):
        """跨行续写：`NEWLINE INDENT? <二元/后缀运算符>` 仍属同一表达式。"""
        if not self.check(TokenType.NEWLINE):
            return
        ops = CONT_BINARY_OPS if ops is None else ops
        i = self.pos + 1
        while i < len(self.tokens) and self.tokens[i].type == TokenType.NEWLINE:
            i += 1
        saw_indent = False
        if i < len(self.tokens) and self.tokens[i].type == TokenType.INDENT:
            saw_indent = True
            i += 1
            while i < len(self.tokens) and self.tokens[i].type == TokenType.NEWLINE:
                i += 1
        if i >= len(self.tokens) or self.tokens[i].type not in ops:
            return
        if not saw_indent and self._cont_indents == 0:
            if self.tokens[i].type not in UNAMBIGUOUS_CONT_OPS:
                return
        self.advance()                       # NEWLINE
        if saw_indent:
            self.advance()                   # INDENT
            self._cont_indents += 1

    def _open_layout(self) -> bool:
        """定界符之后是否进入多行 Layout region（`NEWLINE INDENT`）。"""
        if self.check(TokenType.NEWLINE):
            self.advance()
            if self.check(TokenType.INDENT):
                self.advance()
                return True
        return False

    def _check_layout_member_end(self):
        if not (self.check(TokenType.NEWLINE) or self.check(TokenType.COMMA)
                or self.check(TokenType.DEDENT) or self.check(TokenType.EOF)
                or self.check(TokenType.GT) or self.check(TokenType.RBRACK)
                or self.check(TokenType.RBRACE)):
            self.error(f"expected end of layout member, got '{self.cur().lexeme}'")

    # ════════════════════════════════════════════════════════════════════
    # 编译单元 / 文件头（§2，S12）
    # ════════════════════════════════════════════════════════════════════
    def parse_compilation_unit(self) -> CompilationUnit:
        fileid, modules, imports = self._parse_file_header()
        decls = []
        while True:
            self._skip_newlines()
            if self.check(TokenType.EOF):
                break
            if self.check(TokenType.DEDENT):
                self.error("unexpected dedent at top level")
            if (self.check(TokenType.MOD) or self.check(TokenType.IMPORT)
                    or (self.check_word('fileid') and self.peek().type == TokenType.STRING_LIT)):
                self.error("fileid/mod/import must appear in the file header before declarations")
            decls.extend(self.parse_top_level_decls())
        return CompilationUnit(modules, imports, decls, fileid)

    def _parse_file_header(self):
        fileid = None
        modules = []
        imports = []
        seen_fileid = False
        seen_mod = False
        while True:
            self._skip_newlines()
            if self.check_word('fileid') and self.peek().type == TokenType.STRING_LIT:
                if seen_fileid:
                    self.error("duplicate 'fileid' declaration")
                seen_fileid = True
                self.advance()
                tok = self.expect(TokenType.STRING_LIT)
                if not self._is_identifier(tok.lexeme):
                    self.error(f"fileid must be a valid identifier, got '{tok.lexeme}'")
                fileid = tok.lexeme
                self._end_stmt()
            elif self.check(TokenType.MOD):
                if seen_mod:
                    self.error("duplicate 'mod' declaration")
                seen_mod = True
                self.advance()
                modules.append(ModuleDecl(self._parse_path()))
                self._end_stmt()
            elif self.check(TokenType.IMPORT):
                imports.append(self._parse_import_decl())
            else:
                break
        if fileid is None:
            if self.filename not in ("<unknown>", "", None):
                base = self.filename.replace('\\', '/').rsplit('/', 1)[-1]
                if base.endswith('.cr'):
                    base = base[:-3]
                if base:
                    fileid = base
        return fileid, modules, imports

    @staticmethod
    def _is_identifier(name: str) -> bool:
        if not name:
            return False
        if not (name[0].isalpha() or name[0] == '_'):
            return False
        return all(c.isalnum() or c in "_'" for c in name)

    def _parse_path(self):
        parts = [self.expect(TokenType.IDENT).lexeme]
        while self.check(TokenType.PATH_SEP):
            self.advance()
            parts.append(self.expect(TokenType.IDENT).lexeme)
        return parts

    def _parse_import_decl(self):
        self.expect(TokenType.IMPORT)
        project = None
        if self.check(TokenType.AT):
            self.advance()
            project = self.expect(TokenType.IDENT).lexeme
        file_id = self.expect(TokenType.IDENT).lexeme
        alias = None
        if self.check(TokenType.COLON_DECL):
            self.advance()
            alias = self.expect(TokenType.IDENT).lexeme
        elif self.check(TokenType.COLON_BLOCK):
            self.error("import alias must appear on the same line as 'import'")
        self._end_stmt()
        return ImportDecl([file_id], alias, project)

    # ════════════════════════════════════════════════════════════════════
    # 顶层声明（§1.7 / §6 / §7 / §8 / §12）
    # ════════════════════════════════════════════════════════════════════
    def parse_top_level_decls(self):
        labels = self._parse_label_groups()
        if labels:
            if not self.check(TokenType.FN):
                self.error("function label groups only apply to functions")
            return [self._parse_function_decl(labels)]
        if self.check(TokenType.TYPE):
            return self._parse_type_alias_group()
        if self.check(TokenType.ENUM):
            return self._parse_enum_group()
        if self.check(TokenType.INTERFACE):
            return self._parse_interface_group()
        if self.check(TokenType.IMPL):
            return [self._parse_impl_decl()]
        if self.check(TokenType.FN) or self.check_word('flow'):
            return [self._parse_function_decl([])]
        if self.check(TokenType.AT):
            decl = self._try_parse_comptime_decl()
            if decl is not None:
                return [decl]
            self.error("only '@[...]' function label groups are valid before a declaration")
        if self._is_name_token(self.cur()) and self._looks_like_binding_decl():
            return [self._parse_binding_decl(top=True)]
        if self.check(TokenType.LPAREN) or self.check(TokenType.LT) or self.check(TokenType.LBRACE):
            decl = self._try_destructure_decl(top=True)
            if decl is not None:
                return [decl]
        self.error(f"unexpected '{self.cur().lexeme}' at top level")

    def _try_parse_comptime_decl(self):
        """顶层 `@comptime:` Region（§17.1；M0 只接受语法）。"""
        if (self.peek().type == TokenType.IDENT and self.peek().lexeme == 'comptime'
                and self.peek(2).type in (TokenType.COLON_BLOCK, TokenType.COLON_DECL)):
            self.advance()                   # '@'
            self.advance()                   # 'comptime'
            return ComptimeDecl(self._parse_process_body())
        return None

    # ── 函数标签组（§8.1）───────────────────────────────────────────────
    def _parse_label_groups(self):
        labels = []
        last_line = None
        while self.check(TokenType.AT) and self.peek().type == TokenType.LBRACK:
            group, rbr_line = self._parse_label_group()
            labels.extend(group)
            last_line = rbr_line
        if labels:
            if self.check(TokenType.EOF):
                self.error("function label group is not followed by a function")
            if self.cur().line != last_line + 1:
                self.error("function label group must be immediately followed by its function "
                           "(no blank line)")
        return labels

    def _parse_label_group(self):
        at = self.cur()
        self.advance()                       # '@'
        self.expect(TokenType.LBRACK)
        if self.cur().line != at.line:
            self.error("function label group must be written on a single line")
        items = []
        if not self.check(TokenType.RBRACK):
            while True:
                force = False
                negative = False
                if self.check(TokenType.BANG):
                    force = True
                    self.advance()
                if self.check(TokenType.MINUS):
                    negative = True
                    self.advance()
                tok = self.cur()
                if not (self._is_name_token(tok) or tok.lexeme in KNOWN_LABELS):
                    self.error(f"expected function label name, got '{tok.lexeme}'")
                if tok.lexeme not in KNOWN_LABELS:
                    self.error(f"unknown function label '{tok.lexeme}'")
                name = self.advance().lexeme
                args = []
                if self.check(TokenType.LPAREN):
                    args = self._consume_balanced_raw()
                items.append((name, force, negative, args))
                if self.check(TokenType.COMMA):
                    self.advance()
                    continue
                break
        rbr = self.expect(TokenType.RBRACK)
        if rbr.line != at.line:
            self.error("function label group must be written on a single line")
        self._end_stmt()
        return items, rbr.line

    def _consume_balanced_raw(self):
        """消费 `(` … `)`（token 级配平；字符串是独立 token ⇒ 内容里的括号安全）。

        返回括号内 token 词素列表。M0 对标签参数/规约指令参数只保留原文，不建语义。
        """
        self.expect(TokenType.LPAREN)
        args = []
        depth = 1
        while depth > 0:
            t = self.cur()
            if t.type == TokenType.EOF:
                self.error("unterminated '('")
            if t.type == TokenType.LPAREN:
                depth += 1
            elif t.type == TokenType.RPAREN:
                depth -= 1
                if depth == 0:
                    self.advance()
                    break
            args.append(t.lexeme)
            self.advance()
        return args

    def _apply_labels(self, labels):
        public = False
        flow = False
        extern = False
        force_extern = False
        builtin = False
        for (name, force, negative, _args) in labels:
            if name == 'pub':
                if negative:
                    self.error("label 'pub' does not support a negative form")
                public = True
            elif name == 'flow':
                # `[!]flow` 采用 Flow；`[-flow]`/`[!-flow]` 禁用以外的方向都在 M1 处理。
                flow = not negative
            elif name == 'extern':
                if negative:
                    self.error("label 'extern' does not support a negative form")
                extern = True
                force_extern = force
            elif name == 'unsafe':
                # §8.1：unsafe 只允许强制形式 `@[!unsafe]`。
                if negative or not force:
                    self.error("label 'unsafe' only supports the forced form '@[!unsafe]'")
            elif name == 'spec':
                # §8.1 / §13.7：spec 是裸角色标签，不支持方向/强度。
                if force or negative:
                    self.error("label 'spec' only supports the bare form '@[spec]'")
            elif name == 'builtin':
                # §8.1：builtin 只允许强制形式 `@[!builtin]`，表示函数体由 lowering 提供。
                if negative or not force:
                    self.error("label 'builtin' only supports the forced form '@[!builtin]'")
                builtin = True
        return public, flow, extern, force_extern, builtin

    # ── 函数（§8）────────────────────────────────────────────────────────
    def _parse_function_decl(self, labels):
        decl_line = self.cur().line
        flow_kw = False
        if self.check_word('flow'):
            # V6 also accepts the bare `flow name(...)` declaration form.
            self.advance()
            flow_kw = True
            if self.check(TokenType.FN):
                self.advance()
        else:
            self.expect(TokenType.FN)
        name = self.expect(TokenType.IDENT).lexeme
        if self.check(TokenType.LBRACK):
            self.error("explicit generic parameter lists are not V6 syntax")
        self.expect(TokenType.LPAREN)
        params = self._parse_params()
        self.expect(TokenType.RPAREN)
        ret = None
        if self.check(TokenType.ARROW):
            self.advance()
            ret = self.parse_type()
        specs = []
        body = None
        if self.check(TokenType.COLON_DECL):
            # 单表达式函数体（§8.2）：`fn f(x): x * x`
            self.advance()
            if self._at_line_end():
                self.error("expected a single-expression function body after ':'")
            body = self.parse_expr()
            self._end_stmt()
        elif self.check(TokenType.COLON_BLOCK):
            body = self._parse_region(allow_tail=False, specs=specs)
            self._end_stmt()
        else:
            # 无体声明（§8.1）：必须由 `@[!extern]` 强制标注。
            self._end_stmt()
        public, flow, extern, force_extern, builtin = self._apply_labels(labels)
        if body is None:
            # §8.1: a declaration without a body names what the compiler or the
            # runtime supplies. `@[!extern]` names the runtime's, `@[!builtin]` the
            # lowering's; neither has a body to write.
            if not extern and not builtin:
                self.error("a function declaration without a body requires the '@[!extern]' or '@[!builtin]' label")
            if not force_extern and not builtin:
                self.error("a body-less function requires the forced form '@[!extern]' or '@[!builtin]'")
        if flow or flow_kw:
            body = Flow(body)
        return FunctionDecl(public, name, [], params, ret if ret is not None else BaseType('infer'),
                            body, specs, labels, extern, decl_line)

    def _parse_params(self):
        params = []
        if self.check(TokenType.RPAREN):
            return params
        while True:
            params.append(self._parse_param())
            if self.check(TokenType.COMMA):
                self.advance()
                if self.check(TokenType.RPAREN):
                    break
                continue
            break
        return params

    def _parse_param(self):
        # 接收者形（§12.3）：this / &this / &mut this
        if self.check(TokenType.AMPERSAND):
            self.advance()
            mutable = False
            if self.check(TokenType.MUT):
                mutable = True
                self.advance()
            if not self.check_word('this'):
                self.error("only 'this' may be used as a reference receiver")
            self.advance()
            return Param(IdentPattern('this'), RefType(mutable, BaseType('this')))
        if self.check(TokenType.MUT):
            self.error("'mut' must follow a parameter name")
        pattern = self.parse_pattern(allow_type=False)
        typ = None
        if self.check(TokenType.COLON_DECL):
            self.advance()
            typ = self.parse_type()
        default = None
        if self.check(TokenType.EQ):
            self.advance()
            default = self.parse_expr()
        if typ is None and isinstance(pattern, IdentPattern) and pattern.name == 'this':
            typ = BaseType('this')
        return Param(pattern, typ, default)

    # ── 连续声明组（§1.7）───────────────────────────────────────────────
    def _parse_type_alias_group(self):
        decls = []
        self.expect(TokenType.TYPE)
        name = self.expect(TokenType.IDENT).lexeme
        self.expect(TokenType.EQ)
        typ = self.parse_type()
        self._end_stmt()
        decls.append(TypeAliasDecl(name, typ))
        while self.check_word('and'):
            self.advance()
            if self.check(TokenType.TYPE) or self.check(TokenType.ENUM) or self.check(TokenType.INTERFACE):
                self.error("'and' may only continue declarations of the same category")
            name = self.expect(TokenType.IDENT).lexeme
            self.expect(TokenType.EQ)
            typ = self.parse_type()
            self._end_stmt()
            decls.append(TypeAliasDecl(name, typ))
        return decls

    def _parse_enum_group(self):
        decls = []
        self.expect(TokenType.ENUM)
        name = self.expect(TokenType.IDENT).lexeme
        if self.check(TokenType.LBRACK):
            self.error("explicit generic parameter lists are not V6 syntax")
        variants = self._parse_enum_variants()
        self._end_stmt()
        decls.append(EnumDecl(False, name, [], variants))
        while self.check_word('and'):
            self.advance()
            if (self.check(TokenType.TYPE) or self.check(TokenType.ENUM)
                    or self.check(TokenType.INTERFACE) or self.check(TokenType.FN)):
                self.error("'and' may only continue declarations of the same category")
            name = self.expect(TokenType.IDENT).lexeme
            variants = self._parse_enum_variants()
            self._end_stmt()
            decls.append(EnumDecl(False, name, [], variants))
        return decls

    def _parse_enum_variants(self):
        variants = []
        if self.check(TokenType.COLON_DECL):
            self.advance()
            while True:
                if self.check(TokenType.PIPE):
                    self.advance()
                elif not variants:
                    self.error("expected an enum variant")
                else:
                    break
                variants.append(self._parse_enum_variant())
                if not self.check(TokenType.PIPE):
                    break
            self._end_stmt()
            return variants
        self.expect(TokenType.COLON_BLOCK)
        self._skip_newlines()
        if not self.check(TokenType.INDENT):
            return variants
        self.advance()
        while True:
            self._skip_newlines()
            if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                break
            if self.check(TokenType.PIPE):
                self.advance()
            variants.append(self._parse_enum_variant())
            self._end_stmt()
        self.expect(TokenType.DEDENT)
        return variants

    def _parse_enum_variant(self):
        name = self.expect(TokenType.IDENT).lexeme
        types = []
        if self.check(TokenType.LPAREN):
            self.advance()
            if not self.check(TokenType.RPAREN):
                types.append(self.parse_type())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RPAREN):
                        break
                    types.append(self.parse_type())
            self.expect(TokenType.RPAREN)
        return (name, types)

    def _parse_interface_group(self):
        decls = []
        self.expect(TokenType.INTERFACE)
        name = self.expect(TokenType.IDENT).lexeme
        if self.check(TokenType.LBRACK):
            self.error("explicit generic parameter lists are not V6 syntax")
        methods = self._parse_interface_methods()
        self._end_stmt()
        decls.append(InterfaceDecl(False, name, [], methods))
        while self.check_word('and'):
            self.advance()
            if (self.check(TokenType.TYPE) or self.check(TokenType.ENUM)
                    or self.check(TokenType.INTERFACE) or self.check(TokenType.FN)):
                self.error("'and' may only continue declarations of the same category")
            name = self.expect(TokenType.IDENT).lexeme
            methods = self._parse_interface_methods()
            self._end_stmt()
            decls.append(InterfaceDecl(False, name, [], methods))
        return decls

    def _parse_interface_methods(self):
        methods = []
        if self.check(TokenType.COLON_DECL):
            self.advance()
            methods.append(self._parse_interface_method())
            self._end_stmt()
            return methods
        self.expect(TokenType.COLON_BLOCK)
        self._skip_newlines()
        if not self.check(TokenType.INDENT):
            return methods
        self.advance()
        while True:
            self._skip_newlines()
            if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                break
            # §8.1：Interface 成员函数可带 `@[]` 标签组；M0 接受语法，契约由 M1 使用。
            self._parse_label_groups()
            if not self.check(TokenType.FN):
                self.error("expected a method signature 'fn' in interface")
            methods.append(self._parse_interface_method())
            self._end_stmt()
        self.expect(TokenType.DEDENT)
        return methods

    def _parse_interface_method(self):
        self.expect(TokenType.FN)
        name = self.expect(TokenType.IDENT).lexeme
        self.expect(TokenType.LPAREN)
        params = self._parse_params()
        self.expect(TokenType.RPAREN)
        if not self.check(TokenType.ARROW):
            self.error("interface method signatures require '-> Type'")
        self.advance()
        ret = self.parse_type()
        if self.check(TokenType.COLON_BLOCK) or self.check(TokenType.COLON_DECL):
            self.error("interface methods must not have a body")
        return (name, params, ret)

    def _parse_impl_decl(self):
        self.expect(TokenType.IMPL)
        if self.check(TokenType.LBRACK):
            self.error("explicit generic parameter lists are not V6 syntax")
        first = self._parse_path()
        trait = None
        for_type = first
        if self.check(TokenType.FOR):
            self.advance()
            trait = first
            for_type = self._parse_path()
        methods = []
        if self.check(TokenType.COLON_DECL):
            self.advance()
            methods.append(self._parse_function_decl([]))
            return ImplDecl([], trait, for_type, methods)
        self.expect(TokenType.COLON_BLOCK)
        self._skip_newlines()
        if not self.check(TokenType.INDENT):
            return ImplDecl([], trait, for_type, methods)
        self.advance()
        while True:
            self._skip_newlines()
            if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                break
            labels = self._parse_label_groups()
            if not self.check(TokenType.FN):
                self.error("expected a method declaration 'fn' in impl")
            methods.append(self._parse_function_decl(labels))
        self.expect(TokenType.DEDENT)
        return ImplDecl([], trait, for_type, methods)

    # ── 变量声明 / 解构绑定（§4，§3.6）──────────────────────────────────
    def _looks_like_binding_decl(self) -> bool:
        if not self._is_name_token(self.cur()):
            return False
        save = self.pos
        self.advance()
        while self.check(TokenType.COMMA):
            self.advance()
            if not self._is_name_token(self.cur()):
                self.pos = save
                return False
            self.advance()
        result = self.check(TokenType.COLON_EQ) or self.check(TokenType.COLON_DECL)
        self.pos = save
        return result

    def _try_destructure_decl(self, top=False):
        save = self.pos
        try:
            pattern = self.parse_pattern(allow_type=False)
        except SyntaxError:
            self.pos = save
            return None
        if not self.check(TokenType.COLON_EQ):
            self.pos = save
            return None
        self.advance()
        values = [self.parse_expr()]
        while self.check(TokenType.COMMA):
            self.advance()
            values.append(self.parse_expr())
        self._end_stmt()
        if top:
            return LetDecl([], [], None, values, pattern)
        return LetStmt([], [], None, values, pattern)

    def _parse_binding_decl(self, top=False):
        names = [self._expect_name()]
        while self.check(TokenType.COMMA):
            self.advance()
            names.append(self._expect_name())
        tags = []
        typ = None
        inferred = False
        if self.check(TokenType.COLON_EQ):
            self.advance()
            inferred = True
        else:
            self.expect(TokenType.COLON_DECL)
            if self.check(TokenType.MUT):
                self.advance()
                tags.append('mut')
            elif self.check_word('apx') and self._tag_ends_value():
                self.advance()
                tags.append('apx')
            else:
                typ = self.parse_type()
            while self.check(TokenType.COMMA):
                self.advance()
                tags.append(self._parse_decl_tag())
        values = []
        if inferred:
            if self._at_line_end():
                self.error("expected a value after ':='")
            values.append(self.parse_expr())
            while self.check(TokenType.COMMA):
                self.advance()
                values.append(self.parse_expr())
        elif self.check(TokenType.EQ):
            self.advance()
            values.append(self.parse_expr())
            while self.check(TokenType.COMMA):
                self.advance()
                values.append(self.parse_expr())
        self._end_stmt()
        if top:
            return LetDecl(names, tags, typ, values)
        return LetStmt(names, tags, typ, values)

    def _tag_ends_value(self) -> bool:
        nxt = self.peek().type
        return nxt in (TokenType.EQ, TokenType.COMMA, TokenType.NEWLINE,
                       TokenType.DEDENT, TokenType.EOF)

    def _parse_decl_tag(self):
        if self.check(TokenType.MUT):
            self.advance()
            return 'mut'
        if self.check(TokenType.IDENT) and self.cur().lexeme in ('apx', 'pub'):
            tag = self.advance().lexeme
            return tag
        self.error(f"unknown declaration tag '{self.cur().lexeme}'")

    # ════════════════════════════════════════════════════════════════════
    # 语句 / region（函数体与过程体一律无隐式尾值；§8.3）
    # ════════════════════════════════════════════════════════════════════
    def _parse_region(self, allow_tail=False, specs=None):
        self.expect(TokenType.COLON_BLOCK)
        self._skip_newlines()
        if not self.check(TokenType.INDENT):
            return Block([], None)
        self.advance()
        if specs is not None:
            while self.check(TokenType.HASH):
                specs.append(self._parse_directive())
        items = self._collect_stmt_items()
        self.expect(TokenType.DEDENT)
        return self._finish_block(items, allow_tail)

    def _collect_stmt_items(self):
        raw = []
        while True:
            self._skip_newlines()
            if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                break
            item = self._parse_stmt_item()
            self._end_stmt()
            while self.check(TokenType.CATCH):
                item = self._attach_catch(item)
                self._end_stmt()
            raw.append(item)
        return raw

    def _finish_block(self, raw, allow_tail):
        stmts = []
        tail = None
        for i, item in enumerate(raw):
            if isinstance(item, Expr):
                if allow_tail and i == len(raw) - 1:
                    tail = item
                else:
                    stmts.append(ExprStmt(item))
            else:
                stmts.append(item)
        return Block(stmts, tail)

    def _parse_stmt_item(self):
        if self.check(TokenType.RETURN):
            return self._parse_return_stmt()
        if self.check(TokenType.BREAK):
            self.advance()
            return BreakStmt()
        if (self.check(TokenType.NEXT)
                and self.peek().type in (TokenType.NEWLINE, TokenType.DEDENT, TokenType.EOF)):
            # §1.3.1：v6 用 `next`；AST 复用既有 ContinueStmt（语义等同下一轮）。
            # 后跟声明记号时 `next` 是上下文关键字被用作绑定名，交给下面的绑定声明分支。
            self.advance()
            return ContinueStmt()
        if self.check(TokenType.HASH):
            return self._parse_directive()
        if self.check(TokenType.AT) and self.peek().type == TokenType.LBRACK:
            labels = self._parse_label_groups()
            if not self.check(TokenType.FN):
                self.error("function label groups only apply to functions")
            return LocalFnDecl(self._parse_function_decl(labels))
        if self.check(TokenType.AT):
            return self._parse_at_stmt()
        if self.check(TokenType.FN) and self.peek().type == TokenType.IDENT:
            return LocalFnDecl(self._parse_function_decl([]))
        if self._is_name_token(self.cur()) and self._looks_like_binding_decl():
            return self._parse_binding_decl()
        if self.check(TokenType.LPAREN) or self.check(TokenType.LT) or self.check(TokenType.LBRACE):
            decl = self._try_destructure_decl()
            if decl is not None:
                return decl
        return self.parse_expr()

    def _parse_at_stmt(self):
        """`@comptime:` 块 / `@executionDomain(...)` 语句前导注解（§16.7 / §17.1）。"""
        if (self.peek().type == TokenType.IDENT and self.peek().lexeme == 'comptime'
                and self.peek(2).type in (TokenType.COLON_BLOCK, TokenType.COLON_DECL)):
            self.advance()                   # '@'
            self.advance()                   # 'comptime'
            return ComptimeBlock(self._parse_process_body())
        annotations = []
        while self.check(TokenType.AT) and self.peek().type != TokenType.LBRACK:
            save = self.pos
            self.advance()                   # '@'
            force = False
            if self.check(TokenType.BANG):
                force = True
                self.advance()
            if not self.check(TokenType.IDENT) or self.cur().lexeme not in (
                    'executionDomain', 'preferredDomain'):
                self.pos = save
                break
            name = self.advance().lexeme
            args = []
            if self.check(TokenType.LPAREN):
                args = self._consume_balanced_raw()
            if not self._at_line_end():
                self.pos = save
                break
            self._end_stmt()
            annotations.append((name, force, args))
        if annotations:
            self._skip_newlines()
            inner = self._parse_stmt_item()
            if isinstance(inner, Expr):
                inner = ExprStmt(inner)
            return AnnotatedStmt(annotations, inner)
        return self.parse_expr()

    def _parse_return_stmt(self):
        self.expect(TokenType.RETURN)
        if self._at_line_end():
            return ReturnStmt(None)
        # §11.1 / S10：`return Err e` 是正式错误退出形式（无括号前缀形）。
        if self.check(TokenType.IDENT) and self.cur().lexeme == 'Err':
            self.advance()
            inner = self.parse_expr()
            return ReturnStmt(EnumConstructor(['Err'], [inner]))
        return ReturnStmt(self.parse_expr())

    def _parse_directive(self):
        """`#check(...)` / `#ensure(...)` / `#invariant(...)` / 证明战术（§13）。"""
        self.expect(TokenType.HASH)
        if not self.check(TokenType.IDENT):
            self.error("expected a directive name after '#'")
        name = self.advance().lexeme
        while self.check(TokenType.DOT):
            self.advance()
            name += '.' + self.expect(TokenType.IDENT).lexeme
        args = []
        if self.check(TokenType.LPAREN):
            args = self._consume_balanced_raw()
        self._end_stmt()
        return DirectiveStmt(name, args)

    def _attach_catch(self, item):
        self.expect(TokenType.CATCH)
        arms, form = self._parse_branch_arms()
        if isinstance(item, ExprStmt):
            return ExprStmt(CatchExpr(item.expr, arms))
        if isinstance(item, Expr):
            return CatchExpr(item, arms)
        if isinstance(item, LetStmt):
            if len(item.values) != 1:
                self.error("'catch' may only follow a single-value binding")
            item.values[0] = CatchExpr(item.values[0], arms)
            return item
        return CatchStmt(item, arms)

    # ── 过程体（`:` + 单行语句 / Layout）─────────────────────────────────
    def _parse_process_body(self):
        if self.check(TokenType.COLON_BLOCK):
            return self._parse_region(allow_tail=False)
        if self.check(TokenType.COLON_DECL):
            self.advance()
            if self._at_line_end():
                self.error("expected a single-statement body after ':'")
            item = self._parse_stmt_item()
            if isinstance(item, Expr):
                item = ExprStmt(item)
            return Block([item], None)
        self.error(f"expected ':' to open a process body, got '{self.cur().lexeme}'")

    # ════════════════════════════════════════════════════════════════════
    # 表达式（§9.1 优先级；Postfix/Unary/Primary 在后）
    # ════════════════════════════════════════════════════════════════════
    def parse_expr(self):
        left = self.parse_assignment()
        self._maybe_continue_expr()
        if self.check(TokenType.DOT_DOT) or self.check(TokenType.DOT_DOT_EQ):
            inclusive = self.check(TokenType.DOT_DOT_EQ)
            self.advance()
            right = self.parse_assignment()
            return RangeExpr(left, right, inclusive)
        return left

    def parse_assignment(self):
        left = self.parse_implies()
        self._maybe_continue_expr()
        if self.check(TokenType.EQ):
            self.advance()
            return BinaryOp(left, '=', self.parse_assignment())
        for tok_type, op in ((TokenType.PLUS_EQ, '+='), (TokenType.MINUS_EQ, '-='),
                             (TokenType.STAR_EQ, '*='), (TokenType.SLASH_EQ, '/=')):
            if self.check(tok_type):
                self.advance()
                return BinaryOp(left, op, self.parse_assignment())
        return left

    def parse_implies(self):
        # §13.4：`==>` 右结合，优先级低于 `||`。
        left = self.parse_pipeline()
        self._maybe_continue_expr()
        if self.check(TokenType.IMPLIES):
            self.advance()
            return BinaryOp(left, '==>', self.parse_implies())
        return left

    def parse_pipeline(self):
        # §9.6：`|>` 左结合；M0 约定降为 `f(a)`（与既有 bootstrap M0 行为一致）。
        left = self.parse_compose()
        while True:
            self._maybe_continue_expr()
            if not self.check(TokenType.PIPE_GT):
                break
            self.advance()
            right = self.parse_compose()
            left = Call(right, [left])
        return left

    def parse_compose(self):
        # §8.14 / §9.1：`>|` 左结合，优先级高于 `|>`。
        left = self.parse_null_coalesce()
        while True:
            self._maybe_continue_expr()
            if not self.check(TokenType.GT_PIPE):
                break
            self.advance()
            right = self.parse_null_coalesce()
            left = Compose(left, right)
        return left

    def parse_null_coalesce(self):
        # §9.4：`??` 空值合并（左结合）。
        left = self.parse_logical_or()
        while True:
            self._maybe_continue_expr()
            if not self.check(TokenType.QUESTION_QUESTION):
                break
            self.advance()
            left = BinaryOp(left, '??', self.parse_logical_or())
        return left

    def parse_logical_or(self):
        left = self.parse_logical_and()
        while True:
            self._maybe_continue_expr()
            if not self.check(TokenType.PIPE_PIPE):
                break
            op = self.advance().lexeme
            left = BinaryOp(left, op, self.parse_logical_and())
        return left

    def parse_logical_and(self):
        left = self.parse_equality()
        while True:
            self._maybe_continue_expr()
            if not self.check(TokenType.AND_AND):
                break
            op = self.advance().lexeme
            left = BinaryOp(left, op, self.parse_equality())
        return left

    def parse_equality(self):
        left = self.parse_comparison()
        while True:
            self._maybe_continue_expr()
            if not (self.check(TokenType.EQ_EQ) or self.check(TokenType.NOT_EQ)):
                break
            op = self.advance().lexeme
            left = BinaryOp(left, op, self.parse_comparison())
        return left

    def parse_comparison(self):
        left = self.parse_addition()
        while True:
            self._maybe_continue_expr()
            t = self.cur().type
            if t in (TokenType.LT, TokenType.LT_EQ, TokenType.GT_EQ):
                op = self.advance().lexeme
                left = BinaryOp(left, op, self.parse_addition())
            elif t == TokenType.GT and self._stop_gt == 0:
                # S1：成员值顶层裸 `>` 结束具名关系；`>=` 是独立比较 token。
                op = self.advance().lexeme
                left = BinaryOp(left, op, self.parse_addition())
            else:
                break
        return left

    def parse_addition(self):
        left = self.parse_multiplication()
        while True:
            self._maybe_continue_expr()
            if not (self.check(TokenType.PLUS) or self.check(TokenType.MINUS)):
                break
            op = self.advance().lexeme
            left = BinaryOp(left, op, self.parse_multiplication())
        return left

    def parse_multiplication(self):
        left = self.parse_unary()
        while True:
            self._maybe_continue_expr()
            if not (self.check(TokenType.STAR) or self.check(TokenType.SLASH)
                    or self.check(TokenType.PERCENT)):
                break
            op = self.advance().lexeme
            left = BinaryOp(left, op, self.parse_unary())
        return left

    def parse_unary(self):
        if (self.check(TokenType.MINUS) or self.check(TokenType.BANG)
                or self.check(TokenType.STAR)):
            op = self.advance().lexeme
            return UnaryOp(op, self.parse_unary())
        if self.check(TokenType.AMPERSAND):
            self.advance()
            mutable = False
            if self.check(TokenType.MUT):
                mutable = True
                self.advance()
            return UnaryOp('&mut' if mutable else '&', self.parse_unary())
        return self.parse_postfix()

    # ── 后缀表达式（§9.1：调用/字段/索引/投影/更新/安全访问）─────────────
    def parse_postfix(self):
        node = self.parse_primary()
        while True:
            self._maybe_continue_expr(CONT_POSTFIX_OPS)
            if self.check(TokenType.LPAREN):
                node = Call(node, self._parse_call_args())
            elif self.check(TokenType.DOT):
                if self.peek().type == TokenType.LBRACE:
                    self.advance()                 # '.'
                    self.advance()                 # '{'
                    fields = []
                    if not self.check(TokenType.RBRACE):
                        fields.append(self._expect_name("projection field"))
                        while self.check(TokenType.COMMA):
                            self.advance()
                            if self.check(TokenType.RBRACE):
                                break
                            fields.append(self._expect_name("projection field"))
                    self.expect(TokenType.RBRACE)
                    node = Projection(node, fields)
                else:
                    self.advance()
                    node = FieldAccess(node, self._expect_name("field name"))
            elif self.check(TokenType.QUESTION_DOT):
                self.advance()
                node = SafeFieldAccess(node, self._expect_name("field name"))
            elif self.check(TokenType.QUESTION) and self.peek().type == TokenType.LBRACK:
                self.advance()                     # '?'
                self.advance()                     # '['
                saved = self._stop_gt
                self._stop_gt = 0
                try:
                    index = self.parse_expr()
                finally:
                    self._stop_gt = saved
                self.expect(TokenType.RBRACK)
                node = SafeIndex(node, index)
            elif self.check(TokenType.LBRACK):
                self.advance()
                saved = self._stop_gt
                self._stop_gt = 0
                try:
                    index = self.parse_expr()
                finally:
                    self._stop_gt = saved
                self.expect(TokenType.RBRACK)
                node = Index(node, index)
            elif self.check(TokenType.DOT_DOT_DOT) and self.peek().type == TokenType.LBRACE:
                self.advance()                     # '...'
                entries = self._parse_brace_entries()
                node = RelationUpdate(node, entries)
            else:
                break
        return node

    # ── Primary（§9.2–§9.9）─────────────────────────────────────────────
    def parse_primary(self):
        t = self.cur().type
        if t == TokenType.INT_LIT:
            return Literal(int(self.advance().lexeme), 'int')
        if t == TokenType.FLOAT_LIT:
            return Literal(_dex_scaled(self.advance().lexeme), 'dex')
        if t == TokenType.STRING_LIT:
            return self._parse_string_token(self.advance())
        if t == TokenType.TRUE:
            self.advance()
            return Literal(True, 'bool')
        if t == TokenType.FALSE:
            self.advance()
            return Literal(False, 'bool')
        if t == TokenType.NONE:
            self.advance()
            return Literal(None, 'none')
        if t == TokenType.LPAREN:
            return self._parse_paren_expr()
        if t == TokenType.LBRACK:
            return self._parse_list_literal()
        if t == TokenType.LBRACE:
            return DynamicRelationLit(self._parse_brace_entries())
        if t == TokenType.LT:
            return self._parse_relation_expr()
        if t == TokenType.FN:
            return self._parse_fn_primary()
        if t == TokenType.AT:
            return self._parse_builtin()
        if t == TokenType.DOT:
            self.advance()
            name = self.expect(TokenType.IDENT).lexeme
            args = self._parse_call_args() if self.check(TokenType.LPAREN) else []
            return RelativeEnumConstructor(name, args)
        if t == TokenType.IF:
            return self._parse_if()
        if t == TokenType.MATCH:
            return self._parse_match()
        if t == TokenType.LOOP:
            self.advance()
            return Loop(self._parse_process_body())
        if t == TokenType.WHILE:
            self.advance()
            cond = self.parse_expr()
            return While(cond, self._parse_process_body())
        if t == TokenType.FOR:
            return self._parse_for()
        if t == TokenType.GO:
            self.advance()
            return Go(self.parse_unary())
        if t == TokenType.AWAIT:
            self.advance()
            return Await(self.parse_unary())
        if t == TokenType.YIELD:
            self.advance()
            return Yield(self.parse_expr())
        if t == TokenType.UNSAFE:
            self.advance()
            return Unsafe(self._parse_region_expr())
        if t == TokenType.IDENT:
            return self._parse_ident_expr()
        # §1.3.1: keywords are contextual. In expression position a keyword lexeme that is not a construct above is a name, so
        # `next.index` inside a function that bound a local named `next` is an ordinary member access.
        if self._is_name_token(self.cur()):
            return self._parse_ident_expr()
        self.error(f"unexpected token in expression: '{self.cur().lexeme}'")

    def _parse_ident_expr(self):
        name = self._expect_name()
        path = [name]
        while self.check(TokenType.PATH_SEP):
            self.advance()
            path.append(self._expect_name())
        if self.check(TokenType.LPAREN):
            args = self._parse_call_args()
            if len(path) > 1 and path[-1][0].isupper():
                return EnumConstructor(path, args)
            if len(path) == 1 and name[0].isupper():
                return EnumConstructor(path, args)
            func = PathExpr(path) if len(path) > 1 else Ident(name)
            return Call(func, args)
        if len(path) > 1 and path[-1][0].isupper():
            return EnumConstructor(path, [])
        if len(path) > 1:
            return PathExpr(path)
        return Ident(name)

    def _parse_fn_primary(self):
        self.expect(TokenType.FN)
        if self.check(TokenType.DOT):
            self.advance()
            return FunctionRef(self.expect(TokenType.IDENT).lexeme)
        if self.check(TokenType.LPAREN):
            self.advance()
            params = self._parse_params()
            self.expect(TokenType.RPAREN)
            ret = None
            if self.check(TokenType.ARROW):
                self.advance()
                ret = self.parse_type()
            if self.check(TokenType.COLON_DECL):
                self.advance()
                body = self.parse_expr()
            elif self.check(TokenType.COLON_BLOCK):
                body = self._parse_region(allow_tail=False)
            else:
                self.error("expected ':' to open a lambda body")
            return Lambda(params, ret, body)
        self.error("'fn' in expression position must be a function reference 'fn.name' or a lambda")

    def _parse_builtin(self):
        self.expect(TokenType.AT)
        name = self.expect(TokenType.IDENT).lexeme
        args = self._parse_call_args() if self.check(TokenType.LPAREN) else []
        return Builtin(name, args)

    def _parse_call_args(self):
        self.expect(TokenType.LPAREN)
        args = []
        saved_gt = self._stop_gt
        self._stop_gt = 0
        try:
            if not self.check(TokenType.RPAREN):
                while True:
                    if (self._is_name_token(self.cur())
                            and self.peek().type == TokenType.COLON_DECL
                            and self.cur().type not in (TokenType.TRUE, TokenType.FALSE,
                                                        TokenType.NONE)):
                        label = self.advance().lexeme
                        self.advance()             # ':'
                        args.append(NamedArg(label, self.parse_expr()))
                    else:
                        args.append(self.parse_expr())
                    if self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.RPAREN):
                            break
                        continue
                    break
        finally:
            self._stop_gt = saved_gt
        self.expect(TokenType.RPAREN)
        return args

    def _parse_paren_expr(self):
        self.expect(TokenType.LPAREN)
        if self.check(TokenType.RPAREN):
            self.advance()
            return Literal(None, 'unit')
        saved = self._stop_gt
        self._stop_gt = 0
        try:
            first = self.parse_expr()
            if self.check(TokenType.COMMA):
                elements = [first]
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RPAREN):
                        break
                    elements.append(self.parse_expr())
                self.expect(TokenType.RPAREN)
                return TupleLit(elements)
        finally:
            self._stop_gt = saved
        self.expect(TokenType.RPAREN)
        return first

    def _parse_list_literal(self):
        self.expect(TokenType.LBRACK)
        layout = self._open_layout()
        elements = []
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                elements.append(self._parse_sequence_element())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.RBRACK):
                elements.append(self._parse_sequence_element())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RBRACK):
                        break
                    elements.append(self._parse_sequence_element())
        self.expect(TokenType.RBRACK)
        return ArrayLit(elements)

    def _parse_sequence_element(self):
        if self.check(TokenType.DOT_DOT_DOT):
            self.advance()
            return Spread(self.parse_expr())
        saved = self._stop_gt
        self._stop_gt = 0
        try:
            return self.parse_expr()
        finally:
            self._stop_gt = saved

    def _parse_brace_entries(self):
        """`{ ... }` 成员（动态映射 / 关系更新区域共用）。

        成员形：`name: value`（关系更新）、字面量键 `: value`（动态映射）、
        `[expr]: value`（运行时键）。`entries` = [(kind, key, value)]。
        """
        self.expect(TokenType.LBRACE)
        layout = self._open_layout()
        entries = []
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                entries.append(self._parse_brace_entry())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.RBRACE):
                entries.append(self._parse_brace_entry())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RBRACE):
                        break
                    entries.append(self._parse_brace_entry())
        self.expect(TokenType.RBRACE)
        return entries

    def _parse_brace_entry(self):
        if self.check(TokenType.DOT_DOT_DOT):
            # §3.9：构造成员前的 `...` 展开标记。
            self.advance()
            return ('spread', None, self._parse_entry_value())
        if self.check(TokenType.LBRACK):
            self.advance()
            saved = self._stop_gt
            self._stop_gt = 0
            try:
                key = self.parse_expr()
            finally:
                self._stop_gt = saved
            self.expect(TokenType.RBRACK)
            self.expect(TokenType.COLON_DECL)
            return ('computed', key, self._parse_entry_value())
        if self._is_name_token(self.cur()) and self.peek().type == TokenType.COLON_DECL:
            name = self.advance().lexeme
            self.advance()                       # ':'
            return ('named', name, self._parse_entry_value())
        key = self._parse_literal_key()
        self.expect(TokenType.COLON_DECL)
        return ('static', key, self._parse_entry_value())

    def _parse_entry_value(self):
        saved = self._stop_gt
        self._stop_gt = 0
        try:
            return self.parse_expr()
        finally:
            self._stop_gt = saved

    def _parse_literal_key(self):
        t = self.cur().type
        if t == TokenType.STRING_LIT:
            tok = self.advance()
            if tok.has_interpolation:
                self.error("mapping keys must be static literals")
            return Literal(tok.lexeme, 'string')
        if t == TokenType.INT_LIT:
            return Literal(int(self.advance().lexeme), 'int')
        if t == TokenType.FLOAT_LIT:
            return Literal(_dex_scaled(self.advance().lexeme), 'dex')
        if t == TokenType.TRUE:
            self.advance()
            return Literal(True, 'bool')
        if t == TokenType.FALSE:
            self.advance()
            return Literal(False, 'bool')
        self.error(f"expected a literal key in '{...}' relation, got '{self.cur().lexeme}'")

    def _parse_relation_expr(self):
        """具名关系值 `<name: value, ...>`（S1；顶层裸 `>` 结束，比较需括号）。"""
        self.expect(TokenType.LT)
        layout = self._open_layout()
        fields = []
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                fields.append(self._parse_relation_member())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.GT):
                fields.append(self._parse_relation_member())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.GT):
                        break
                    fields.append(self._parse_relation_member())
        self.expect(TokenType.GT)
        return NamedRelationLit(fields)

    def _parse_relation_member(self):
        if self.check(TokenType.DOT_DOT_DOT):
            # §3.9：构造成员前的 `...` 展开标记。
            self.advance()
            return ('...', Spread(self._parse_relation_value()))
        name = self._expect_name("relation member name")
        if self.check(TokenType.COLON_BLOCK):
            # 成员值是从属缩进的隐式具名关系：
            #   body:
            #       data: payload
            self.advance()
            return (name, self._parse_nested_layout_relation_body())
        if self.check(TokenType.COLON_DECL):
            self.advance()
            self._stop_gt += 1
            try:
                value = self.parse_expr()
            finally:
                self._stop_gt -= 1
            return (name, value)
        return (name, Ident(name))

    def _parse_nested_layout_relation_body(self):
        self._skip_newlines()
        if not self.check(TokenType.INDENT):
            self.error("expected an indented named relation body after ':'")
        self.advance()
        fields = []
        while True:
            self._skip_newlines()
            if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                break
            fields.append(self._parse_relation_member())
            if self.check(TokenType.COMMA):
                self.advance()
            self._check_layout_member_end()
        self.expect(TokenType.DEDENT)
        return NamedRelationLit(fields)

    def _parse_relation_value(self):
        self._stop_gt += 1
        try:
            return self.parse_expr()
        finally:
            self._stop_gt -= 1

    # ── 字符串族 / 插值（§1.4 / §9.9）───────────────────────────────────
    def _parse_string_token(self, tok):
        if not tok.has_interpolation or not tok.interpolation_spans:
            return Literal(tok.lexeme, 'string')
        lexeme = tok.lexeme
        parts = []
        last = 0
        for (start, end) in tok.interpolation_spans:
            if start < last or start + 2 > end:
                self.error("malformed string interpolation span")
            if start > last:
                parts.append(lexeme[last:start])
            hole = lexeme[start:end]
            inner = hole[2:-1]
            expr_src, format_spec = self._split_hole(inner)
            parts.append(StringHole(self._parse_hole_expr(expr_src), format_spec))
            last = end
        if last < len(lexeme):
            parts.append(lexeme[last:])
        return InterpolatedString(parts)

    @staticmethod
    def _split_hole(inner: str):
        depth = 0
        i = 0
        quote = None
        while i < len(inner):
            ch = inner[i]
            if quote is not None:
                if ch == '\\':
                    i += 2
                    continue
                if ch == quote:
                    quote = None
                i += 1
                continue
            if ch in ('"', "'"):
                quote = ch
            elif ch in '([{':
                depth += 1
            elif ch in ')]}':
                depth -= 1
            elif ch == ':':
                if i + 1 < len(inner) and inner[i + 1] == ':':
                    i += 2                    # 路径分隔符 `::` 不是格式说明符
                    continue
                if depth == 0:
                    spec = inner[i + 1:].strip()
                    if spec and not FORMAT_SPEC_RE.match(spec):
                        raise SyntaxError(f"invalid string interpolation format specifier '{spec}'")
                    return inner[:i].strip(), (spec or None)
            i += 1
        return inner.strip(), None

    def _parse_hole_expr(self, src: str):
        from corec.frontend.lexer import Lexer
        if not src:
            self.error("empty string interpolation hole")
        tokens = Lexer(src, filename=self.filename, v6=True).tokenize()
        sub = V6Parser(tokens, filename=self.filename)
        sub._skip_newlines()
        if sub.check(TokenType.EOF):
            self.error("empty string interpolation hole")
        expr = sub.parse_expr()
        sub._skip_newlines()
        if not sub.check(TokenType.EOF):
            sub.error("unexpected token in string interpolation hole")
        return expr

    # ── 控制流（§8.6 / §10）─────────────────────────────────────────────
    def _parse_if(self):
        self.expect(TokenType.IF)
        cond = self._parse_if_condition()
        if self.check(TokenType.FAT_ARROW):
            self.advance()
            then = self._parse_result_body()
            other = self._parse_else('result')
            return IfExpr(cond, then, other)
        if self.check(TokenType.COLON_BLOCK) or self.check(TokenType.COLON_DECL):
            then = self._parse_process_body()
            other = self._parse_else('process')
            return If(cond, then, other)
        self.error("expected '=>' (result form) or ':' (process form) after an if condition")

    def _parse_if_condition(self):
        # 条件绑定（§10.2）：`if Pattern := expr:`
        if (self.check(TokenType.IDENT) or self.check(TokenType.LPAREN)
                or self.check(TokenType.LT) or self.check(TokenType.LBRACE)):
            save = self.pos
            pattern = None
            try:
                pattern = self.parse_pattern(allow_type=False)
            except SyntaxError:
                self.pos = save
            else:
                if self.check(TokenType.COLON_EQ):
                    self.advance()
                    return ConditionalBinding(pattern, self.parse_expr())
                self.pos = save
        return self.parse_expr()

    def _parse_result_body(self):
        if self.check(TokenType.BREAK) and self.peek().type in (TokenType.NEWLINE, TokenType.DEDENT, TokenType.EOF):
            self.advance()
            return BreakStmt()
        if self.check(TokenType.NEXT) and self.peek().type in (TokenType.NEWLINE, TokenType.DEDENT, TokenType.EOF):
            self.advance()
            return ContinueStmt()
        if self.check(TokenType.RETURN):
            # §11.2：catch / match 结果位置允许 `return Err e` 显式退出。
            self.advance()
            if self._at_line_end():
                return ReturnExpr(None)
            if self.check(TokenType.IDENT) and self.cur().lexeme == 'Err':
                self.advance()
                return ReturnExpr(EnumConstructor(['Err'], [self.parse_expr()]))
            return ReturnExpr(self.parse_expr())
        if self.check(TokenType.NEWLINE):
            self.advance()
            if not self.check(TokenType.INDENT):
                self.error("expected a result expression after '=>'")
            self.advance()
            # `=>` + Layout 既可承载单个结果表达式，也可承载语句序列
            # （自举源里的 match/catch 臂用后者表达过程式处理）。
            items = self._collect_stmt_items()
            self.expect(TokenType.DEDENT)
            return self._finish_block(items, allow_tail=True)
        return self.parse_expr()

    def _parse_else(self, form):
        save = self.pos
        save_cont = self._cont_indents
        # 先关闭 then 分支表达式跨行续写留下的缩进，否则 `else` 会被 DEDENT 隔开。
        self._close_cont_indents()
        noise = 0
        self._skip_newlines()
        if self.check(TokenType.INDENT) and self._peek_next_significant() == TokenType.ELSE:
            self.advance()
            noise += 1
            self._skip_newlines()
        if not self.check(TokenType.ELSE):
            self.pos = save
            self._cont_indents = save_cont
            return None
        self.advance()
        if self.check(TokenType.IF):
            other = self._parse_if()
            if form == 'result' and not isinstance(other, IfExpr):
                self.error("cannot mix result-form '=>' and process-form ':' branches")
            if form == 'process' and not isinstance(other, If):
                self.error("cannot mix result-form '=>' and process-form ':' branches")
        elif form == 'result':
            if not self.check(TokenType.FAT_ARROW):
                self.error("result-form 'else' branch must use '=>'")
            self.advance()
            other = self._parse_result_body()
        else:
            if self.check(TokenType.FAT_ARROW):
                self.error("cannot mix result-form '=>' and process-form ':' branches")
            other = self._parse_process_body()
        for _ in range(noise):
            self._skip_newlines()
            self.expect(TokenType.DEDENT)
        return other

    def _peek_next_significant(self):
        i = self.pos + 1
        while i < len(self.tokens) and self.tokens[i].type == TokenType.NEWLINE:
            i += 1
        if i >= len(self.tokens):
            return TokenType.EOF
        return self.tokens[i].type

    def _parse_for(self):
        self.expect(TokenType.FOR)
        pattern = self.parse_pattern(allow_type=False)
        self.expect_word('in')
        source = self.parse_expr()
        body = self._parse_process_body()
        var = pattern.name if isinstance(pattern, IdentPattern) else ''
        return For(var, source, body, pattern if var == '' else None)

    def _parse_region_expr(self):
        """Region 作为表达式/声明右值（§4.4）：`unsafe: expr` / `unsafe:` + Layout。"""
        if self.check(TokenType.COLON_DECL):
            self.advance()
            saved = self._stop_gt
            self._stop_gt = 0
            try:
                value = self.parse_expr()
            finally:
                self._stop_gt = saved
            return Block([], value)
        if self.check(TokenType.COLON_BLOCK):
            return self._parse_region(allow_tail=True)
        self.error("expected ':' after 'unsafe'")

    # ── Match / Guard（§10.7–§10.14）────────────────────────────────────
    def _parse_match(self):
        self.expect(TokenType.MATCH)
        partial = False
        if self.check(TokenType.QUESTION):
            self.advance()
            partial = True
        expr = self.parse_expr()
        arms, form = self._parse_branch_arms()
        return Match(expr, arms, partial=partial, form=(form or 'result'))

    def _parse_branch_arms(self):
        layout = False
        if self.check(TokenType.COLON_BLOCK):
            self.advance()
            layout = True
            self._skip_newlines()
            if not self.check(TokenType.INDENT):
                return [], None
            self.advance()
        elif self.check(TokenType.COLON_DECL):
            self.advance()
        else:
            self.error(f"expected ':' to open match/catch branches, got '{self.cur().lexeme}'")
        arms = []
        form = None
        while True:
            if layout:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                if not self.check(TokenType.PIPE):
                    self.error("match/catch arms must start with '|'")
                self.advance()
            else:
                if self.check(TokenType.PIPE):
                    self.advance()
                elif not arms:
                    self.error("expected a '|' arm")
                else:
                    break
            arm, arm_form = self._parse_one_arm()
            if arm_form is None:
                arm_form = 'result'
            if form is None:
                form = arm_form
            elif form != arm_form:
                self.error("cannot mix result-form '=>' and process-form ':' branches "
                           "in one match")
            arms.append(arm)
            self._close_cont_indents()
            if not layout:
                if not self.check(TokenType.PIPE):
                    break
        if layout:
            self.expect(TokenType.DEDENT)
        self._end_stmt()
        return arms, form

    def _parse_one_arm(self):
        pattern = self.parse_pattern()
        if isinstance(pattern, GuardGroupPattern):
            return MatchArm(pattern, None, pattern.form), pattern.form
        if self.check(TokenType.FAT_ARROW):
            self.advance()
            body = self._parse_result_body()
            # `=>` 是结果关联符；Layout 形态的臂体既可为单个结果表达式，也可为
            # 语句序列。语句位置/结果位置由 desugar 依使用点判定，不在语法层
            # 改变 form（否则 `| x =>\n  stmts` 与 `| y => return v` 会误判为混用）。
            return MatchArm(pattern, body, 'result'), 'result'
        if self.check(TokenType.COLON_BLOCK) or self.check(TokenType.COLON_DECL):
            return MatchArm(pattern, self._parse_process_body(), 'process'), 'process'
        self.error("match arm requires '=>' (result form) or ':' (process form)")

    def _parse_guard_group_arms(self):
        self.expect(TokenType.MATCH)
        layout = False
        if self.check(TokenType.COLON_BLOCK):
            self.advance()
            layout = True
            self._skip_newlines()
            if not self.check(TokenType.INDENT):
                return [], None
            self.advance()
        elif self.check(TokenType.COLON_DECL):
            self.advance()
        else:
            self.error("Guard group requires 'match:' after the pattern")
        arms = []
        form = None
        while True:
            if layout:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                if not self.check(TokenType.PIPE):
                    self.error("Guard group arms must start with '|'")
                self.advance()
            else:
                if self.check(TokenType.PIPE):
                    self.advance()
                elif not arms:
                    self.error("expected a '|' Guard condition")
                else:
                    break
            cond = self.parse_expr()
            if self.check(TokenType.FAT_ARROW):
                self.advance()
                body = self._parse_result_body()
                arm_form = 'result'
            elif self.check(TokenType.COLON_BLOCK) or self.check(TokenType.COLON_DECL):
                body = self._parse_process_body()
                arm_form = 'process'
            else:
                self.error("Guard condition requires '=>' or ':'")
            if form is None:
                form = arm_form
            elif form != arm_form:
                self.error("cannot mix result-form '=>' and process-form ':' branches")
            arms.append(GuardArm(cond, body, arm_form))
            self._close_cont_indents()
            if not layout:
                if not self.check(TokenType.PIPE):
                    break
        if layout:
            self.expect(TokenType.DEDENT)
        return arms, form

    # ════════════════════════════════════════════════════════════════════
    # Pattern（§10.8–§10.12）
    # ════════════════════════════════════════════════════════════════════
    def parse_pattern(self, allow_type=True):
        pattern = self._parse_or_pattern()
        while True:
            if allow_type and self.check(TokenType.COLON_DECL):
                save = self.pos
                self.advance()
                try:
                    typ = self.parse_type()
                except SyntaxError:
                    self.pos = save
                    break
                if self._type_constraint_follows():
                    pattern = TypePattern(pattern, typ)
                    continue
                self.pos = save
                break
            if self.check_word('as'):
                self.advance()
                pattern = AliasPattern(pattern, self.expect(TokenType.IDENT).lexeme)
                continue
            if self.check(TokenType.IF):
                self.advance()
                pattern = GuardPattern(pattern, self.parse_expr())
                continue
            if self.check(TokenType.MATCH) and self.peek().type in (TokenType.COLON_BLOCK,
                                                                   TokenType.COLON_DECL):
                arms, form = self._parse_guard_group_arms()
                pattern = GuardGroupPattern(pattern, arms, form or 'result')
                continue
            break
        return pattern

    def _type_constraint_follows(self):
        t = self.cur().type
        return t in (TokenType.FAT_ARROW, TokenType.COLON_BLOCK, TokenType.COLON_DECL,
                     TokenType.IF, TokenType.MATCH, TokenType.COMMA, TokenType.NEWLINE,
                     TokenType.DEDENT, TokenType.EOF, TokenType.RPAREN, TokenType.GT,
                     TokenType.RBRACK, TokenType.RBRACE, TokenType.PIPE)

    def _parse_or_pattern(self):
        patterns = [self._parse_pattern_atom()]
        while self.check(TokenType.PIPE):
            self.advance()
            patterns.append(self._parse_pattern_atom())
        if len(patterns) == 1:
            return patterns[0]
        return OrPattern(patterns)

    def _parse_pattern_atom(self):
        t = self.cur().type
        if t == TokenType.UNDERSCORE:
            self.advance()
            return Wildcard()
        if t == TokenType.DOT_DOT:
            return self._parse_rest_pattern()
        if t == TokenType.NONE:
            self.advance()
            return NonePattern()
        if t in (TokenType.INT_LIT, TokenType.FLOAT_LIT, TokenType.STRING_LIT,
                 TokenType.TRUE, TokenType.FALSE, TokenType.MINUS):
            lit = self._parse_literal_pattern()
            if self.check(TokenType.DOT_DOT) or self.check(TokenType.DOT_DOT_EQ):
                inclusive = self.check(TokenType.DOT_DOT_EQ)
                self.advance()
                end = self._parse_literal_pattern()
                return RangePattern(lit, end, inclusive)
            return LiteralPattern(lit)
        if t == TokenType.LPAREN:
            return self._parse_tuple_pattern()
        if t == TokenType.LBRACK:
            return self._parse_list_pattern()
        if t == TokenType.LT:
            return self._parse_named_relation_pattern()
        if t == TokenType.LBRACE:
            return self._parse_mapping_pattern()
        if t == TokenType.IDENT:
            name = self.advance().lexeme
            path = [name]
            while self.check(TokenType.PATH_SEP):
                self.advance()
                path.append(self.expect(TokenType.IDENT).lexeme)
            if self.check(TokenType.LPAREN):
                self.advance()
                args = []
                if not self.check(TokenType.RPAREN):
                    args.append(self.parse_pattern())
                    while self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.RPAREN):
                            break
                        args.append(self.parse_pattern())
                self.expect(TokenType.RPAREN)
                return EnumPattern(path, args)
            if len(path) > 1 or name[0].isupper():
                return EnumPattern(path, None)
            return IdentPattern(name)
        # §1.3.1: contextual keywords are names in pattern position too (`type: type` binds the field named `type`).
        if self._is_name_token(self.cur()):
            return IdentPattern(self.advance().lexeme)
        self.error(f"unexpected token in pattern: '{self.cur().lexeme}'")

    def _parse_rest_pattern(self):
        self.expect(TokenType.DOT_DOT)
        name = None
        if self.check(TokenType.IDENT):
            name = self.advance().lexeme
        return RestPattern(name)

    def _parse_literal_pattern(self):
        negative = False
        if self.check(TokenType.MINUS):
            negative = True
            self.advance()
        t = self.cur().type
        if t == TokenType.INT_LIT:
            value = int(self.advance().lexeme)
            return Literal(-value if negative else value, 'int')
        if t == TokenType.FLOAT_LIT:
            value = _dex_scaled(self.advance().lexeme)
            return Literal(-value if negative else value, 'dex')
        if negative:
            self.error("expected a numeric literal after '-' in a pattern")
        if t == TokenType.STRING_LIT:
            tok = self.advance()
            if tok.has_interpolation:
                self.error("pattern strings must not contain interpolation")
            return Literal(tok.lexeme, 'string')
        if t == TokenType.TRUE:
            self.advance()
            return Literal(True, 'bool')
        if t == TokenType.FALSE:
            self.advance()
            return Literal(False, 'bool')
        self.error(f"expected a literal in pattern, got '{self.cur().lexeme}'")

    def _parse_tuple_pattern(self):
        self.expect(TokenType.LPAREN)
        patterns = []
        if not self.check(TokenType.RPAREN):
            patterns.append(self.parse_pattern())
            while self.check(TokenType.COMMA):
                self.advance()
                if self.check(TokenType.RPAREN):
                    break
                patterns.append(self.parse_pattern())
        self.expect(TokenType.RPAREN)
        return TuplePattern(patterns)

    def _parse_list_pattern(self):
        self.expect(TokenType.LBRACK)
        layout = self._open_layout()
        patterns = []
        rest = None
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                if self.check(TokenType.DOT_DOT):
                    rest = self._parse_rest_pattern().name
                    break
                patterns.append(self.parse_pattern())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            if layout:
                self._skip_newlines()
                if self.check(TokenType.DEDENT):
                    self.advance()
        else:
            if not self.check(TokenType.RBRACK):
                while True:
                    if self.check(TokenType.DOT_DOT):
                        rest = self._parse_rest_pattern().name
                        break
                    patterns.append(self.parse_pattern())
                    if self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.RBRACK):
                            break
                        continue
                    break
        self.expect(TokenType.RBRACK)
        return ListPattern(patterns, rest)

    def _parse_named_relation_pattern(self):
        self.expect(TokenType.LT)
        layout = self._open_layout()
        fields = []
        rest = None
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                if self.check(TokenType.DOT_DOT):
                    rest = self._parse_rest_pattern().name
                    break
                fields.append(self._parse_named_relation_pattern_member())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self._skip_newlines()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.GT):
                while True:
                    if self.check(TokenType.DOT_DOT):
                        rest = self._parse_rest_pattern().name
                        break
                    fields.append(self._parse_named_relation_pattern_member())
                    if self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.GT):
                            break
                        continue
                    break
        self.expect(TokenType.GT)
        return NamedRelationPattern(fields, rest)

    def _parse_named_relation_pattern_member(self):
        if self.check(TokenType.UNDERSCORE):
            # §3.6 的 `<name, _>` 解构忽略成员；保留通配成员供 M1 语义处理。
            self.advance()
            return ('_', Wildcard())
        name = self._expect_name("named relation member name")
        if self.check(TokenType.COLON_DECL):
            self.advance()
            return (name, self.parse_pattern())
        return (name, IdentPattern(name))

    def _parse_mapping_pattern(self):
        self.expect(TokenType.LBRACE)
        layout = self._open_layout()
        entries = []
        rest = None
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                if self.check(TokenType.DOT_DOT):
                    rest = self._parse_rest_pattern().name
                    break
                entries.append(self._parse_mapping_pattern_member())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self._skip_newlines()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.RBRACE):
                while True:
                    if self.check(TokenType.DOT_DOT):
                        rest = self._parse_rest_pattern().name
                        break
                    entries.append(self._parse_mapping_pattern_member())
                    if self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.RBRACE):
                            break
                        continue
                    break
        self.expect(TokenType.RBRACE)
        return MappingPattern(entries, rest)

    def _parse_mapping_pattern_member(self):
        key = self._parse_literal_key()
        self.expect(TokenType.COLON_DECL)
        return (key, self.parse_pattern())

    # ════════════════════════════════════════════════════════════════════
    # 类型表达式（§5.1–§5.11）
    # ════════════════════════════════════════════════════════════════════
    def parse_type(self):
        t = self.cur().type
        if t == TokenType.LT:
            typ = self._parse_named_relation_type()
        elif t == TokenType.LBRACK:
            self.advance()
            inner = self.parse_type()
            if self.check(TokenType.SEMI):
                self.advance()
                if self.check(TokenType.INT_LIT):
                    size = int(self.expect(TokenType.INT_LIT).lexeme)
                elif self.check(TokenType.IDENT):
                    name = self.expect(TokenType.IDENT).lexeme
                    size = 0
                    # `[T; CONST * N]`（§5.7 的既有语料形状；M0 不求值常量）
                    if self.check(TokenType.STAR):
                        self.advance()
                        self.expect(TokenType.INT_LIT)
                else:
                    self.error("expected an integer literal or constant name for array size")
                self.expect(TokenType.RBRACK)
                typ = ArrayType(inner, size)
            else:
                self.expect(TokenType.RBRACK)
                typ = SliceType(inner)
        elif t == TokenType.LPAREN:
            self.advance()
            if self.check(TokenType.RPAREN):
                self.advance()
                typ = BaseType('unit')
            else:
                types = [self.parse_type()]
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RPAREN):
                        break
                    types.append(self.parse_type())
                self.expect(TokenType.RPAREN)
                typ = types[0] if len(types) == 1 else TupleType(types)
        elif t == TokenType.AMPERSAND:
            self.advance()
            mutable = False
            if self.check(TokenType.MUT):
                mutable = True
                self.advance()
            typ = RefType(mutable, self.parse_type())
        elif t == TokenType.STAR:
            self.advance()
            mutable = False
            if self.check(TokenType.MUT):
                mutable = True
                self.advance()
            typ = PtrType(mutable, self.parse_type())
        elif t == TokenType.FN:
            self.advance()
            self.expect(TokenType.LPAREN)
            params = []
            if not self.check(TokenType.RPAREN):
                params.append(self.parse_type())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.RPAREN):
                        break
                    params.append(self.parse_type())
            self.expect(TokenType.RPAREN)
            self.expect(TokenType.ARROW)
            typ = FunctionType(params, self.parse_type())
        elif t == TokenType.DOT:
            self.advance()
            typ = InferredType()
        elif t == TokenType.NONE:
            self.advance()
            typ = BaseType('none')
        elif t == TokenType.IDENT:
            name = self.advance().lexeme
            if name == 'auto':
                self.error("'auto' is not a V6 type marker (use '.' or omit the type)")
            if name in BASE_TYPES:
                typ = BaseType(name)
            else:
                path = [name]
                while self.check(TokenType.PATH_SEP):
                    self.advance()
                    path.append(self.expect(TokenType.IDENT).lexeme)
                if self.check(TokenType.LBRACK):
                    self.advance()
                    args = [self.parse_type()]
                    while self.check(TokenType.COMMA):
                        self.advance()
                        if self.check(TokenType.RBRACK):
                            break
                        args.append(self.parse_type())
                    self.expect(TokenType.RBRACK)
                    typ = GenericApplyType(path, args)
                else:
                    typ = PathType(path)
        else:
            self.error(f"expected a type expression, got '{self.cur().lexeme}'")
        while self.check(TokenType.QUESTION):
            self.advance()
            typ = OptionalType(typ)
        return typ

    def _parse_named_relation_type(self):
        self.expect(TokenType.LT)
        layout = self._open_layout()
        fields = []
        if layout:
            while True:
                self._skip_newlines()
                if self.check(TokenType.DEDENT) or self.check(TokenType.EOF):
                    break
                fields.append(self._parse_named_relation_type_member())
                if self.check(TokenType.COMMA):
                    self.advance()
                self._check_layout_member_end()
            self.expect(TokenType.DEDENT)
        else:
            if not self.check(TokenType.GT):
                fields.append(self._parse_named_relation_type_member())
                while self.check(TokenType.COMMA):
                    self.advance()
                    if self.check(TokenType.GT):
                        break
                    fields.append(self._parse_named_relation_type_member())
        self.expect(TokenType.GT)
        return NamedRelationType(fields)

    def _parse_named_relation_type_member(self):
        name = self._expect_name("named relation member name")
        self.expect(TokenType.COLON_DECL)
        return (name, self.parse_type())
