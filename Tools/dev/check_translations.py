#!/usr/bin/env python3
"""Checks Resources/<language>.lproj/Localizable.strings against the text in the code.

Usage: Tools/dev/check_translations.py [--missing FILE]   (--missing writes the untranslated keys as a JSON list)

SwiftUI's own keys come from the compiler (it is asked for them with -emit-localized-strings, in a scratch build);
the keys of tr("...") and trKnown("...") are read from the source. Fails when a key has no translation, when a
translation's %@, %lld and so on can't take the key's values, or when a file has a key twice.
Keys that no code uses any more are listed, without failing.
"""
import glob, json, os, re, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SPEC = re.compile(r"%(?:(\d+)\$)?(@|lld|llu|lf|ld|d|(?:\.\d+)?f)")
# Raw values shown through trKnown(variable): enums whose raw value is also stored or compared.
RAW_ENUMS = {
    "Sources/CueScreens/UI/Style.swift": ["SidebarMode", "Tool", "Mode", "InspectorFocus", "BroadcastPage", "EngineerPage", "EditTab", "Bottom"],
    "Sources/CueScreens/UI/Clock.swift": ["Group", "Kind"],
    "Sources/CueScreens/UI/MediaBin.swift": ["Kind"],
    "Sources/CueScreens/Model/ChangeLog.swift": ["Who"],
    "Sources/CueScreens/Model/Models.swift": ["Section"],
    "Sources/CueScreens/Output/Broadcast.swift": ["Destination"],
}
# Other text shown through trKnown() or trStatus() that the code only holds as a variable.
KNOWN = ["Off", "Listening on %@", "Starting on %@", "Waiting for the network: %@", "No MIDI sources", "Audio",
         "1 playlist", "%@ playlists", "1 presentation", "%@ presentations",
         "Show {mode}", "look", "stage layout", "canvas", "screen", "a look", "a stage layout", "a canvas", "a screen"]


def literals(text):
    """(start, end, contents) of every string literal, the ones inside \\( ) too."""
    out, n = [], len(text)

    def code(i, closing):
        depth = 0
        while i < n:
            if text.startswith("//", i):
                j = text.find("\n", i); i = n if j < 0 else j
            elif text.startswith("/*", i):
                i = text.find("*/", i) + 2
            elif text[i] == "#" and re.match(r'#+"', text[i:i + 4]):
                h = re.match(r"#+", text[i:]).group(); i = text.find('"' + h, i + len(h) + 1) + 1 + len(h)
            elif text[i] == '"':
                i = string(i)
            elif text[i] == "(":
                depth += 1; i += 1
            elif text[i] == ")":
                if closing and depth == 0: return i + 1
                depth -= 1; i += 1
            else:
                i += 1
        return i

    def string(i):
        s, q = i, '"""' if text.startswith('"""', i) else '"'
        i += len(q)
        while i < n and not text.startswith(q, i):
            if text.startswith("\\(", i): i = code(i + 2, True)
            elif text[i] == "\\": i += 2
            else: i += 1
        out.append((s, i + len(q), text[s + len(q):i]))
        return i + len(q)

    code(0, False)
    return sorted(out)


