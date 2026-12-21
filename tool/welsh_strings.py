"""Find every English string a person can see in Vesopa EPOS, Vesopa Go and
the Vesopa back office, and check that the Welsh catalogue covers them.

    python3 tool/welsh_strings.py            # report what is missing
    python3 tool/welsh_strings.py --check    # same, exit 1 if anything is
    python3 tool/welsh_strings.py --dump out.json   # every string found
    python3 tool/welsh_strings.py --build    # write the per-app catalogues

HOW THE WELSH WORKS. None of the three apps had a translation layer, and
wrapping thousands of strings in t() by hand would take weeks. So the
translation happens where the text is shown:

* EPOS and Go: lib/i18n/text.dart is a drop-in `Text` widget (same
  constructors, still const) that looks its string up before drawing it.
  Every file imports it in place of Flutter's Text. Field labels, hints and
  tooltips, which Flutter draws itself, go through tr() at the call site.
* Back office: public/i18n.js translates the page's text nodes and the
  placeholder, title and aria-label attributes as they appear.

Both look the whole string up in the catalogue first. A string built with
interpolation ('Paid ${amount} by card') is kept as a template
('Paid {0} by card') and matched at run time, with {0} etc. standing for
the values, so Welsh can put them in another order.

The master catalogue is shared/welsh/cy.json (English -> Welsh, one entry
per string). --build writes each app's slice of it:
vesopa_epos/lib/i18n/cy.g.dart, vesopa_go/lib/i18n/cy.g.dart and
vesopa_server/public/i18n/cy.js. A string missing from the catalogue simply
shows in English, so nothing breaks, but --check fails CI-style so a gap is
seen.
"""

import html.parser
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOGUE = ROOT / "shared" / "welsh" / "cy.json"

APPS = {
    "epos": {"kind": "dart", "dirs": ["vesopa_epos/lib"],
             "out": "vesopa_epos/lib/i18n/cy.g.dart"},
    "go": {"kind": "dart", "dirs": ["vesopa_go/lib"],
           "out": "vesopa_go/lib/i18n/cy.g.dart"},
    "backoffice": {"kind": "web", "dirs": ["vesopa_server/public"],
                   "out": "vesopa_server/public/i18n/cy.js"},
}

SKIP_PARTS = ("/i18n/", "/vendor/", "/uploads/", "/play-assets/", ".g.dart",
              ".freezed.dart", "/generated/", "firebase_options")
SKIP_FILES = {"sw-v2.js", "cropper.css", "i18n.js"}

# ---------------------------------------------------------------- tokenizer


class Lit:
    """One string literal (adjacent literals already joined)."""

    def __init__(self, parts, start, end):
        self.parts = parts          # list of str or None (None = a value)
        self.start = start
        self.end = end

    def template(self):
        out, n = [], 0
        for p in self.parts:
            if p is None:
                out.append("{%d}" % n)
                n += 1
            else:
                out.append(p)
        return "".join(out), n


_SIMPLE_ESC = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f",
               "v": "\v", "0": "\0"}


def _read_escape(src, i):
    """src[i] is the char after a backslash. Returns (text, next_index)."""
    c = src[i]
    if c in _SIMPLE_ESC:
        return _SIMPLE_ESC[c], i + 1
    if c == "x" and re.match(r"[0-9a-fA-F]{2}", src[i + 1:i + 3]):
        return chr(int(src[i + 1:i + 3], 16)), i + 3
    if c == "u":
        if src[i + 1:i + 2] == "{":
            j = src.index("}", i)
            return chr(int(src[i + 2:j], 16)), j + 1
        if re.match(r"[0-9a-fA-F]{4}", src[i + 1:i + 5]):
            return chr(int(src[i + 1:i + 5], 16)), i + 5
    if c == "\n":
        return "", i + 1
    return c, i + 1


