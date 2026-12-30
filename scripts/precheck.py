#!/usr/bin/env python3
"""推送前本地静态检查（无 Xcode 也能跑，CI 第一步同样执行）。

目的：在花 macOS CI 分钟、触发失败邮件之前，先拦下本地能发现的错误：
  1. Swift 括号/方括号/花括号平衡（跳过注释与字符串，含 raw/多行字符串与插值）
  2. 明显语法残留：合并冲突标记、被改坏的声明（如 `func defaults.removeObject(...)`）、
     未闭合字符串/注释、行尾反斜杠残留
  3. actor 实例方法里裸调用 static 成员（Swift 报错 "Static member cannot be
     used on instance"；须写 Self.xxx）——2026-12-30 CI 失败的根源
  4. 同一类型作用域内重复声明（函数签名/属性名）
  5. await 出现在 @autoclosure 里（XCTAssert*/XCTUnwrap/assert/precondition
     参数、??/&&/|| 右侧；Swift 报错 "async call in autoclosure"，
     须先取结果再断言）——2026-12-30 CI 失败的根源
  6. UNUserNotificationCenter.add 须 try await（新 SDK 为 async throws，
     裸调用编译报错）；View struct 的 private 存储属性会使合成 memberwise
     init 变 private、外部实例化报错（须改计算属性/显式 init）
     ——2026-12-30 CI 两错根源
  7. YAML（project.yml、工作流）与 plist/xcprivacy、JSON 可解析；
     工作流禁止 matrix 抢跑（被取消的 job 会发失败邮件）
  8. 运算符空格被吞：关键字紧贴 !（return!x/guard!x/where!x/if!x）、
     二元运算符两侧空格不对称（x!= y、x?? y、a &&!b、jar ==.qr、
     x *.pi、三元 cond? a : b）——Swift 按空格判定前/后缀运算符，
     不对称即语法错。2026-12-30 ChaoxingService 整文件吞空格 CI 失败根源
  9. private 成员跨类型裸用：同文件内 private 属性/函数只在声明它的类型
     （及同文件 extension/嵌套类型）里可见，在别的类型里裸写同名标识符
     即 "cannot find 'x' in scope"——2026-12-30 Pages.swift 把
     OverviewView 的 private semesterWeeks 复制到 MoreView 用、MoreView
     未声明，Codemagic 编译失败根源。本地变量/参数/全局同名/参数标签放行
 10. 顶层类型名遮蔽系统类型：自建 struct/enum/class/protocol/typealias
     与 SwiftUI/WidgetKit/Foundation 同名（TimelineView/TimelineEntry/
     Tab/Text/List…）会遮蔽系统类型，别处按系统 API 用即报错
     （如 TimelineView(.everyMinute) { } 报 Extra trailing closure）
     ——2026-12-30 MoreExtras 自建 TimelineView 遮蔽 SwiftUI 同名类型、
     ContentView 顶栏编译失败根源。须加前缀改名（DayTimelineView 等）；
     嵌套类型（作用域内）与 extension 系统类型放行
 11. Font.system(...) 误带 relativeTo:/fixedSize:：relativeTo 只属于
     Font.custom(_:size:relativeTo:) 与 @ScaledMetric，Font.system 只有
     system(size:weight:design:) / system(_:design:weight:) 两种签名，
     带 relativeTo 即 "extra argument" 编译报错——2026-12-30 Theme.swift
     字号阶梯（及 Pages.swift 两处 9pt）如此写、Codemagic 编译失败根源。
     要保留 Dynamic Type 缩放须经 UIFontMetrics.scaledFont 现算
     （见 Theme.swift scaledFont），或改语义文本样式；
     Font.custom(..., relativeTo:) 与 URL(string:relativeTo:) 放行
退出码非 0 表示有问题，逐条打印 文件:行号。
"""
import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
errors: list[str] = []


def err(path: Path, line: int, msg: str) -> None:
    errors.append(f"{path.relative_to(ROOT)}:{line}: {msg}")


