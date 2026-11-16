#!/usr/bin/env python3
"""
@openasy/ui theme.css -> Sources/OpenAsyMacTheme/OAMacTokens.swift

The Mac colours are never written by hand. This script reads the light and dark values of the `--oa-*` variables
from @openasy/ui (`ui/src/styles/theme.css`, next to this repository or given with `--css`), resolves `var()` and
`color-mix()` (in oklab and srgb, as the browser does), maps them to the roles the kit draws with (`OAMacPalette`,
`OAMacSyntax`) and writes one Swift table with both themes. Roles the web palette has no token for are derived from
tokens with `color-mix()`; the tables below are the whole mapping (see README, Theme).

It also checks contrast: text and code colours must reach WCAG AA (4.5:1) on the surfaces they are drawn on, in
both themes, like the tokens themselves (UI ADR 0001).

Usage: python3 tools/gen-tokens.py [--check] [--css <theme.css>]
"""
import math, os, re, sys

KIT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(KIT, "Sources", "OpenAsyMacTheme", "OAMacTokens.swift")
CSS = os.path.join(KIT, "..", "ui", "src", "styles", "theme.css")
if "--css" in sys.argv:
    CSS = sys.argv[sys.argv.index("--css") + 1]

# Mac role -> CSS expression over the --oa-* tokens: (role, both themes) or (role, light, dark).
PALETTE = [
    # Toolbar, sidebar and status bar: one step further from the content than the canvas. The web top bar is dark in
    # both themes; on the Mac the frame follows the theme, so light uses --oa-subtle and dark the top bar's navy.
    ("chrome", "var(--oa-subtle)", "var(--oa-topbar)"),
    ("bg", "var(--oa-canvas)"),
    ("panel2", "var(--oa-surface)"),
    # Panels sit between the canvas and the surface in light, and one step above the surface in dark
    ("panel", "color-mix(in oklab, var(--oa-surface) 50%, var(--oa-canvas))",
              "color-mix(in oklab, var(--oa-surface) 50%, var(--oa-subtle))"),
    # Behind documents and grids
    ("workspace", "color-mix(in oklab, var(--oa-subtle) 50%, var(--oa-line))", "var(--oa-subtle)"),
    ("field", "var(--oa-surface)"),
    ("border", "var(--oa-line)"),
    ("border2", "var(--oa-line-strong)"),
    ("muted", "var(--oa-fg-subtle)"),
    ("text2", "var(--oa-fg-muted)"),
    ("text", "var(--oa-fg)"),
    ("accent", "var(--oa-accent)"),
    ("accentHover", "var(--oa-accent-hover)"),
    ("accentInk", "var(--oa-accent-contrast)"),
    ("accentText", "var(--oa-accent-text)"),
    ("accentBg", "var(--oa-accent-soft)"),
    # Focus and selection outlines: the web uses the accent itself in --oa-ring; the Mac draws a quieter line
    ("accentLine", "color-mix(in oklab, var(--oa-accent) 45%, var(--oa-surface))"),
    ("ok", "var(--oa-success)"),
    ("warn", "var(--oa-warning)"),
    ("danger", "var(--oa-danger)"),
    ("dangerBg", "var(--oa-danger-soft)"),
    ("warnBg", "var(--oa-warning-soft)"),
    # Sheets and dialogs dim the window: the web has no token, so the shadow colour of each theme at a dialog's strength
    ("overlay", "rgb(17 22 29 / 0.4)", "rgb(0 0 0 / 0.55)"),
]

# Code colours. @openasy/ui has none yet; they come from the chart and status tokens, mixed toward the text colour so
# they read on the editor's surface in both themes.
SYNTAX = [
    ("keyword", "var(--oa-accent-text)"),
    ("type", "color-mix(in oklab, var(--oa-chart-3) 70%, var(--oa-fg))"),
    ("reference", "var(--oa-warning-text)"),
    ("string", "color-mix(in oklab, var(--oa-success) 80%, var(--oa-fg))"),
    ("number", "color-mix(in oklab, var(--oa-chart-4) 80%, var(--oa-fg))"),
    ("comment", "var(--oa-fg-subtle)"),
]

