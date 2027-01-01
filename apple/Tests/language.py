"""Every Chinese text in the Swift code must have an entry in Localizable.xcstrings, in every language.
Run from anywhere: python3 apple/Tests/language.py"""
import json, pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
languages = {"zh-Hans", "zh-Hant", "en", "ja"}
chinese = re.compile("[\u3000-\u9fff\uff00-\uffef]")
hole = re.compile(r"%(?:\d\$)?@")
wrong = []


def values(path):
    table = {}
    for key, entry in json.loads((root / path).read_text("utf-8"))["strings"].items():
        table[key] = {l: v["stringUnit"]["value"] for l, v in entry["localizations"].items()}
        if set(table[key]) != languages or not all(v.strip() for v in table[key].values()):
            wrong.append(f"{path}: not in every language: {key}")
    return table


texts = values("Shared/Localizable.xcstrings")
for key, all_ in texts.items():
    if all_["zh-Hans"] != key:
        wrong.append(f"the Chinese text is not the key: {key}")
    for language, text in all_.items():
        if len(hole.findall(text)) != len(hole.findall(key)):
            wrong.append(f"{language} does not take the same values: {key}")

used = set()
for file in sorted(f for d in ("Shared", "Watch", "Phone") for f in (root / d).glob("*.swift")):
    for line in file.read_text("utf-8").splitlines():
        if line.lstrip().startswith("//"):
            continue
        used |= {t for t in re.findall(r'"((?:[^"\\]|\\.)*)"', line) if chinese.search(t)}
wrong += [f"no translation: {t}" for t in sorted(used - set(texts))]
wrong += [f"not used any more: {t}" for t in sorted(set(texts) - used)]

prompts = values("Watch/InfoPlist.xcstrings")
project = (root / "project.yml").read_text("utf-8")
wrong += [f"permission prompt without translation: {k}" for k in re.findall(r"NS\w+UsageDescription", project) if k not in prompts]

print("\n".join("FAIL " + w for w in wrong) or f"ok   {len(texts)} texts in {len(languages)} languages")
sys.exit(bool(wrong))
