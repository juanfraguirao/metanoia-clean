#!/bin/bash
# Verifies:
#  - every L("key") used in code exists in both languages (any table; .strings or .stringsdict),
#  - en/es have the same keys per table,
#  - printf-style format specifiers (%@, %lld, %1$@ …) match between en and es for every key
#    (for .stringsdict: every plural variant of every key, both languages),
#  - no key is defined twice across tables.
cd "$(dirname "$0")/../Sources/MetanoiaClean"
used=$( { grep -rhoE --exclude=Localization.swift 'L\("[^"]+"' . | sed 's/L("//;s/"$//'; grep -rhoE '"junk\.[A-Za-z.]+"|"group\.(cleanup|space|apps|protection|speed)"|"sidebar\.madeBy"' App Features | tr -d '"'; } | sort -u)
sidebar=$(grep -oE '^ +case .*' App/SidebarItem.swift | head -2 | tr -d ' ' | sed 's/case//' | tr ',' '\n' | sed 's/^/sidebar./')

keys_file=$(mktemp); trap 'rm -f "$keys_file"' EXIT
python3 -I - "$keys_file" <<'PY'
import glob, os, plistlib, re, sys
from collections import Counter

root = "Resources"
spec_re = re.compile(r'%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaA]')
line_re = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')

def specs(s): return sorted(spec_re.findall(s.replace("%%", "")))

def load_strings(path):
    out = {}
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            m = line_re.match(line)
            if m: out[m.group(1)] = (m.group(2), [])
    return out

def load_dict(path):
    """key -> (reference string, [plural variants]); the reference is the `other` form."""
    out = {}
    if not os.path.exists(path): return out
    plist = plistlib.load(open(path, "rb"))
    for key, entry in plist.items():
        variants, other = [], entry.get("NSStringLocalizedFormatKey", "")
        for v in entry.values():
            if isinstance(v, dict):   # plural/width variable
                variants += [x for kk, x in v.items() if isinstance(x, str) and not kk.startswith("NSStringFormat")]
                other = v.get("other", other)
        out[key] = (other, variants)
    return out

rc = 0
all_keys = []
tables = sorted({os.path.splitext(os.path.basename(p))[0]
                 for p in glob.glob(f"{root}/*.lproj/*.strings") + glob.glob(f"{root}/*.lproj/*.stringsdict")})
for t in tables:
    langs = {}
    for lang in ("en", "es"):
        d = load_strings(f"{root}/{lang}.lproj/{t}.strings")
        dd = load_dict(f"{root}/{lang}.lproj/{t}.stringsdict")
        both = set(d) & set(dd)
        if both:
            print(f"key in .strings and .stringsdict ({lang}/{t}): {sorted(both)}"); rc = 1
        d.update(dd)
        langs[lang] = d
    en, es = langs["en"], langs["es"]
    if set(en) != set(es):
        print(f"en/es keys differ in {t}:")
        for k in sorted(set(en) - set(es)): print(f"  only en: {k}")
        for k in sorted(set(es) - set(en)): print(f"  only es: {k}")
        rc = 1
    for k in sorted(set(en) & set(es)):
        (eo, ev), (so, sv) = en[k], es[k]
        if specs(eo) != specs(so):
            print(f"format specifiers differ for '{k}' in {t}: en {specs(eo)} vs es {specs(so)}"); rc = 1
        # Plural variants may drop the number ("One file") but must not add specifiers the `other` form lacks.
        for lang, other, variants in (("en", eo, ev), ("es", so, sv)):
            for v in variants:
                if Counter(specs(v)) - Counter(specs(other)):
                    print(f"plural variant of '{k}' ({lang}/{t}) has extra specifiers: {v!r}"); rc = 1
    all_keys += sorted(en)

dups = [k for k, n in Counter(all_keys).items() if n > 1]
if dups:
    print("duplicate keys across tables:"); [print(" ", k) for k in sorted(dups)]; rc = 1
open(sys.argv[1], "w").write("\n".join(sorted(set(all_keys))) + "\n")
sys.exit(rc)
PY
rc=$?
for k in $used $sidebar; do grep -qxF "$k" "$keys_file" || { echo "missing key: $k"; rc=1; }; done
[ $rc -eq 0 ] && echo "strings OK ($(grep -vc '^$' "$keys_file") keys)"
exit $rc