# ---------------------------------------------------------------- Swift 词法
def strip_swift(src: str, path: Path) -> str:
    """把注释与字符串内容替换成空格（保留换行与插值里的代码），便于结构检查。"""
    out = list(src)
    i, n = 0, len(src)
    interp_stack: list[int] = []  # 字符串插值 \( 的括号深度

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        c = src[i]
        two = src[i:i + 2]
        if two == "//":
            j = src.find("\n", i)
            j = n if j < 0 else j
            blank(i, j)
            i = j
        elif two == "/*":
            depth, j = 1, i + 2
            while j < n and depth:
                if src[j:j + 2] == "/*":
                    depth += 1
                    j += 2
                elif src[j:j + 2] == "*/":
                    depth -= 1
                    j += 2
                else:
                    j += 1
            if depth:
                err(path, src.count("\n", 0, i) + 1, "块注释未闭合")
            blank(i, j)
            i = j
        elif c == '"' or (c == "#" and re.match(r'#{1,}"', src[i:])):
            hashes = len(re.match(r"#+", src[i:]).group(0)) if c == "#" else 0
            start = i
            i += hashes
            multiline = src[i:i + 3] == '"""'
            i += 3 if multiline else 1
            closed = False
            while i < n:
                if multiline:
                    if src[i:i + 3] == '"""' and src[i + 3:i + 3 + hashes] == "#" * hashes:
                        i += 3 + hashes
                        closed = True
                        break
                else:
                    if src[i] == "\n":
                        break
                    if src[i] == '"' and src[i + 1:i + 1 + hashes] == "#" * hashes:
                        i += 1 + hashes
                        closed = True
                        break
                    if hashes == 0 and src[i] == "\\":
                        if src[i + 1:i + 2] == "(":
                            # 插值：保留内部代码，只抹掉字符串部分
                            blank(start, i)
                            interp_stack.append(1)
                            i += 2
                            # 递归处理插值内部直到配平的 )
                            depth = 1
                            inner_start = i
                            while i < n and depth:
                                ch = src[i]
                                if ch == "(":
                                    depth += 1
                                elif ch == ")":
                                    depth -= 1
                                    if depth == 0:
                                        break
                                i += 1
                            # 插值内部可能含字符串，简单递归抹除
                            inner = strip_swift(src[inner_start:i], path)
                            for k, ch in enumerate(inner):
                                out[inner_start + k] = ch
                            i += 1  # 跳过 )
                            start = i
                            continue
                        i += 2
                        continue
                i += 1
            if not closed:
                err(path, src.count("\n", 0, start) + 1, "字符串未闭合")
            blank(start, i)
        else:
            i += 1
    return "".join(out)


def check_brackets(code: str, path: Path) -> None:
    pairs = {")": "(", "]": "[", "}": "{"}
    stack: list[tuple[str, int]] = []
    line = 1
    for ch in code:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            if not stack or stack[-1][0] != pairs[ch]:
                err(path, line, f"括号不配平：多余的 {ch!r}")
                return
            stack.pop()
    if stack:
        ch, ln = stack[-1]
        err(path, ln, f"括号不配平：{ch!r} 未闭合")


AUTOCLOSURE_CALL_RE = re.compile(
    r"\b(XCTAssert\w*|XCTUnwrap|assert|assertionFailure|precondition|"
    r"preconditionFailure)\s*\(")