def _skip_braces(src, i, lang):
    """src[i] is just after '${' (or '{'). Returns the index after the
    matching '}', skipping nested strings, comments and braces."""
    depth = 1
    n = len(src)
    while i < n:
        c = src[i]
        if c == "{":
            depth += 1
            i += 1
        elif c == "}":
            depth -= 1
            i += 1
            if depth == 0:
                return i
        elif c in "'\"" or (c == "`" and lang == "js"):
            _, i = _read_string(src, i, lang)
        elif src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            i += 1
    return n


def _read_string(src, i, lang, raw=False):
    """src[i] is the opening quote. Returns (parts, next_index)."""
    n = len(src)
    if lang == "dart" and src.startswith(("'''", '"""'), i):
        q = src[i:i + 3]
    else:
        q = src[i]
    i += len(q)
    parts, buf = [], []
    while i < n:
        if src.startswith(q, i):
            i += len(q)
            break
        c = src[i]
        if len(q) == 1 and c == "\n" and q != "`":
            break  # unterminated: give up on this one
        if c == "\\" and not raw:
            t, i = _read_escape(src, i + 1)
            buf.append(t)
            continue
        if lang == "dart" and c == "$" and not raw:
            if src.startswith("${", i):
                parts.append("".join(buf))
                buf = []
                parts.append(None)
                i = _skip_braces(src, i + 2, lang)
                continue
            m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", src[i + 1:])
            if m:
                parts.append("".join(buf))
                buf = []
                parts.append(None)
                i += 1 + len(m.group(0))
                continue
        if lang == "js" and q == "`" and src.startswith("${", i):
            parts.append("".join(buf))
            buf = []
            parts.append(None)
            i = _skip_braces(src, i + 2, lang)
            continue
        buf.append(c)
        i += 1
    parts.append("".join(buf))
    return [p for p in parts if p != ""], i


_JS_REGEX_BEFORE = set("(,=:[!&|?{};+-*%<>~^")
_JS_REGEX_WORDS = {"return", "typeof", "case", "do", "else", "in", "of",
                   "new", "delete", "void", "throw", "instanceof", "yield",
                   "await"}


def tokenize(src, lang):
    """Yield Lit for every string literal in Dart or JavaScript source."""
    lits = []
    i, n = 0, len(src)
    last_sig = ""      # last significant char, for JS regex detection
    last_word = ""
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if lang == "dart" and c in "rR" and i + 1 < n and src[i + 1] in "'\"" \
                and not (i > 0 and (src[i - 1].isalnum() or src[i - 1] == "_")):
            start = i
            parts, i = _read_string(src, i + 1, lang, raw=True)
            lits.append(Lit(parts, start, i))
            last_sig, last_word = "'", ""
            continue
        if c in "'\"" or (c == "`" and lang == "js"):
            start = i
            parts, i = _read_string(src, i, lang)
            lits.append(Lit(parts, start, i))
            last_sig, last_word = "'", ""
            continue
        if lang == "js" and c == "/":
            if last_sig == "" or last_sig in _JS_REGEX_BEFORE or last_word in _JS_REGEX_WORDS:
                # regex literal
                j = i + 1
                in_class = False
                while j < n and src[j] != "\n":
                    if src[j] == "\\":
                        j += 2
                        continue
                    if src[j] == "[":
                        in_class = True
                    elif src[j] == "]":
                        in_class = False
                    elif src[j] == "/" and not in_class:
                        break
                    j += 1
                j += 1
                while j < n and src[j].isalpha():
                    j += 1
                i = j
                last_sig, last_word = "r", ""
                continue
        if c.isalnum() or c == "_" or c == "$":
            m = re.match(r"[A-Za-z0-9_$]+", src[i:])
            w = m.group(0)
            last_word = w
            last_sig = "a"
            i += len(w)
            continue
        if not c.isspace():
            last_sig = c
            last_word = ""
        i += 1
    # join adjacent literals ('a' 'b')
    joined = []
    for lit in lits:
        if joined and src[joined[-1].end:lit.start].strip() == "" and lang == "dart":
            prev = joined[-1]
            joined[-1] = Lit(prev.parts + lit.parts, prev.start, lit.end)
        else:
            joined.append(lit)
    return joined

# ------------------------------------------------------------------ filters


