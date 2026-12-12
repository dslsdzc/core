from enum import Enum, auto
from dataclasses import dataclass

class TokenType(Enum):
    # 字面量
    INT_LIT = auto()
    FLOAT_LIT = auto()
    STRING_LIT = auto()
    CHAR_LIT = auto()
    BOOL_LIT = auto()
    UNIT_LIT = auto()

    # 标识符
    IDENT = auto()

    # 关键字
    FN = auto()
    STRUCT = auto()
    ENUM = auto()
    INTERFACE = auto()
    IMPL = auto()
    TYPE = auto()
    MUT = auto()
    GO = auto()
    AWAIT = auto()
    FLOW = auto()
    YIELD = auto()
    IF = auto()
    ELSE = auto()
    MATCH = auto()
    FOR = auto()
    IN = auto()
    LOOP = auto()
    WHILE = auto()
    RETURN = auto()
    BREAK = auto()
    CONTINUE = auto()
    PUB = auto()
    MOD = auto()
    IMPORT = auto()
    FILEID = auto()
    CAST = auto()
    AUTO = auto()
    UNSAFE = auto()
    SELF = auto()
    TRUE = auto()
    FALSE = auto()
    UNIT = auto()
    # v4 新增关键字（目标集 39；出处 = 施工计划 §一.5 的三表差集）。
    # `none` 复用 NONE（v4 是小写 `none`；`None`/`Some` 已退役为普通标识符——
    # `Some(x)` 仍可解，走 `parse_call_or_field` 的「首字母大写 ⇒ EnumConstructor」分支）。
    NONE = auto()
    NEVER = auto()
    DYN = auto()
    CATCH = auto()
    FAIL = auto()
    SPEC = auto()
    EXTERN = auto()

    # 符号
    FAT_ARROW = auto()
    PLUS = auto()
    MINUS = auto()
    STAR = auto()
    SLASH = auto()
    PERCENT = auto()
    EQ_EQ = auto()
    NOT_EQ = auto()
    LT = auto()
    GT = auto()
    LT_EQ = auto()
    GT_EQ = auto()
    AND_AND = auto()
    PIPE = auto()
    PIPE_PIPE = auto()
    PIPE_GT = auto()
    BANG = auto()
    EQ = auto()
    ARROW = auto()
    PATH_SEP = auto()
    DOT = auto()
    DOT_DOT = auto()
    DOT_DOT_DOT = auto()
    COMMA = auto()
    SEMI = auto()
    # v4 裁定 ②（词法位置决定，T0 布局规格 §2.1）：原单个 COLON 由此二者取代，
    # **互斥且穷尽** ⇒ parser 侧零前瞻。
    #   `:` 之后到该物理行行尾**无任何 token**（空白与注释不计，§2.3）⇒ COLON_BLOCK（region 开启）
    #   否则 ⇒ COLON_DECL（类型标注 / import 别名 / 字段 / 形参分隔符）
    # 警告：行尾类型标注**不是合法文本**：lexer 必发 COLON_BLOCK，而该位置不是合法 region 头
    #   ⇒ parser 必须响亮拒绝（§2.2），不得静默改判成声明。
    COLON_DECL = auto()
    COLON_BLOCK = auto()
    COLON_EQ = auto()
    LPAREN = auto()
    RPAREN = auto()
    LBRACK = auto()
    RBRACK = auto()
    LBRACE = auto()
    RBRACE = auto()
    AMPERSAND = auto()
    AT = auto()
    QUESTION = auto()
    UNDERSCORE = auto()
    # 阶段 6（裁-S7，bounded）：规约标注 sigil `#`（`#check(...)` / `#ensure(...)`）。
    # bootstrap 侧只做「**接受并跳过**」（零语义）：能词法化、不报错、**不影响产物**；
    # **不**实现 VC/三态（完整 bootstrap 规约面登记后续）。对应 self-hosted 的 `T_HASH = 101`。
    HASH = auto()

    # v4 布局（layout）token —— 施工计划 §四.1 项 2；逐条判定出处 = T0 布局规格 §1/§2。
    # NEWLINE：一个「有 token 的逻辑行」结束时发出（纯空行/纯注释行**不发**，§1.1 ①-1/①-2）。
    # INDENT ：换行后首个 token 的列**深于**缩进栈顶 ⇒ 压栈并发出。
    # DEDENT ：更浅 ⇒ 逐层弹出并各发一个；不匹配任何外层列 ⇒ **响亮报错**（不静默对齐）。
    # 括号 `( ) [ ] { }` 内不参与布局（隐式续行；`{ }` 是字面量定界符，规格 §4.1）。
    NEWLINE = auto()
    INDENT = auto()
    DEDENT = auto()

    EOF = auto()

    # ── v6 词法记号（M0 词法与布局层；仅在 `Lexer(..., v6=True)` 发射）─────────────
    # 判定出处 = `docs/developer/syntax.md` §1.3.1 / §1.4 / §1.5。
    # 追加在 `EOF` **之后**：v4 既有成员的 `auto()` 数值保持不变（TokenType 不做
    # 序列化，但保持数值兼容可让任何按值比较/缓存的旧调用方零变化）。
    # v4 路径（`v6=False`）**不发射**这些记号 ⇒ 现有 v4 语料行为不变。
    # `next`：§1.3.1 的全局保留关键字（v4 的 `continue` 在 v6 不是关键字）。
    NEXT = auto()
    # `..=` 闭区间范围（§1.5）；最长匹配优先于 `..` / `.`。
    DOT_DOT_EQ = auto()
    # `?.` 可选成员访问；`??` 空值合并（§1.5）。
    QUESTION_DOT = auto()
    QUESTION_QUESTION = auto()
    # `==>` 规约蕴含（§1.5）；`>|` 函数组合（与 `|>` Pipeline 区分）。
    IMPLIES = auto()
    GT_PIPE = auto()
    # 复合赋值（§1.5）。v4 词法把 `+=` 切成 PLUS + EQ；v6 必须作为独立记号。
    PLUS_EQ = auto()
    MINUS_EQ = auto()
    STAR_EQ = auto()
    SLASH_EQ = auto()