def check_async_autoclosure(code: str, path: Path) -> None:
    """await 不能出现在非 async 的 @autoclosure 里。

    XCTAssert*/XCTUnwrap/assert/precondition 的参数是 @autoclosure，
    `XCTAssertFalse(try await f())` 编译报错 async call in autoclosure；
    ??/&&/|| 右侧同理。须先 `let x = try await f()` 再断言。
    """
    for m in AUTOCLOSURE_CALL_RE.finditer(code):
        # 从 '(' 起配平到对应 ')'，查内部有无 await（跨行同样查）
        depth, i = 0, m.end() - 1
        while i < len(code):
            if code[i] == "(":
                depth += 1
            elif code[i] == ")":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        inner = code[m.end():i]
        am = re.search(r"\bawait\b", inner)
        if am:
            line = code.count("\n", 0, m.end() + am.start()) + 1
            err(path, line,
                f"await 出现在 {m.group(1)} 的 @autoclosure 参数里"
                "（async call in autoclosure），须先取结果再断言")
    for ln, line in enumerate(code.splitlines(), 1):
        if re.search(r"(\?\?|&&|\|\|)\s*(?:try[?!]?\s+)?await\b", line):
            err(path, ln,
                "await 出现在 ??/&&/|| 右侧 @autoclosure 里，须先取结果")


def check_notification_add(code: str, path: Path) -> None:
    """center.add(request) 新 SDK 是 async throws，须 try? await。"""
    for ln, line in enumerate(code.splitlines(), 1):
        if re.search(r"\b(?:center|UNUserNotificationCenter\.current\(\))\.add\s*\(", line) \
                and "await" not in line and "withCompletionHandler" not in line:
            err(path, ln, "UNUserNotificationCenter.add 须 try? await（async throws）")


KEYWORD_BANG_RE = re.compile(
    r"\b(return|guard|where|if|while|else|case|throw|switch|catch|for)!(?!=)")
MULTI_OPS = ("==", "!=", "<=", ">=", "&&", "||", "??",
             "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=")
MASK_OPS = MULTI_OPS + ("->", "...", "..<", "<<", ">>")


def check_operator_spacing(code: str, path: Path) -> None:
    """运算符空格被吞（Swift 按两侧空格判定二元/前/后缀，不对称即语法错）。

    拦：return!x/guard!x/where!x/if!x 等关键字紧贴 !（try!/as! 合法不在列）；
    x!= y、x?? y、a &&!b、jar ==.qr 等多字符运算符不对称；
    x *.pi 等单字符二元运算符不对称（一元 -/& 等按上下文放行，
    ->/.../..< /<</>> 掩码防误报泛型与箭头）；
    cond? a : b 三元 ? 左侧吞空格（as?/try?/可选类型 ? { 放行）。
    两侧都无空格（x!=y）与两侧都有（x != y）均合法，不报。
    """
    for ln, line in enumerate(code.splitlines(), 1):
        for m in KEYWORD_BANG_RE.finditer(line):
            err(path, ln, f"关键字紧贴 !：{m.group(1)}!…，须写 {m.group(1)} !…")
        for op in MULTI_OPS:
            for m in re.finditer(re.escape(op), line):
                a = line[m.start() - 1] if m.start() > 0 else " "
                b = line[m.end()] if m.end() < len(line) else " "
                if (a in " \t") != (b in " \t"):
                    err(path, ln, f"运算符 {op} 两侧空格不对称"
                                  "（Swift 误判前/后缀），须两侧都有或都无")
        masked = line
        for op in MASK_OPS:
            masked = masked.replace(op, "#" * len(op))
        for m in re.finditer(r"[+\-*/%=&|^]", masked):
            a = line[m.start() - 1] if m.start() > 0 else " "
            b = line[m.end()] if m.end() < len(line) else " "
            if (a in " \t") == (b in " \t"):
                continue
            prev = line[:m.start()].rstrip()
            if not prev or prev[-1] in "(,=:[{;?+-*/%<>&|^!~":
                continue  # 一元运算符（-1、&x、= -y 等）
            if re.search(r"\b(return|case|else|where|if|guard|while|throw|"
                         r"await|try|in|as|is)$", prev):
                continue
            err(path, ln, f"运算符 {m.group(0)} 两侧空格不对称"
                          "（如 x *.pi），须两侧都有或都无")
        for m in re.finditer(r"(?<=[\w\)\]])\?(?=[ \t])", line):
            before = line[:m.start()]
            if re.search(r"\b(as|try)$", before):
                continue
            if ":" not in line[m.end():]:
                continue
            if line[m.end():].lstrip().startswith("{"):
                continue  # 可选类型 Date? { … }
            if re.search(r"->\s*[\w\[\]\(\) ,:]*$", before):
                continue
            if re.match(r"\s*(var|let)\s+\w+\s*:\s*[\w\[\]]*$", before):
                continue
            err(path, ln, "三元 ? 左侧空格被吞（cond? a : b），须写 cond ? a : b")


