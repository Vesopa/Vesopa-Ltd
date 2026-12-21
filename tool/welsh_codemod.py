"""One-off: wire a Flutter app's source to its Welsh layer (lib/i18n/i18n.dart).

    python3 tool/welsh_codemod.py vesopa_epos
    python3 tool/welsh_codemod.py vesopa_go

Safe to run again: files already done are left alone.

1. Every file under lib/ that imports Flutter's material, widgets or
   cupertino library gets `hide Text` on that import and imports the app's
   i18n.dart, whose Text is a drop-in that translates (see that file).
2. String literals that Flutter draws itself, not through Text (labelText,
   hintText, helperText, errorText, prefixText, suffixText, counterText,
   tooltip, semanticLabel, Tab text, Tooltip message), are wrapped in tr().
   tr() is not a constant, so any `const` keyword around such a call is
   removed. A literal inside a `const` declaration (static const x = ...)
   is left as it is: changing the declaration could break other constants.
"""

import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import welsh_strings as ws  # noqa: E402

ROOT = ws.ROOT
FLUTTER_IMPORT = re.compile(
    r"^import\s+'package:flutter/(material|widgets|cupertino)\.dart'\s*([^;]*);", re.M)
PARAMS = ("labelText", "hintText", "helperText", "errorText", "prefixText",
          "suffixText", "counterText", "tooltip", "semanticLabel")


def code_mask(src):
    """For each char: True if it is code (not inside a string or comment).
    Also returns the list of string literal spans."""
    mask = [True] * len(src)
    spans = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                mask[k] = False
            i = j
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                mask[k] = False
            i = j
            continue
        raw = c in "rR" and i + 1 < n and src[i + 1] in "'\"" and not (i > 0 and (src[i - 1].isalnum() or src[i - 1] == "_"))
        if raw or c in "'\"":
            start = i
            _, j = ws._read_string(src, i + 1 if raw else i, "dart", raw=raw)
            for k in range(start, j):
                mask[k] = False
            spans.append((start, j))
            i = j
            continue
        i += 1
    return mask, spans


def bracket_pairs(src, mask):
    pairs = {}
    stack = []
    for i, c in enumerate(src):
        if not mask[i]:
            continue
        if c in "([{":
            stack.append(i)
        elif c in ")]}":
            if stack:
                pairs[stack.pop()] = i
    return pairs


def enclosing_opens(pairs, pos):
    return sorted((o for o, cl in pairs.items() if o < pos < cl), reverse=True)


_CONST_BEFORE_CALL = re.compile(r"\bconst\s+((?:[A-Za-z_]\w*\.)?[A-Za-z_]\w*(?:<[^()<>]*(?:<[^()<>]*>[^()<>]*)*>)?(?:\.[A-Za-z_]\w*)?)\s*$")
_CONST_BEFORE_COLL = re.compile(r"\bconst\s*(<[^\[\]{}]*>)?\s*$")
_CONST_DECL = re.compile(r"\b(static\s+)?const\s+[\w<>?, ]*\b\w+\s*=\s*(const\s+)?[\w.<>, ]*\s*$")


def unconst(src, pos, pairs):
    """Remove `const` keywords that make the expression around pos constant.
    Returns (new_src, ok). ok False if pos sits in a const declaration."""
    removals = []
    opens = enclosing_opens(pairs, pos)
    for o in opens:
        before = src[max(0, o - 200):o]
        if src[o] == "(":
            m = _CONST_BEFORE_CALL.search(before)
            if m:
                removals.append(o - len(before) + m.start())
        else:
            m = _CONST_BEFORE_COLL.search(before)
            if m:
                removals.append(o - len(before) + m.start())
    top = opens[-1] if opens else pos
    stmt_before = src[max(0, top - 200):top]
    if _CONST_DECL.search(stmt_before):
        return src, False
    for r in sorted(set(removals), reverse=True):
        assert src.startswith("const", r)
        end = r + 5
        while end < len(src) and src[end] == " ":
            end += 1
        src = src[:r] + src[end:]
    return src, True