# (role, surfaces): each must reach 4.5:1 on each surface, in both themes
CONTRAST = [(r, ["field", "panel2", "panel", "bg"]) for r in ["text", "text2", "muted", "accentText"]] + \
           [(r, ["field"]) for r, _ in SYNTAX]

NAMED = {"black": (0, 0, 0, 1), "white": (1, 1, 1, 1), "transparent": (0, 0, 0, 0)}


def parse_blocks(css):
    """{"light": {var: expr}, "dark": {...}, "derived": {...}} from the three rule sets of theme.css"""
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    out = {"light": {}, "dark": {}, "derived": {}}
    for sel, body in re.findall(r"([^{}]+)\{([^{}]*)\}", css):
        sel = " ".join(sel.split())
        decls = dict((k.strip(), v.strip()) for k, v in re.findall(r"(--[\w-]+)\s*:\s*([^;]+);", body))
        if "[data-oa-brand]" in sel:
            out["derived"].update(decls)
        elif 'data-theme="dark"' in sel:
            out["dark"].update(decls)
        elif ":root" in sel:
            out["light"].update(decls)
    return out


def theme_vars(blocks, theme):
    v = dict(blocks["light"])  # the dark rule set only overrides
    if theme == "dark":
        v.update(blocks["dark"])
    v.update(blocks["derived"])
    return v


def split_args(s):
    depth, cur, parts = 0, "", []
    for ch in s:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append(cur.strip())
            cur = ""
        else:
            cur += ch
    parts.append(cur.strip())
    return parts