# v4 关键字表 —— **目标集 39**（施工计划 §四.1 项 1）。
# 出处 = 计划 §一.5 的三表机械差集（脚本算，非目测），逐条：
#   去（bootstrap − v4，7）：`None` `Self` `Some` `ensures` `move` `requires` `result`
#   加（v4 − bootstrap，6）：`catch` `dyn` `fail` `never` `none` `spec`
# 警告：本表必须与自源 `src/compiler/lexer.cr` 的 `lookup_keyword` **逐元素相同**
#   （判定依据 J-T1-2）。2026-10-24 实测两侧均为 39，差集为空；
#   实报走 `python3 tools/v4_frontend_probe.py keywords`。
# 计数：40 − 7 + 6 = 39。
KEYWORDS = {
    "fn": TokenType.FN,
    "struct": TokenType.STRUCT,
    "enum": TokenType.ENUM,
    "interface": TokenType.INTERFACE,
    "impl": TokenType.IMPL,
    "type": TokenType.TYPE,
    "mut": TokenType.MUT,
    "go": TokenType.GO,
    "await": TokenType.AWAIT,
    "flow": TokenType.FLOW,
    "yield": TokenType.YIELD,
    "if": TokenType.IF,
    "else": TokenType.ELSE,
    "match": TokenType.MATCH,
    "for": TokenType.FOR,
    "in": TokenType.IN,
    "loop": TokenType.LOOP,
    "while": TokenType.WHILE,
    "return": TokenType.RETURN,
    "break": TokenType.BREAK,
    "continue": TokenType.CONTINUE,
    "pub": TokenType.PUB,
    "mod": TokenType.MOD,
    "import": TokenType.IMPORT,
    "fileid": TokenType.FILEID,
    "cast": TokenType.CAST,
    "unsafe": TokenType.UNSAFE,
    "self": TokenType.SELF,
    "auto": TokenType.AUTO,
    "true": TokenType.TRUE,
    "false": TokenType.FALSE,
    "extern": TokenType.EXTERN,
    "unit": TokenType.UNIT,
    "none": TokenType.NONE,
    "never": TokenType.NEVER,
    "dyn": TokenType.DYN,
    "catch": TokenType.CATCH,
    "fail": TokenType.FAIL,
    "spec": TokenType.SPEC,
}