_WORD = re.compile(r"[A-Za-z]{2,}")
_URLISH = re.compile(r"(://|^www\.|\.(com|co\.uk|net|org|dart|js|json|png|svg|jpg|css|html|php)\b|^/|^\.|@[a-z0-9-]+\.)")
_IDENT = re.compile(r"^[A-Za-z_$][A-Za-z0-9_$.\-:/]*$")
_SQL = re.compile(r"^\s*(SELECT|INSERT|UPDATE|DELETE|CREATE|ALTER|DROP|WITH|PRAGMA|REPLACE)\b", re.I)
_CSSISH = re.compile(r"^[\s#.\w-]*\{|:\s*[\w#-]+;|^(rgba?|hsla?)\(|^\d")
_DATEFMT = re.compile(r"^[dMyHhmsaEL:/\-., ']+$")

_BAD_CONTEXT = re.compile(
    r"(import|export|part|library|debugPrint|print|developer\.log|log|"
    r"console\.(log|warn|error|info|debug)|RegExp|DateFormat|NumberFormat|"
    r"querySelector(All)?|getElementById|getElementsBy\w+|closest|matches|"
    r"setAttribute|getAttribute|removeAttribute|addEventListener|"
    r"removeEventListener|classList\.\w+|fetch|api|apiGet|apiPost|apiPut|"
    r"apiDelete|getItem|setItem|removeItem|createElement|Uri\.parse|"
    r"Uri\.https?|startsWith|endsWith|contains|split|replaceAll|replace|"
    r"getString|setString|getBool|setBool|getInt|setInt|getDouble|setDouble|"
    r"require|Key|ValueKey|PageStorageKey|GlobalObjectKey|MethodChannel|"
    r"EventChannel|invokeMethod|post|get|put|delete|patch|header|headers|"
    r"assert|jsonDecode|jsonEncode|indexOf|includes|Intl\.message|tag)\s*\(\s*$")
_KEY_CONTEXT = re.compile(r"[\[]\s*$")   # map['key']
_CASE_CONTEXT = re.compile(r"\b(case|==|!=|===|!==)\s*$")


_CSS_WORDS = set("""btn ghost primary small center top left right bottom muted
row col card chip pill danger warn ok active hidden flex grid tiny big large
wide block inline secondary outline link icon sm lg xs v2 mono bold open on
off is selected disabled full half auto none solid dashed dotted""".split())


def natural(text):
    """Is this literal text something a person reads?"""
    t = text.strip()
    if not t or not _WORD.search(t):
        return False
    if "\n" in t and len(t) > 400:
        return False
    if _URLISH.search(t) and " " not in t:
        return False
    if _SQL.match(t) or _CSSISH.search(t) or _DATEFMT.match(t):
        return False
    if t.startswith(("<", "{", "[")) and t.endswith((">", "}", "]")):
        return False
    if " " not in t:
        if not _IDENT.match(t):
            # single token with odd characters: keep only if it is a word
            # followed by punctuation ("Saved!", "Total:")
            return bool(re.match(r"^[A-Z][a-zA-Z'’-]+[!?:.…]*$", t))
        if not t[0].isupper():
            return False
        if "_" in t or "." in t or "/" in t or "-" in t[1:] or ":" in t:
            return False
        if re.search(r"[a-z][A-Z]", t):     # camelCase
            return False
        if t.isupper() and len(t) > 4:      # CONSTANT_ish
            return False
        return True
    # several words
    if re.match(r"^[a-z0-9_\-]+( [a-z0-9_\-]+)+$", t) and re.search(r"[a-z]-[a-z]|\d", t) \
            and not re.search(r"\b(the|a|to|of|and|or|in|on|for|is|it)\b", t):
        return False   # a class list such as "btn small ghost v2-guide"
    if all(w in _CSS_WORDS for w in t.split()):
        return False
    if "charset=" in t or re.match(r"^[a-z]+/[a-z0-9.+-]+", t):
        return False
    if re.match(r"^(GET|POST|PUT|DELETE|PATCH)\b", t):
        return False
    if re.match(r"^[a-z0-9_.\-]+( [a-z0-9_.\-]+)+$", t) and "_" in t:
        return False
    if re.match(r"^[\w.-]+\s*(=|:)\s*[\w.'\"-]*$", t):
        return False
    if t.count(";") >= 2 or "=>" in t or "function(" in t or "&&" in t:
        return False
    return True


