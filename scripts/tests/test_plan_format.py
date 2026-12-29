"""docs/PLAN-FORMAT.md lists every field the app decodes. Run: python3 -m unittest discover -s scripts/tests

The Swift sources are read as text: a type's keys are its CodingKeys when it has them, else its stored
properties, which is what the compiler's decoder uses.
"""
from __future__ import annotations

import copy
import json
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import plan_format  # noqa: E402
import plan_schema  # noqa: E402

# Comments and string literals, so a brace inside one does not count.
NOISE = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)


def strip(source: str) -> str:
    return NOISE.sub(lambda m: '""' if m.group(0).startswith('"') else "", source)


def body(source: str, opening: int) -> str:
    depth = 0
    for index in range(opening, len(source)):
        depth += {"{": 1, "}": -1}.get(source[index], 0)
        if depth == 0:
            return source[opening + 1:index]
    raise ValueError("unbalanced braces")


def top_level(text: str) -> list[str]:
    """The lines of a type's body that are not inside a method, a computed property or a nested type."""
    lines, depth = [], 0
    for line in text.split("\n"):
        if depth == 0:
            lines.append(line)
        depth += line.count("{") - line.count("}")
    return lines


def split(text: str) -> list[str]:
    """At the commas that are not inside brackets."""
    parts, depth, current = [], 0, ""
    for character in text:
        depth += {"(": 1, "[": 1, "<": 1, ")": -1, "]": -1, ">": -1}.get(character, 0)
        if character == "," and depth <= 0:
            parts.append(current)
            current = ""
        else:
            current += character
    return parts + [current]


DECLARATION = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public\s+|internal\s+)?(?:private\(set\)\s+)?(?:var|let)\s+(.+)$")


def stored(text: str) -> dict[str, str]:
    """name -> type (empty when the line leaves it to be inferred)."""
    found: dict[str, str] = {}
    for line in top_level(text):
        match = DECLARATION.match(line)
        if not match:
            continue
        rest = match.group(1).strip()
        # A brace with no `=` before it is a computed property, unless it only observes a stored one.
        if "{" in rest and "=" not in rest.split("{")[0] and not re.search(r"\{\s*(didSet|willSet)", rest):
            continue
        for part in split(rest.split("{")[0]):
            name = re.match(r"\s*`?(\w+)`?\s*(?::\s*([^=]+))?", part)
            if name:
                found[name.group(1)] = (name.group(2) or "").strip()
    return found


def coding_keys(text: str) -> dict[str, str] | None:
    """key in the file -> property name, when the type names its keys."""
    opening = re.search(r"enum CodingKeys\b[^{]*\{", text)
    if not opening:
        return None
    keys: dict[str, str] = {}
    for cases in re.findall(r"\bcase\s+([^\n;}]+)(?:\n(?!\s*case\b)\s*([^\n;}]+))?", body(text, opening.end() - 1)):
        for part in split(" ".join(cases)):
            name, _, raw = part.partition("=")
            if name.strip():
                keys[raw.strip().strip('"') or name.strip()] = name.strip()
    return keys


def swift_types() -> dict[str, tuple[str, str]]:
    """Every struct of HubCore: name -> (its body without noise, its body as written)."""
    found: dict[str, tuple[str, str]] = {}
    for path in sorted((ROOT / "Core/Sources/HubCore").glob("*.swift")):
        written = path.read_text(encoding="utf-8")
        clean = strip(written)
        for match in re.finditer(r"\bstruct\s+(\w+)\b[^{\n]*(?:\n\s+[^{\n]*)?\{", clean):
            raw = re.search(rf"\bstruct\s+{match.group(1)}\b[^{{]*\{{", written)
            found.setdefault(match.group(1), (body(clean, match.end() - 1),
                                              written[raw.end():] if raw else ""))
    return found


def keys_of(clean: str, written: str) -> set[str]:
    named = coding_keys(clean)
    if named is None:
        return set(stored(clean))
    # strip() emptied the string literals; read the renamed keys from the source as written.
    renames = dict(re.findall(r'\b(\w+)\s*=\s*"(\w+)"', (re.search(r"enum CodingKeys\b[^}]*\}", written) or [""])[0]))
    return {renames.get(name, name) for name in named.values()}


class PlanFormatTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.swift = swift_types()

    def test_every_type_and_field_the_app_decodes_is_documented(self) -> None:
        for name, (_, fields) in plan_schema.TYPES.items():
            with self.subTest(name):
                self.assertIn(name, self.swift, "no such struct in HubCore")
                clean, written = self.swift[name]
                decoded = keys_of(clean, written) - {key for owner, key in plan_schema.PENDING if owner == name}
                described = {field.name for field in fields}
                self.assertEqual(sorted(decoded - described), [], "add these to scripts/plan_schema.py")
                self.assertEqual(sorted(described - decoded), [], "the app no longer decodes these")

    def test_the_fields_hand_edits_write_are_type_checked(self) -> None:
        full = json.loads((ROOT / "scripts/tests/plan_required.json").read_text())["plan"]
        self.assertEqual(plan_schema.check_plan(full).errors, [])
        finance = "financeWorkspace"
        for path in ((finance, "roadmap", "deletedEventIDs"), (finance, "jobSwitch", "removedLinks"),
                     (finance, "jobSwitch", "leads", 0, "ownFields")):
            wrong = copy.deepcopy(full)
            at = wrong
            for key in path[:-1]:
                at = at[key]
            at[path[-1]] = [7]
            self.assertTrue(plan_schema.check_plan(wrong).errors, path)

    def test_every_type_reached_from_the_plan_is_documented(self) -> None:
        for name, (_, fields) in plan_schema.TYPES.items():
            clean, _ = self.swift[name]
            types = stored(clean)
            known = {field.name: field for field in fields}
            for key, kind in types.items():
                inner = [word for word in re.findall(r"\w+", kind) if word in self.swift]
                if key in known and inner:
                    with self.subTest(f"{name}.{key}"):
                        self.assertEqual(known[key].of, inner[-1])

    def test_the_document_is_current(self) -> None:
        self.assertEqual(plan_format.OUTPUT.read_text(encoding="utf-8"), plan_format.document(),
                         "run python3 scripts/plan_format.py")
        self.assertEqual(plan_format.REQUIRED.read_text(encoding="utf-8"), plan_format.required_keys(),
                         "run python3 scripts/plan_format.py")

    def test_the_decoder_table_names_real_keys(self) -> None:
        for name, keys in plan_schema.DECODER.items():
            self.assertEqual(set(keys.split()) - {field.name for field in plan_schema.fields(name)}, set(), name)


if __name__ == "__main__":
    unittest.main()
