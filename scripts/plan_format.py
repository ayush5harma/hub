#!/usr/bin/env python3
"""Write docs/PLAN-FORMAT.md from the tables in scripts/plan_schema.py. Run after changing them:

  python3 scripts/plan_format.py

scripts/tests/test_plan_format.py fails when the document is stale, or when a type the app decodes holds a
field the tables lack.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

# Isolated mode (python3 -I) leaves this script's own folder off the path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import plan_schema

OUTPUT = Path(__file__).resolve().parent.parent / "docs" / "PLAN-FORMAT.md"
# What Core's PlanFormatTests holds against the decoder: a plan with every key, one pointer for each key of each
# type, and which of them a plan may not leave out.
REQUIRED = Path(__file__).resolve().parent / "tests" / "plan_required.json"

INTRO = """<!-- Written by scripts/plan_format.py from scripts/plan_schema.py. Edit those, not this file. -->
# The plan format

`plan/PersonalPlan.json` in a [profile folder](../template/profile) is one JSON object, the same one **Share
Plan** writes. It holds the Home, Finance and Health areas. Every example value here is invented; a complete,
small plan is [template/profile/plan/PersonalPlan.json](../template/profile/plan/PersonalPlan.json).

- Write `"schemaVersion": 2`. Every section of the plan that is an object is optional. Inside an object or row
  that you do write, the keys marked **yes** under "Needed" must be there: give an empty text `""`, an empty list
  `[]`, `false` or `0` where you have nothing to say. Leave out every other key you do not know; Hub shows a
  missing figure as unknown.
- Amounts are plain JSON numbers in rupees, such as `100000`: no quotes, commas or signs.
- Dates are `"YYYY-MM-DD"`, months `"YYYY-MM"`, times `"HH:mm"`.
- An `id` is any text you choose, different within its list. Keep it once a phone has the plan.
- Keys are case sensitive. A key starting `_` is ignored, so it can carry your own comment.
- Check the file with `python3 scripts/hub_profile.py check <profile folder>`.

"Needed" says when a key must be there once the object holding it is. The app itself fills most of them in when it
reads an older or partial file, but it refuses an update group that adds a row without them, and
`hub_profile.py check` asks for them in a version 2 plan.
"""

# Described once, beside the other things only a profile can set.
COVERS = ("A line may also name the to-dos it stands for, in `covers`: see "
          "[the profile guide](../template/profile/README.md#a-money-plan-line-that-stands-for-a-to-do).")


def anchor(name: str) -> str:
    return f"[`{name}`](#{name.lower()})"


def takes(field: plan_schema.F) -> str:
    if field.kind == "object":
        return f"object: {anchor(field.of)}"
    if field.kind == "list":
        if field.of in plan_schema.TYPES:
            words = f"list of {anchor(field.of)}"
        else:
            words = f"list; each is {plan_schema.kind_words(plan_schema.F('', field.of or 'any', blank=field.blank))}"
    elif field.kind == "map":
        words = f"object; each value is {anchor(field.of)}" if field.of in plan_schema.TYPES else "object; any keys"
    else:
        words = field.says or plan_schema.kind_words(field)
    if field.count:
        words += f", {field.count[0]} to {field.count[1]} of them"
    if field.longest is not None:
        words += f", at most {field.longest} characters"
    if field.filled:
        words += ", not empty"
    return words


def needed(name: str, field: plan_schema.F) -> str:
    if plan_schema.needs(name, field):
        return "yes"
    return str(field.required) if field.required else ""


def example(field: plan_schema.F) -> str:
    if field.legacy or field.kind == "object" or (field.kind in ("list", "map") and field.of in plan_schema.TYPES):
        return ""
    if field.example is plan_schema.ABSENT:
        return ""
    return f"`{json.dumps(field.example, ensure_ascii=False)}`"


def cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def required_keys() -> str:
    plan = plan_schema.example("PlanData")
    keys: list[str] = []
    required: list[str] = []
    seen: set[tuple[str, str]] = set()

    def walk(value: dict, name: str, path: str) -> None:
        for field in plan_schema.fields(name):
            if field.name not in value:
                continue
            where = f"{path}/{field.name}"
            if (name, field.name) not in seen:
                seen.add((name, field.name))
                keys.append(where)
                if field.name in plan_schema.DECODER.get(name, "").split():
                    required.append(where)
            if field.kind == "object":
                walk(value[field.name], field.of, where)
            elif field.kind == "map" and field.of in plan_schema.TYPES:
                for key, row in value[field.name].items():
                    walk(row, field.of, f"{where}/{key}")
            elif field.kind == "list" and field.of in plan_schema.TYPES:
                for index, row in enumerate(value[field.name]):
                    walk(row, field.of, f"{where}/{index}")

    walk(plan, "PlanData", "")
    return json.dumps({"plan": plan, "keys": keys, "required": required}, indent=1) + "\n"


def document() -> str:
    parts = [INTRO, "## Contents\n\n" + " · ".join(anchor(name) for name in plan_schema.TYPES) + "\n"]
    for name, (sentence, fields) in plan_schema.TYPES.items():
        rows = []
        for field in fields:
            note = f"Read from older plans only. {field.note}".strip() if field.legacy else field.note
            rows.append("| " + " | ".join(cell(c) for c in (f"`{field.name}`", takes(field), needed(name, field), note,
                                                            example(field))) + " |")
        block = (f"## {name}\n\n{sentence}\n\n| Field | Takes | Needed | What it is | Example |\n"
                 "| --- | --- | --- | --- | --- |\n" + "\n".join(rows) + "\n")
        if name == "RoadmapEvent":
            block += "\n" + COVERS + "\n"
        parts.append(block)
    return "\n".join(parts)


if __name__ == "__main__":
    OUTPUT.write_text(document(), encoding="utf-8")
    REQUIRED.write_text(required_keys(), encoding="utf-8")
    print(f"Wrote {OUTPUT.name}: {len(plan_schema.TYPES)} types, "
          f"{sum(len(fields) for _, fields in plan_schema.TYPES.values())} fields")