def check_view_private_stored(code: str, path: Path) -> None:
    """View struct 内 private 存储属性（非属性包装器）使合成 init 变 private。

    OverviewView/ScheduleView/WeekGridView 曾因此外部实例化报错。
    改计算属性，或给 struct 写显式 init，则放行。
    """
    lines = code.splitlines()
    i = 0
    while i < len(lines):
        m = re.match(r"\s*(?:private\s+|fileprivate\s+)?struct\s+(\w+)\s*:\s*([^{]+)\{", lines[i])
        if not m or "View" not in m.group(2):
            i += 1
            continue
        name, start, depth, j = m.group(1), i, 0, i
        body = []
        while j < len(lines):
            depth += lines[j].count("{") - lines[j].count("}")
            body.append((j + 1, lines[j]))
            j += 1
            if depth <= 0:
                break
        if not any(re.search(r"^\s+(?:public\s+|internal\s+)?init\s*\(", l) for _, l in body):
            d = 0
            for ln, l in body:
                # 只看 struct 直接成员层（进入后深度 1）
                if d == 1 and re.match(r"\s+private\s+(?:var|let)\s+\w+\s*(?::[^={]+)?=", l):
                    err(path, ln, f"{name} 的 private 存储属性使合成 init 变 private，"
                                  "外部实例化报错；改计算属性或显式 init")
                d += l.count("{") - l.count("}")
        i = j



MEMBER_RE = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"((?:(?:public|private|fileprivate|internal|open|final|static|class|"
    r"lazy|weak|unowned|override|mutating|nonmutating)\s+)*)"
    r"(?:var|let|func)\s+([A-Za-z_]\w*)")
CASE_RE = re.compile(r"^\s*case\s+([A-Za-z_]\w*)")


