#!/usr/bin/env python3
"""The kit's texts: the same keys and the same format arguments (%s, %d) in all 11 languages; plurals need "other"."""
import json, os, re, sys
D = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Sources", "OpenAsyMacStrings", "Resources", "Strings")
LANGS = ["en", "tr", "de", "es", "fr", "pt-BR", "it", "nl", "ru", "ja", "ko"]
fmt = lambda s: sorted(re.findall(r"%(?:\d+\$)?[sd]", s if isinstance(s, str) else s.get("other", "")))
src = json.load(open(os.path.join(D, "en.json"), encoding="utf-8"))
for l in LANGS:
    t = json.load(open(os.path.join(D, f"{l}.json"), encoding="utf-8"))
    if set(t) != set(src):
        sys.exit(f"{l}: keys differ from en: {sorted(set(src) ^ set(t))[:8]}")
    for k in src:
        if fmt(t[k]) != fmt(src[k]):
            sys.exit(f"{l}:{k}: format arguments differ")
        if isinstance(t[k], dict) and "other" not in t[k]:
            sys.exit(f"{l}:{k}: plural without other")
print(f"kit texts: {len(src)} keys, {len(LANGS)} languages")
