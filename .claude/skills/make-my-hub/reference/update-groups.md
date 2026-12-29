# Changing the plan later

The plan saved on the phone wins: rebuilding or keeping an edited `plan/PersonalPlan.json` changes nothing
on a phone that already holds a plan (a rebuild can only add a whole section it lacks).

## Change it in the app, keep the folder current

**Backup & restore**, **Export profile folder**, then the **Export profile folder** button and a place in
Files. The export holds the plan, cards, papers, videos, pictures, résumé, name, areas and addresses; no
tokens or keys, and no `build.json`. It is not encrypted. To build from it, put their `build.json` (and
`signing/`, if used) into it. Run `python3 scripts/hub_profile.py check <folder>` on it.

Start every update group from a fresh export: the phone's plan also holds what they changed in the app.

An export holds everything in the app, figures they chose not to send you included, and opening its plan
sends them to the model. Say so and ask before you read it. If they would rather not, they make the change in
the app themselves. For a figure with no screen there (the purchase figures), they edit the exported plan file
in their own editor and import the folder, which replaces the plan on the phone with that one.

## Write an update group

One file, `plan/updates/<date>-<what>.json`: an `id`, a `summary` they read before applying, and `ops`.
`ops` are JSON Patch steps (`test`, `replace`, `add`, `remove`) with JSON Pointer paths. All tests must
match and every step must succeed, or nothing changes.

<!-- test: update -->
```json
{
  "id": "2027-02-01-call-the-lender",
  "summary": "Move the lender call to 10 February.",
  "ops": [
    { "op": "test", "path": "/tasks/0/id", "value": "call-lender" },
    { "op": "test", "path": "/tasks/0/dueDate", "value": "2027-02-03" },
    { "op": "replace", "path": "/tasks/0/dueDate", "value": "2027-02-10" },
    { "op": "add", "path": "/tasks/-", "value": {
      "id": "collect-letter", "stage": "Loan sanction", "title": "Collect the sanction letter",
      "detail": "", "required": true, "complete": false, "dueDate": "2027-02-12", "notes": "" } }
  ]
}
```

- `test` what you are about to overwrite, so an edit they made on the phone is not lost.
- Before changing or removing anything under a row `/list/N/...`, `test` something of row N first, such as
  its `id`: rows can be deleted in the app, which moves the later ones. `check` refuses a group that does
  not.
- `replace`, `remove` and `test` need the key to exist. To set an optional key the row does not have yet,
  use `add`, after a `test` on that object's `id`.
- `-` adds at the end of a list. A new row needs every required key of its type (`docs/PLAN-FORMAT.md`).
- A new `id` for every group. A phone applies an `id` once.
- An `add` is not checked against what they deleted: adding a removed item brings it back.

Check it while the file is in `plan/updates/`: `python3 scripts/hub_profile.py check <folder>`. The test
that each changed row is pinned reads only the files there; a group found only in `pendingPatches` gets no
more than a check of its shape. It says whether the group applies to the folder's plan, would be skipped
against it (expected if the plan already holds the change), or would leave a plan the app refuses. The
phone's plan, not the file, decides.

## Get it to the phone

- Import (any install): put the file where the phone can open it, then **Backup & restore**,
  **Import a profile folder**, **Apply a plan update**, choose the file, read it, **Apply this update**.
  One that is skipped changes nothing and can be fixed and tried again.
- A build of their own: add the whole group as an element of the `pendingPatches` list in
  `plan/PersonalPlan.json`, then build. Keep its file in `plan/updates/` too, so that `check` goes on testing
  it; that file alone changes nothing in a build. The phone decides each listed `id` once, on the next
  launch, a skipped one included: a corrected group needs a new `id`.

After a phone has applied a change, make the same change in `plan/PersonalPlan.json` (it holds every figure:
ask before opening it), or export again, so a first install on another device starts from the whole picture.