def check_private_member_scope(code: str, path: Path) -> None:
    """private 成员在同文件其他类型里裸用（cannot find in scope）。

    private 只在声明类型（及同文件 extension/嵌套类型）内可见；别的类型
    里裸写同名标识符，若不是本地绑定/参数/全局同名/参数标签，必然编译
    报错。典型根源：把一段 View 代码复制到另一个 struct，忘了把依赖的
    private 计算属性一并带过去（Pages.swift semesterWeeks）。
    """
    lines = code.splitlines()
    depths, d = [], 0
    for line in lines:
        depths.append(d)
        d += line.count("{") - line.count("}")
    types = []
    for i, line in enumerate(lines):
        m = TYPE_RE.match(line)
        if not m:
            continue
        j = i
        while j < len(lines) and "{" not in lines[j]:
            j += 1
        if j >= len(lines):
            continue
        base, k, dd, end = depths[i], j, depths[j], len(lines) - 1
        while k < len(lines):
            dd += lines[k].count("{") - lines[k].count("}")
            if dd <= base:
                end = k
                break
            k += 1
        types.append({"name": m.group(2), "start": i, "end": end,
                      "depth": base})

    def chain(i):
        return [t for t in types if t["start"] <= i <= t["end"]]

    members: dict[str, set[str]] = {}
    private_members: dict[str, set[str]] = {}
    member_lines: set[int] = set()
    member_starts: dict[str, list[int]] = {}
    for i, line in enumerate(lines):
        cand = chain(i)
        if not cand:
            continue
        t = max(cand, key=lambda x: x["start"])
        if depths[i] != t["depth"] + 1:
            continue
        m = MEMBER_RE.match(line) or CASE_RE.match(line)
        if not m:
            continue
        mods = m.group(1) if m.re is MEMBER_RE else ""
        name = m.group(2) if m.re is MEMBER_RE else m.group(1)
        members.setdefault(name, set()).add(t["name"])
        member_lines.add(i)
        member_starts.setdefault(t["name"], []).append(i)
        if re.search(r"\b(private|fileprivate)\b", mods):
            private_members.setdefault(name, set()).add(t["name"])
    globals_: set[str] = {t["name"] for t in types}
    for i, line in enumerate(lines):
        if depths[i] == 0:
            m = MEMBER_RE.match(line)
            if m:
                globals_.add(m.group(2))

    for name, owners in private_members.items():
        if name in globals_:
            continue
        for i, line in enumerate(lines):
            if i in member_lines:
                continue
            for m in re.finditer(rf"(?<![\w.]){re.escape(name)}\b", line):
                # 参数标签 icon: / spacing:（行首或紧跟 ( ,）
                if re.match(r"\s*:(?!=)", line[m.end():]):
                    before = line[:m.start()].rstrip()
                    if not before or before[-1] in "(,}":
                        continue
                cand = chain(i)
                if not cand:
                    err(path, i + 1,
                        f"private 成员 {name}（声明于 {'/'.join(sorted(owners))}）"
                        "在类型外裸用，不在作用域内（cannot find in scope）")
                    continue
                t = max(cand, key=lambda x: x["start"])
                if t["name"] in owners or t["name"] in members.get(name, set()):
                    continue
                if any(c["name"] in owners for c in cand):
                    continue
                # 本地绑定只在当前成员段内找，避免别的函数同名变量误放行
                starts = [x for x in member_starts.get(t["name"], [])
                          if x <= i]
                seg_start = max(starts) if starts else t["start"]
                local = False
                for sl in lines[seg_start:i + 1]:
                    if re.search(rf"\b(?:let|var|for)\s+{re.escape(name)}\b",
                                 sl):
                        local = True
                    if re.search(rf"\b(?:if|guard|while|case)\s+let\s+"
                                 rf"{re.escape(name)}\b", sl):
                        local = True
                    if re.search(rf"\{{\s*(?:\([^)]*\b{re.escape(name)}\b"
                                 rf"[^)]*\)|{re.escape(name)})\s+in\b", sl):
                        local = True
                # 函数/初始化器参数（可跨行，只看成员段首个 { 之前的头部）
                header = "\n".join(lines[seg_start:i + 1]).split("{", 1)[0]
                if re.search(r"\b(?:func|init)\b", header) and re.search(
                        rf"[(,]\s*(?:_\s+)?{re.escape(name)}\s*:", header):
                    local = True
                if local:
                    continue
                err(path, i + 1,
                    f"private 成员 {name} 声明于 {'/'.join(sorted(owners))}，"
                    f"却在 {t['name']} 里裸用且 {t['name']} 未声明同名成员"
                    "（cannot find in scope）；须在该类型内补声明或改走共享口径")

SYSTEM_TYPE_NAMES = frozenset("""
    TimelineView TimelineEntry TimelineProvider Timeline Tab TabView
    Text Image Button Label Link List Form Section Group Spacer Divider
    Toggle Picker DatePicker Slider Stepper TextField SecureField TextEditor
    NavigationStack NavigationLink NavigationSplitView ScrollView
    VStack HStack ZStack LazyVStack LazyHStack LazyVGrid LazyHGrid Grid
    ForEach GeometryReader Canvas Path Shape Rectangle Circle Capsule
    RoundedRectangle Ellipse Color Font Animation Transaction
    View Scene App WindowGroup DocumentGroup Settings Commands CommandGroup
    State Binding Environment EnvironmentObject StateObject ObservedObject
    FocusState GestureState AppStorage SceneStorage Namespace
    Widget WidgetBundle WidgetConfiguration StaticConfiguration
    IntentConfiguration AppIntentTimelineProvider
    Date Calendar TimeZone Locale URL Data String Character
    Notification NotificationCenter Operation OperationQueue Timer Thread
    Bundle FileManager UserDefaults URLSession URLRequest URLResponse
    DateFormatter NumberFormatter JSONEncoder JSONDecoder UUID
    IndexPath IndexSet CharacterSet Scanner Formatter
    Activity ActivityAttributes ActivityContent
    """.split())