def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def linear_to_srgb(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def to_oklab(rgb):
    r, g, b = (srgb_to_linear(x) for x in rgb)
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l, m, s = (math.copysign(abs(x) ** (1 / 3), x) for x in (l, m, s))
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


def from_oklab(lab):
    L, a, b = lab
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    bb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    return tuple(min(1.0, max(0.0, linear_to_srgb(x))) for x in (r, g, bb))


def mix(space, c1, p1, c2, p2):
    """CSS color-mix with premultiplied alpha; p1 + p2 = 1"""
    a = c1[3] * p1 + c2[3] * p2
    if a == 0:
        return (0, 0, 0, 0)
    if space == "oklab":
        x, y = to_oklab(c1[:3]), to_oklab(c2[:3])
        m = tuple((x[i] * c1[3] * p1 + y[i] * c2[3] * p2) / a for i in range(3))
        return from_oklab(m) + (a,)
    if space == "srgb":
        return tuple((c1[i] * c1[3] * p1 + c2[i] * c2[3] * p2) / a for i in range(3)) + (a,)
    sys.exit(f"color-mix: unsupported space {space}")


def resolve(expr, vars_, depth=0):
    """CSS colour expression -> (r, g, b, a), each 0 to 1"""
    if depth > 20:
        sys.exit(f"cycle in {expr}")
    e = expr.strip()
    m = re.fullmatch(r"var\((--[\w-]+)\)", e)
    if m:
        if m.group(1) not in vars_:
            sys.exit(f"unknown token {m.group(1)}")
        return resolve(vars_[m.group(1)], vars_, depth + 1)
    if e in NAMED:
        return NAMED[e]
    m = re.fullmatch(r"#([0-9a-fA-F]{3,8})", e)
    if m:
        h = m.group(1)
        if len(h) in (3, 4):
            h = "".join(c * 2 for c in h)
        a = int(h[6:8], 16) / 255 if len(h) == 8 else 1.0
        return (int(h[0:2], 16) / 255, int(h[2:4], 16) / 255, int(h[4:6], 16) / 255, a)
    m = re.fullmatch(r"rgba?\(\s*([\d.]+)[\s,]+([\d.]+)[\s,]+([\d.]+)(?:\s*[/,]\s*([\d.]+%?))?\s*\)", e)
    if m:
        a = m.group(4)
        a = 1.0 if a is None else (float(a[:-1]) / 100 if a.endswith("%") else float(a))
        return (float(m.group(1)) / 255, float(m.group(2)) / 255, float(m.group(3)) / 255, a)
    m = re.fullmatch(r"color-mix\((.*)\)", e, re.S)
    if m:
        parts = split_args(m.group(1))
        space = parts[0].replace("in", "", 1).strip()

        def stop(s):
            pm = re.match(r"(.*?)\s+([\d.]+)%$", s.strip())
            if pm:
                return resolve(pm.group(1), vars_, depth + 1), float(pm.group(2)) / 100
            return resolve(s, vars_, depth + 1), None

        (c1, p1), (c2, p2) = stop(parts[1]), stop(parts[2])
        if p1 is None and p2 is None:
            p1 = p2 = 0.5
        elif p1 is None:
            p1 = 1 - p2
        elif p2 is None:
            p2 = 1 - p1
        return mix(space, c1, p1, c2, p2)
    sys.exit(f"cannot read colour: {expr}")


def argb(c):
    r, g, b, a = (int(round(x * 255)) for x in c)
    return f"0x{a:02X}{r:02X}{g:02X}{b:02X}"


def luminance(c):
    r, g, b = (srgb_to_linear(x) for x in c[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(fg, bg):
    l1, l2 = sorted((luminance(fg), luminance(bg)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)


def colours(blocks, theme):
    v = theme_vars(blocks, theme)
    pick = lambda row: row[1] if len(row) == 2 or theme == "light" else row[2]
    pal = {row[0]: resolve(pick(row), v) for row in PALETTE}
    syn = {row[0]: resolve(row[1], v) for row in SYNTAX}
    return pal, syn


def render(blocks):
    themes = {t: colours(blocks, t) for t in ("light", "dark")}
    problems = []
    for t, (pal, syn) in themes.items():
        both = {**pal, **syn}
        for role, surfaces in CONTRAST:
            for s in surfaces:
                r = contrast(both[role], pal[s])
                if r < 4.5:
                    problems.append(f"{t}: {role} on {s} is {r:.2f}:1, under 4.5:1")

    def palette(t):
        pal, _ = themes[t]
        return "OAMacPalette(" + ", ".join(f"{row[0]}: {argb(pal[row[0]])}" for row in PALETTE) + ")"

    def syntax(t):
        _, syn = themes[t]
        return "OAMacSyntax(" + ", ".join(f"{k}: {argb(syn[k])}" for k, _ in SYNTAX) + ")"

    lines = [
        "// Generated from @openasy/ui src/styles/theme.css by tools/gen-tokens.py. Do not edit by hand.",
        "import Foundation",
        "",
        "public extension OAMacTheme {",
        "    /// OpenAsy's light and dark themes (0xAARRGGBB), from the same tokens as the web products",
        "    static let openasy = OAMacTheme(",
        '        id: "openasy",',
        f"        dark: {palette('dark')},",
        f"        light: {palette('light')},",
        f"        darkSyntax: {syntax('dark')},",
        f"        lightSyntax: {syntax('light')}",
        "    )",
        "}",
    ]
    return "\n".join(lines) + "\n", problems


def main():
    if not os.path.exists(CSS):
        if "--check" in sys.argv:
            print(f"theme.css not found at {CSS}: generated colours not checked (clone openasy/ui next to this repository)")
            return
        sys.exit(f"theme.css not found at {CSS}: clone openasy/ui next to this repository or pass --css")
    text, problems = render(parse_blocks(open(CSS, encoding="utf-8").read()))
    if problems:
        sys.exit("contrast:\n  " + "\n  ".join(problems))
    if "--check" in sys.argv:
        cur = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if cur != text:
            sys.exit("OAMacTokens.swift is out of date: python3 tools/gen-tokens.py")
        print("OAMacTokens.swift is up to date")
        return
    open(OUT, "w", encoding="utf-8").write(text)
    print(f"{os.path.relpath(CSS, KIT)} -> {os.path.relpath(OUT, KIT)}")


if __name__ == "__main__":
    main()