def key_of(body):
    """The key tr() makes from a literal: each \\( ) is %@, escapes are what they stand for."""
    out, i = "", 0
    while i < len(body):
        if body.startswith("\\(", i):
            depth, j = 1, i + 2
            inner = [(a, b) for a, b, _ in literals(body[i + 2:])]
            while depth:
                hop = next((b for a, b in inner if a == j - i - 2), None)
                if hop: j = i + 2 + hop; continue
                depth += {"(": 1, ")": -1}.get(body[j], 0); j += 1
            out += "%@"; i = j
        elif body[i] == "\\":
            m = re.match(r"\\u\{([0-9A-Fa-f]+)\}", body[i:])
            if m: out += chr(int(m.group(1), 16)); i += m.end()
            else: out += {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'"}[body[i + 1]]; i += 2
        else:
            out += body[i]; i += 1
    return out


def source_keys():
    keys = {k: "known" for k in KNOWN}
    for f in glob.glob(ROOT + "/Sources/CueScreens/**/*.swift", recursive=True):
        if "/SelfTests/" in f: continue
        text = open(f, encoding="utf-8").read()
        for a, end, body in literals(text):
            if not re.search(r"\btr(Known)?\($", text[max(0, a - 9):a]): continue
            meaning = re.match(r', meaning: "([^"]+)"', text[end:])
            keys[key_of(body) + (f" {{{meaning.group(1)}}}" if meaning else "")] = os.path.relpath(f, ROOT)
        rel = os.path.relpath(f, ROOT)
        for name in RAW_ENUMS.get(rel, []):
            for m in re.finditer(r"enum " + name + r": String[^{]*\{(.*?)(?:\n\s*(?:var|static|/)|\}\n)", text, re.S):
                for v in re.findall(r'\w+ = "([^"]+)"', m.group(1)): keys[v] = rel
        if rel.endswith("RemotePage.swift"):
            block = text.split("private static let words = [", 1)[1].split("\n    ]", 1)[0]
            for _, _, body in literals(block): keys[body] = rel
    return keys


def compiler_keys():
    with tempfile.TemporaryDirectory() as d:
        scratch = os.environ.get("TRANSLATIONS_BUILD", os.path.join(ROOT, ".build", "translations"))
        out = os.path.join(d, "strings"); os.mkdir(out)
        # The flags change with the folder, so everything is compiled and every file's keys come out.
        r = subprocess.run(["swift", "build", "--package-path", ROOT, "--scratch-path", scratch, "--product", "CueScreens",
                            "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", out],
                           capture_output=True, text=True)
        if r.returncode: sys.exit(r.stdout + r.stderr)
        keys = {}
        for f in glob.glob(out + "/*.stringsdata"):
            d2 = json.load(open(f, encoding="utf-8"))
            if "/SelfTests/" in d2["source"]: continue
            for entries in d2["tables"].values():
                for e in entries: keys[e["key"]] = os.path.relpath(d2["source"], ROOT)
        if not keys: sys.exit("The compiler exported no text; nothing was checked.")
        return keys


def read_strings(path):
    text = re.sub(r"/\*.*?\*/", "", open(path, encoding="utf-8").read(), flags=re.S)
    unescape = lambda s: re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s)
    pairs = [(unescape(a), unescape(b)) for a, b in re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', text, flags=re.M)]
    seen, twice = {}, []
    for k, v in pairs:
        if k in seen: twice.append(k)
        seen[k] = v
    return seen, twice


def values(s):
    """Position -> kind of value for each %@, %lld... in a format."""
    out, n = {}, 0
    for pos, kind in SPEC.findall(s):
        if not pos: n += 1
        out.setdefault(int(pos) if pos else n, set()).add("f" if kind.endswith("f") else kind)
    return out


def needs_words(key):
    return re.search(r"[A-Za-z]{2}", SPEC.sub("", key)) is not None


def main():
    compiled = compiler_keys()
    keys = {**source_keys(), **compiled}
    keys = {k: f for k, f in keys.items() if needs_words(k)}
    failed = False
    for path in sorted(glob.glob(ROOT + "/Resources/*.lproj/Localizable.strings")):
        lang = os.path.basename(os.path.dirname(path))[:-6]
        if lang == "en": continue
        have, twice = read_strings(path)
        missing = sorted(k for k in keys if k not in have)
        wrong = [k for k in have if k in keys and any(values(k).get(p) != kinds for p, kinds in values(have[k]).items())]
        # Leaving a value out needs numbered ones, or the later values land in the wrong places.
        wrong += [k for k in have if k in keys and len(values(have[k])) < len(values(k)) and re.search(r"%(@|l)", have[k])
                  and values(k).keys() != values(have[k]).keys() and max(values(have[k]), default=0) < 1]
        unused = sorted(k for k in have if k not in keys)
        print(f"{lang}: {len(keys) - len(missing)} of {len(keys)} translated, {len(unused)} unused")
        for title, items in (("missing", missing), ("wrong values", wrong), ("twice", twice), ("unused", unused)):
            for k in items[:40]: print(f"  {title}: {k!r}  {keys.get(k, '')}")
        failed = failed or bool(missing or wrong or twice)
        if "--missing" in sys.argv:
            json.dump(missing, open(sys.argv[sys.argv.index("--missing") + 1], "w"), ensure_ascii=False, indent=0)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