TOP_TYPE_DECL_RE = re.compile(
    r"^(?:(?:public|private|fileprivate|internal|open|final)\s+)*"
    r"(actor|class|struct|enum|protocol|typealias)\s+([A-Za-z_]\w*)")


def check_system_type_shadow(code: str, path: Path) -> None:
    """顶层自建类型与系统类型同名会遮蔽系统类型（Extra trailing closure 等）。

    只查顶层（花括号深度 0）声明；嵌套类型有外层作用域限定、extension
    是给系统类型加成员，均放行。命中须加前缀改名并同步全部引用。
    """
    depth = 0
    for ln, line in enumerate(code.splitlines(), 1):
        if depth == 0:
            m = TOP_TYPE_DECL_RE.match(line)
            if m and m.group(2) in SYSTEM_TYPE_NAMES:
                err(path, ln,
                    f"顶层 {m.group(1)} {m.group(2)} 与系统类型同名，"
                    "会遮蔽 SwiftUI/WidgetKit/Foundation 的同名类型，"
                    "别处按系统 API 用即编译报错；须加前缀改名")
        depth += line.count("{") - line.count("}")


FONT_SYSTEM_RE = re.compile(r"(?:\bFont\s*\.\s*system|\.system)\s*\(")


def check_font_system_args(code: str, path: Path) -> None:
    """Font.system(...) 带 relativeTo:/fixedSize: 必编译报错。

    relativeTo 是 Font.custom(_:size:relativeTo:) 与 @ScaledMetric 的参数，
    Font.system 只有 (size:weight:design:) 与 (_:design:weight:) 签名。
    跨行调用同样查（括号配平取全参数表）；Font.custom / URL 放行。
    """
    for m in FONT_SYSTEM_RE.finditer(code):
        depth, i = 0, m.end() - 1
        while i < len(code):
            if code[i] == "(":
                depth += 1
            elif code[i] == ")":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        inner = code[m.end():i]
        bad = re.search(r"\b(relativeTo|fixedSize)\s*:", inner)
        if bad:
            line = code.count("\n", 0, m.end() + bad.start()) + 1
            err(path, line,
                f"Font.system(...) 带 {bad.group(1)}: 参数不存在该签名"
                "（relativeTo 只属于 Font.custom/@ScaledMetric），编译报错；"
                "保留 Dynamic Type 缩放改走 UIFontMetrics.scaledFont"
                "（Theme.swift scaledFont）或语义文本样式")


# ------------------------------------------------------- 作用域/声明级检查
TYPE_RE = re.compile(
    r"^\s*(?:(?:public|private|fileprivate|internal|open|final)\s+)*"
    r"(actor|class|struct|enum|extension|protocol)\s+([A-Za-z_]\w*)")
FUNC_RE = re.compile(
    r"^(\s*)((?:(?:public|private|fileprivate|internal|open|final|static|class|"
    r"override|mutating|nonmutating|async|throws)\s+)*)func\s+([A-Za-z_]\w*|`[^`]+`)\s*\(([^)]*)\)")
PROP_RE = re.compile(
    r"^(\s*)((?:(?:public|private|fileprivate|internal|open|final|static|class|"
    r"lazy|weak|unowned|override)\s+)*)(?:var|let)\s+([A-Za-z_]\w*)")