def context_ok(src, lit, lang):
    before = src[max(0, lit.start - 60):lit.start]
    if _BAD_CONTEXT.search(before) or _KEY_CONTEXT.search(before):
        return False
    after = src[lit.end:lit.end + 3].lstrip()
    if after.startswith(":") and lang in ("dart", "js"):
        # 'key': value in a map literal (but not  cond ? 'a' : 'b')
        line_before = before.rsplit("\n", 1)[-1]
        if not re.search(r"\?\s*$", line_before):
            return False
    if after.startswith("]"):   # map['key']
        return False
    return True


# ------------------------------------------------------------ html in JS

_TAG = re.compile(r"<[^<>]*>")
_ATTR = re.compile(r"\b(placeholder|title|aria-label|alt|data-tip|data-label)\s*=\s*(\"([^\"]*)\"|'([^']*)')")
_ENT = {"&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'",
        "&nbsp;": " ", "&middot;": "·", "&hellip;": "…", "&rsquo;": "’",
        "&mdash;": "—", "&ndash;": "–", "&pound;": "£", "&times;": "×"}


def _unent(s):
    for k, v in _ENT.items():
        s = s.replace(k, v)
    return s


def _norm(s):
    return re.sub(r"\s+", " ", s).strip()


def html_segments(text):
    """Text pieces a browser would show for an HTML fragment (with {n}
    placeholders kept), plus attribute values people see."""
    out = []
    for m in _ATTR.finditer(text):
        v = m.group(3) if m.group(3) is not None else m.group(4)
        out.append(_unent(_norm(v)))
    stripped = re.sub(r"<(script|style)\b.*?</\1>", " ", text, flags=re.S | re.I)
    for seg in _TAG.split(stripped):
        out.append(_unent(_norm(seg)))
    return out


def renumber(t):
    """'{2} of {3}' -> '{0} of {1}' after splitting a template."""
    nums = []

    def sub(m):
        k = m.group(1)
        if k not in nums:
            nums.append(k)
        return "{%d}" % nums.index(k)
    return re.sub(r"\{(\d+)\}", sub, t)


def looks_html(t):
    return bool(re.search(r"</?[a-zA-Z][a-zA-Z0-9-]*(\s[^<>]*)?/?>", t))


