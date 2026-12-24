#!/usr/bin/env python3
"""Every text key the app uses exists in each language, none is unused, and placeholders agree."""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LANGUAGES = ("en", "bn")


def used_keys():
    source = "\n".join(p.read_text() for d in ("App", "Core") for p in sorted((ROOT / d).rglob("*.swift")))
    keys = set(re.findall(r'\btr\("([a-z0-9_]+)"[,)]', source))
    keys |= set(re.findall(r'"(api_error_[a-z0-9_]+)"', source))
    keys |= {key + form for key in re.findall(r'plural\("([a-z0-9_]+)"', source) for form in ("_one", "_other")}
    # Keys made from enum values (L10n.text).
    raw = r'case \w+ = "(\w+)"'
    keys |= {"auth_error_" + v for v in re.findall(raw, (ROOT / "Core/Auth/AuthValidator.swift").read_text())}
    keys |= {"auth_notice_" + v for v in re.findall(raw, (ROOT / "Core/Auth/AuthFlow.swift").read_text())}
    return keys - {"auth_notice_session_expired"}


def main():
    used, tables, problems = used_keys(), {}, []
    for language in LANGUAGES:
        text = (ROOT / f"App/Resources/{language}.lproj/Localizable.strings").read_text()
        pairs = re.findall(r'^"(\w+)" = "((?:[^"\\]|\\.)*)";$', text, re.M)
        tables[language] = dict(pairs)
        if len(pairs) != text.count("\n") - 1 or len(pairs) != len(tables[language]):
            problems.append(f"{language}: a line that is not one text, or a key twice")
        problems += [f"{language}: missing {key}" for key in sorted(used - tables[language].keys())]
        problems += [f"{language}: unused {key}" for key in sorted(tables[language].keys() - used)]
    for key in sorted(used):
        forms = {tuple(sorted(re.findall(r"%(?:\d\$)?(?:@|ld)", t.get(key, "")))) for t in tables.values()}
        if len(forms) > 1:
            problems.append(f"{key}: placeholders differ between languages")
    print("\n".join(problems) or f"{len(used)} texts in {len(LANGUAGES)} languages")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