def wrap_params(src):
    changed = 0
    skipped = 0
    while True:
        mask, spans = code_mask(src)
        pairs = bracket_pairs(src, mask)
        target = None
        for (s, e) in spans:
            before = src[max(0, s - 80):s]
            m = re.search(r"\b(%s)\s*:\s*$" % "|".join(PARAMS), before)
            is_tab = re.search(r"\bTab\(\s*(?:[^()]*,\s*)?text\s*:\s*$", before)
            is_tip = re.search(r"\bTooltip\(\s*(?:[^()]*,\s*)?message\s*:\s*$", before)
            if not (m or is_tab or is_tip):
                continue
            if re.search(r"tr\(\s*$", before):
                continue
            lit = src[s:e]
            # skip a literal that is only a value: '$x' or '${x}'
            if re.fullmatch(r"r?['\"]\$\{?[\w.!?()]+\}?['\"]", lit):
                continue
            if not ws._WORD.search(lit):
                continue
            # extend over adjacent literals ('a' 'b')
            e2 = e
            for (s2, e3) in spans:
                if s2 >= e2 and src[e2:s2].strip() == "":
                    e2 = e3
            target = (s, e2)
            break
        if not target:
            break
        s, e = target
        new, ok = unconst(src, s, pairs)
        if not ok:
            # mark so we do not look at it again
            src = src[:s] + "/*cy-skip*/" + src[s:]
            skipped += 1
            continue
        shift = len(src) - len(new)
        s -= shift
        e -= shift
        src = new[:s] + "tr(" + new[s:e] + ")" + new[e:]
        changed += 1
    src = src.replace("/*cy-skip*/", "")
    return src, changed, skipped


def do_imports(src, pkg, rel):
    if "/i18n/i18n.dart'" in src:
        return src, False
    found = False

    def sub(m):
        nonlocal found
        clause = m.group(2).strip()
        if clause.startswith("as ") or clause.startswith("deferred"):
            return m.group(0)
        if re.search(r"\bshow\b", clause):
            if not re.search(r"\bText\b", clause):
                return m.group(0)
            found = True
            parts = re.sub(r"\bText\s*,\s*|,\s*\bText\b", "", clause)
            return "import 'package:flutter/%s.dart' %s;" % (m.group(1), parts)
        found = True
        if re.search(r"\bhide\b", clause):
            if re.search(r"\bText\b", clause):
                return m.group(0)
            return "import 'package:flutter/%s.dart' %s, Text;" % (m.group(1), clause)
        return "import 'package:flutter/%s.dart' hide Text;" % m.group(1)

    new = FLUTTER_IMPORT.sub(sub, src)
    if not found:
        return src, False
    # add our import after the last import line
    imports = list(re.finditer(r"^import\s+[^;]+;\s*$", new, re.M))
    line = "import 'package:%s/i18n/i18n.dart';" % pkg
    at = imports[-1].end()
    new = new[:at] + "\n" + line + new[at:]
    return new, True


def main(app):
    base = ROOT / app
    pkg = re.search(r"^name:\s*(\S+)", (base / "pubspec.yaml").read_text(), re.M).group(1)
    n_imp = n_wrap = n_skip = 0
    for path in sorted((base / "lib").rglob("*.dart")):
        rel = path.relative_to(base).as_posix()
        if rel.startswith("lib/i18n/") or rel.endswith(".g.dart"):
            continue
        src = path.read_text(encoding="utf-8")
        new, imp = do_imports(src, pkg, rel)
        wrapped = skipped = 0
        if imp or "/i18n/i18n.dart'" in new:
            new, wrapped, skipped = wrap_params(new)
        if new != src:
            path.write_text(new, encoding="utf-8")
        n_imp += imp
        n_wrap += wrapped
        n_skip += skipped
    print("%s: imports in %d files, %d strings wrapped in tr(), %d left (const declarations)" % (app, n_imp, n_wrap, n_skip))


if __name__ == "__main__":
    main(sys.argv[1])