class _HTMLText(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out = []
        self.scripts = []
        self._in = []

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style"):
            self._in.append(tag)
        for k, v in attrs:
            if k in ("placeholder", "title", "aria-label", "alt") and v:
                self.out.append(_norm(v))
            if k == "value" and tag == "input" and dict(attrs).get("type") in ("button", "submit"):
                self.out.append(_norm(v or ""))

    def handle_endtag(self, tag):
        if self._in and self._in[-1] == tag:
            self._in.pop()

    def handle_data(self, data):
        if self._in:
            if self._in[-1] == "script":
                self.scripts.append(data)
            return
        self.out.append(_norm(data))

# ------------------------------------------------------------------ driver


def strings_for(app):
    cfg = APPS[app]
    found = {}

    def add(t, where):
        t = t.replace("\u00a0", " ")
        if "{" in t:
            # literal braces that are not our placeholders: skip
            if re.search(r"\{(?!\d+\})|(?<!\{\d)\}", re.sub(r"\{\d+\}", "", t)):
                return
        lit_text = re.sub(r"\{\d+\}", "", t)
        if not natural(lit_text if lit_text.strip() else t):
            return
        if not _WORD.search(lit_text):
            return
        found.setdefault(t, set()).add(where)

    for d in cfg["dirs"]:
        base = ROOT / d
        exts = (".dart",) if cfg["kind"] == "dart" else (".js", ".html")
        for path in sorted(base.rglob("*")):
            if path.suffix not in exts or path.name in SKIP_FILES:
                continue
            rel = path.relative_to(ROOT).as_posix()
            if any(p in "/" + rel for p in SKIP_PARTS):
                continue
            src = path.read_text(encoding="utf-8", errors="replace")
            js_sources = []
            if path.suffix == ".html":
                p = _HTMLText()
                p.feed(src)
                for t in p.out:
                    add(t, rel)
                js_sources = p.scripts
            else:
                js_sources = [src]
            lang = "dart" if path.suffix == ".dart" else "js"
            for code in js_sources:
                for lit in tokenize(code, lang):
                    if not context_ok(code, lit, lang):
                        continue
                    t, nvals = lit.template()
                    if lang == "js" and looks_html(t):
                        for seg in html_segments(t):
                            if seg:
                                add(renumber(seg), rel)
                        continue
                    if lang == "dart":
                        t2 = t
                    else:
                        t2 = _unent(t) if "&" in t else t
                    if t2.strip() != t2 and lang == "js":
                        t2 = t2.strip()
                    add(t2, rel)
    return found


def load_catalogue():
    if CATALOGUE.exists():
        return json.loads(CATALOGUE.read_text(encoding="utf-8"))
    return {}


def _key(s):
    """Look-up key: the string with its outer whitespace trimmed."""
    return s.strip()


def dart_literal(s):
    return "'" + s.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$") \
        .replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + "'"


def build(cat):
    for app, cfg in APPS.items():
        found = strings_for(app)
        exact, templ = {}, {}
        for s in found:
            k = _key(s)
            cy = cat.get(k)
            if not cy or cy == k:
                continue
            (templ if re.search(r"\{\d+\}", k) else exact)[k] = cy
        out = ROOT / cfg["out"]
        out.parent.mkdir(parents=True, exist_ok=True)
        if cfg["kind"] == "dart":
            lines = ["// GENERATED by tool/welsh_strings.py --build from shared/welsh/cy.json.",
                     "// Do not edit by hand: change the catalogue and build again.",
                     "// ignore_for_file: lines_longer_than_80_chars", "",
                     "const Map<String, String> cyExact = {"]
            for k in sorted(exact):
                lines.append("  %s: %s," % (dart_literal(k), dart_literal(exact[k])))
            lines.append("};")
            lines.append("")
            lines.append("const Map<String, String> cyTemplates = {")
            for k in sorted(templ):
                lines.append("  %s: %s," % (dart_literal(k), dart_literal(templ[k])))
            lines.append("};")
            out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
        else:
            body = {"exact": dict(sorted(exact.items())),
                    "templates": dict(sorted(templ.items()))}
            out.write_text(
                "// GENERATED by tool/welsh_strings.py --build from shared/welsh/cy.json.\n"
                "// Do not edit by hand: change the catalogue and build again.\n"
                "window.VESOPA_CY = " + json.dumps(body, ensure_ascii=False, indent=0) + ";\n",
                encoding="utf-8", newline="\n")
        print("%s: %d exact, %d templates -> %s" % (app, len(exact), len(templ), cfg["out"]))


def main(argv):
    cat = load_catalogue()
    if "--dump" in argv:
        dest = argv[argv.index("--dump") + 1]
        allstr = {}
        for app in APPS:
            for s, where in strings_for(app).items():
                e = allstr.setdefault(_key(s), {"apps": set(), "files": set()})
                e["apps"].add(app)
                e["files"].update(where)
        data = {k: {"apps": sorted(v["apps"]), "files": sorted(v["files"])[:3]}
                for k, v in sorted(allstr.items())}
        pathlib.Path(dest).write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
        print("%d strings -> %s" % (len(data), dest))
        return 0
    if "--build" in argv:
        build(cat)
        return 0
    missing_total = 0
    for app in APPS:
        found = strings_for(app)
        missing = sorted({_key(s) for s in found if _key(s) not in cat})
        missing_total += len(missing)
        print("%s: %d strings, %d without Welsh" % (app, len(found), len(missing)))
        for m in missing[:20]:
            print("   ", repr(m))
    if "--check" in argv and missing_total:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