def check_swift(path: Path) -> None:
    src = path.read_text(encoding="utf-8")
    for ln, raw in enumerate(src.splitlines(), 1):
        if re.match(r"^(<{7}|={7}|>{7})(\s|$)", raw):
            err(path, ln, "合并冲突标记残留")
        if raw.rstrip().endswith("\\") and not raw.rstrip().endswith("\\\\"):
            err(path, ln, "行尾反斜杠残留")
    code = strip_swift(src, path)
    check_brackets(code, path)
    check_async_autoclosure(code, path)
    check_notification_add(code, path)
    check_operator_spacing(code, path)
    check_view_private_stored(code, path)
    check_private_member_scope(code, path)
    check_system_type_shadow(code, path)
    check_font_system_args(code, path)
    lines = code.splitlines()

    # 被改坏的声明：func 后面不是标识符+'('（如 func defaults.removeObject(...)）
    for ln, line in enumerate(lines, 1):
        m = re.search(r"\bfunc\s+([A-Za-z_]\w*(?:<[^>]*>)?|`[^`]+`|[^\s({]+)", line)
        if m and not re.fullmatch(r"[A-Za-z_]\w*(<[^>]+>)?|`[^`]+`", m.group(1)):
            err(path, ln, f"函数声明残留/损坏：func {m.group(1)}")

    # 作用域栈：(类型名, 是否 actor, 进入时花括号深度, 已见声明 dict)
    scopes: list[dict] = []
    depth = 0
    pending_type: tuple[str, bool] | None = None
    # 当前函数上下文：(是否 static, 进入时深度, 所在 actor 名 or None)
    func_ctx: list[tuple[bool, int, str | None]] = []
    pending_func: tuple[bool, str | None] | None = None
    statics_by_type: dict[str, set[str]] = {}

    # 先收集每个类型的 static 成员名（跨 extension 合并）
    cur_type = None
    d = 0
    for line in lines:
        tm = TYPE_RE.match(line)
        if tm and "{" in line:
            cur_type = tm.group(2)
        sm = re.search(r"\bstatic\s+(?:func|var|let)\s+([A-Za-z_]\w*)", line)
        if sm and cur_type:
            statics_by_type.setdefault(cur_type, set()).add(sm.group(1))
        d += line.count("{") - line.count("}")
        if d == 0:
            cur_type = None

    for ln, line in enumerate(lines, 1):
        stripped = line.strip()
        tm = TYPE_RE.match(line)
        if tm:
            pending_type = (tm.group(2), tm.group(1) == "actor")
        fm = FUNC_RE.match(line)
        if fm:
            is_static = bool(re.search(r"\b(static|class)\b", fm.group(2)))
            if func_ctx and func_ctx[-1][0]:
                is_static = True  # static 函数内的嵌套函数继承 static 上下文
            actor_name = None
            for sc in reversed(scopes):
                if sc["actor"]:
                    actor_name = sc["name"]
                    break
            pending_func = (is_static, actor_name)
            # 重复声明：同一类型作用域内相同签名
            if scopes and depth == scopes[-1]["depth"] + 1:
                params = re.sub(r"\s+", " ", fm.group(4)).strip()
                params = re.sub(r"\s*=[^,)]*", "", params)
                sig = f"func {fm.group(3)}({params})"
                seen = scopes[-1]["seen"]
                if sig in seen:
                    err(path, ln, f"重复声明 {sig}（首次在第 {seen[sig]} 行）")
                seen[sig] = ln
        else:
            pm = PROP_RE.match(line)
            if pm and scopes and depth == scopes[-1]["depth"] + 1 and not func_ctx:
                sig = f"prop {pm.group(3)}"
                seen = scopes[-1]["seen"]
                if sig in seen:
                    err(path, ln, f"重复声明 {pm.group(3)}（首次在第 {seen[sig]} 行）")
                seen[sig] = ln

        # actor 实例方法裸调用 static 成员
        if func_ctx and not func_ctx[-1][0] and func_ctx[-1][2]:
            actor_name = func_ctx[-1][2]
            for name in statics_by_type.get(actor_name, ()):
                # 裸调用：前面不是 . 或 Self.，且不是声明本身
                for m in re.finditer(rf"(?<![\w.]){re.escape(name)}\s*\(", line):
                    if "func " in line[:m.start() + len(name)]:
                        continue
                    err(path, ln,
                        f"actor 实例方法裸调用 static 成员 {name}()，须写 Self.{name}()")

        for ch in line:
            if ch == "{":
                if pending_type is not None:
                    scopes.append({"name": pending_type[0], "actor": pending_type[1],
                                   "depth": depth, "seen": {}})
                    pending_type = None
                elif pending_func is not None:
                    func_ctx.append((pending_func[0], depth, pending_func[1]))
                    pending_func = None
                depth += 1
            elif ch == "}":
                depth -= 1
                while scopes and depth <= scopes[-1]["depth"]:
                    scopes.pop()
                while func_ctx and depth <= func_ctx[-1][1]:
                    func_ctx.pop()
        if stripped.endswith(";") and "for " not in line:
            pass  # 分号合法，不报