# ── v6 关键字两层分类（`docs/developer/syntax.md` §1.3.1 / §1.3.2）───────────────
# 全局保留关键字：§1.3.1 表格逐项。**只有这些**在 v6 词法层占用语法记号。
# 计数：22（fn mut return if else loop while for break next enum interface impl
#            match import mod go await unsafe yield type catch）。
V6_KEYWORDS = {
    "fn": TokenType.FN,
    "mut": TokenType.MUT,
    "return": TokenType.RETURN,
    "if": TokenType.IF,
    "else": TokenType.ELSE,
    "loop": TokenType.LOOP,
    "while": TokenType.WHILE,
    "for": TokenType.FOR,
    "break": TokenType.BREAK,
    "next": TokenType.NEXT,
    "enum": TokenType.ENUM,
    "interface": TokenType.INTERFACE,
    "impl": TokenType.IMPL,
    "match": TokenType.MATCH,
    "import": TokenType.IMPORT,
    "mod": TokenType.MOD,
    "go": TokenType.GO,
    "await": TokenType.AWAIT,
    "unsafe": TokenType.UNSAFE,
    "yield": TokenType.YIELD,
    "type": TokenType.TYPE,
    "catch": TokenType.CATCH,
}

# 上下文关键字（§1.3.2）：只在表中指定的语法上下文有特殊含义，**不占用全局关键字**。
# v6 词法层统一发射 IDENT；parser 按上下文与名称匹配（`v6_keyword_class` 可供查询）。
# 计数：9（in and as fileid this forall exists result old）。
# 规范表**未列**的名称（例如 `is`）不是关键字：词法层不发专用记号，保持 IDENT。
V6_CONTEXTUAL_KEYWORDS = frozenset({
    "in", "and", "as", "fileid", "this", "forall", "exists", "result", "old",
})

# 字面量与普通状态构造器（§1.3.4）：不是关键字，但词法层有专用记号。
# `none` 同时是单例字面量与 §1.3.3 的单例类型名；解析位由 parser 决定。
V6_LITERALS = {
    "true": TokenType.TRUE,
    "false": TokenType.FALSE,
    "none": TokenType.NONE,
}


def v6_keyword_class(word: str):
    """v6 关键字分类查询：`'global'` / `'contextual'` / `'literal'` / `None`。

    供 parser 在拿到 IDENT 后按上下文判定，避免词法层把上下文关键字硬占成全局关键字。
    """
    if word in V6_KEYWORDS:
        return "global"
    if word in V6_CONTEXTUAL_KEYWORDS:
        return "contextual"
    if word in V6_LITERALS:
        return "literal"
    return None


@dataclass
class Token:
    type: TokenType
    lexeme: str
    line: int
    col: int
    # ── v6 词法元数据（v4 路径保持默认值；parser 可按需读取）──────────────────
    # 字符串族区分：''（非字符串）/ 'normal' / 'raw' / 'multiline' / 'raw_multiline'。
    # 原始字符串中的 `${...}` 是字面内容，因此不能只靠 lexeme 判断插值。
    string_kind: str = ""
    # 该字符串 token 内是否出现过字符串插值洞 `${...}`（原始字符串恒为 False）。
    has_interpolation: bool = False
    # 插值洞在 lexeme 中的字符区间 `(start, end)`（左闭右开，元组按出现顺序）。
    # 用于区分**转义产生的字面量 `${`** 与真正的插值洞：例如 `"\${a} and ${b}"`
    # 的 lexeme 是 `${a} and ${b}`，只扫描 `${` 会把前一个误判成插值。
    interpolation_spans: tuple = ()

    def __repr__(self):
        return f"Token({self.type}, '{self.lexeme}', {self.line}:{self.col})"