# ------------------------------------------------------------------ 其他文件
def check_yaml(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    for ln, line in enumerate(text.splitlines(), 1):
        if "\t" in line[:len(line) - len(line.lstrip())]:
            err(path, ln, "YAML 缩进含 Tab")
    try:
        import yaml  # type: ignore
    except ImportError:
        return  # 无 PyYAML 时只做上面的基础检查
    try:
        data = yaml.safe_load(text)
    except Exception as e:  # noqa: BLE001
        err(path, 1, f"YAML 解析失败：{e}")
        return
    if path.parent.name == "workflows" and isinstance(data, dict):
        jobs = data.get("jobs") or {}
        if len(jobs) > 1:
            err(path, 1, f"工作流有 {len(jobs)} 个 job；须单 job 顺序执行，避免取消邮件")
        for job_name, job in jobs.items():
            if isinstance(job, dict) and "strategy" in job:
                err(path, 1, f"job {job_name} 使用了 matrix/strategy 抢跑，须去掉")


def check_notification_budget() -> None:
    """iOS 本地通知 64 条上限：课程+考试+作业预算合计须 ≤56 留余量。"""
    path = ROOT / "Zhike" / "Models" / "FeatureModels.swift"
    if not path.exists():
        return
    text = path.read_text(encoding="utf-8")
    caps = {}
    for name in ("totalCap", "classCap", "examCap", "homeworkCap"):
        m = re.search(rf"static let {name} = (\d+)", text)
        if m:
            caps[name] = int(m.group(1))
    if len(caps) == 4:
        total = caps["classCap"] + caps["examCap"] + caps["homeworkCap"]
        if total > caps["totalCap"] or caps["totalCap"] > 56:
            err(path, 1, f"通知预算超限：合计 {total} / totalCap {caps['totalCap']}"
                         "（iOS 上限64，须留余量≤56）")


def main() -> int:
    check_notification_budget()
    swift_files = sorted(
        p for p in ROOT.rglob("*.swift") if ".git" not in p.parts)
    for p in swift_files:
        check_swift(p)
    for p in sorted(ROOT.rglob("*.yml")) + sorted(ROOT.rglob("*.yaml")):
        if ".git" not in p.parts:
            check_yaml(p)
    for p in sorted(ROOT.rglob("*.xcprivacy")) + sorted(ROOT.rglob("*.plist")):
        if ".git" in p.parts:
            continue
        try:
            plistlib.loads(p.read_bytes())
        except Exception as e:  # noqa: BLE001
            err(p, 1, f"plist 解析失败：{e}")
    for p in sorted(ROOT.rglob("*.json")):
        if ".git" in p.parts:
            continue
        try:
            json.loads(p.read_text(encoding="utf-8"))
        except Exception as e:  # noqa: BLE001
            err(p, 1, f"JSON 解析失败：{e}")

    if errors:
        print(f"precheck 失败（{len(errors)} 处）：")
        for e in errors:
            print("  " + e)
        return 1
    print(f"precheck 通过：{len(swift_files)} 个 Swift 文件 + YAML/plist/JSON 全部正常")
    return 0


if __name__ == "__main__":
    sys.exit(main())
