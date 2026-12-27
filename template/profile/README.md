# My Hub profile

One folder with everything of yours that Hub can use and its public source must not hold. Keep it anywhere
you like, for example in iCloud Drive. Everything in this template is invented: replace it or delete it.

Every part is optional. Hub ignores anything it does not know.

## Make your own

    python3 scripts/hub_profile.py init ~/HubProfile     # writes this template into an empty folder
    python3 scripts/hub_profile.py check ~/HubProfile    # says what is there and what is wrong with it

`check` prints file names and counts only, never what a file holds. No Mac? Copy the folder's layout by hand
in the Files app; the app checks it again before it imports anything.

## On the phone

Hub > Settings > Backup & restore > Import a profile folder > choose this folder.

Hub shows what it found and what it would change, and waits for you to tap Import.

- The plan in the folder **replaces** the plan on the phone. A copy of the old one is kept first.
- Cards are **added**; cards already on the phone are left as they are.
- Documents, videos and pictures are added; one with the same name replaces the copy on the phone.
- The résumé replaces yours, unless the phone already keeps saved copies of it.
- The hub and sheet addresses only **fill in** the connection screens. You type the token or connect yourself.

To change part of a plan without replacing it, use **Apply a plan update** on the same screen and pick one file
from `plan/updates/`. Its checks must match what is on the phone, or nothing changes.

## On a Mac

    python3 scripts/generate_project.py --profile ~/HubProfile    # your bundle id, team and data
    scripts/release_personal.sh --profile ~/HubProfile            # build, sign, keep the signed app

Both need `build.json`.

## What is where

| Path | What it is |
| --- | --- |
| `profile.json` | `{"format": "hub-profile", "version": 1, "updated": "YYYY-MM-DD"}` |
| `plan/PersonalPlan.json` | your plan: home, money, health, to-dos (the same JSON as Hub's "Share Plan") |
| `plan/updates/*.json` | one plan update per file (below) |
| `cards/CardsPersonal.json` | your cards: nickname, issuer, last 4 digits, limit, statement and due days |
| `documents/*.pdf` | papers; the file name is the one your plan gives the document |
| `media/*` | videos (`.mp4`, `.mov`, `.m4v`) and pictures; `PropertyPlan.jpg` is shown as the site plan |
| `resume/resume.tex`, `resume.pdf` | your résumé |
| `resume/facts.json` | what an AI rewrite of the résumé may and must not claim |
| `resume/name.txt` | one line: the name the PDF is shared under |
| `hub/connection.json` | `{"address": "https://...", "sheetAddress": "https://script.google.com/macros/s/.../exec"}` |
| `build.json` | Mac builds only: bundle id, team, signing identity and profiles, device |
| `signing/` | provisioning profiles and entitlement files that `build.json` names (no private keys) |
| `public-tree.json` | words that identify you, for the check run before publishing a copy of the source |
| `backups/` | a good place to save Hub's own backups from the phone |

The app never reads `build.json`, `signing/`, `public-tree.json` or `backups/`.

### A plan update

    {
      "id": "2027-02-01-registration-booked",
      "summary": "What this changes, in one sentence.",
      "ops": [
        { "op": "test", "path": "/homeStatus/headline", "value": "Loan sanctioned, registration next" },
        { "op": "replace", "path": "/homeStatus/headline", "value": "Registration booked for 12 February" }
      ]
    }

`ops` are `test`, `replace`, `add` and `remove`, with JSON Pointer paths into the plan (the JSON Patch idea,
RFC 6902). Every `test` must match or nothing changes, so put one on what you are about to overwrite. A phone
applies an `id` once.

### A money plan line that stands for a to-do

Hub writes some to-dos itself, from your records: the advance tax instalment, a month's unpaid loan interest, a
card bill. If your money plan has its own line for that payment, on the day you chose, name the to-do in the
line's `covers` so it is not listed twice. In `financeWorkspace.roadmap.events`:

    { "id": "sample-tax-balance", "date": "2027-03-12", "title": "Advance tax: pay the balance",
      "direction": "outflow", "status": "planned", "action": {},
      "covers": [ { "kind": "tax", "sourceID": "2026-27" } ] }

While the line is `planned` or `toConfirm`, the named to-do is not listed on its own, late or coming; the line
is listed like any other (give it an `action` to have it listed before its day). Once the line is `done` or `skipped`, the to-do comes back if the record still says it
is owed, so record the payment there.

| `kind` | `sourceID` |
| --- | --- |
| `tax` | the tax year, such as `2026-27` |
| `loanInterest` | the `id` of the entry in `homeStatus.loan.account.interest` |
| `cardDue` | the card's `id` in `cards/CardsPersonal.json` (`typed-` and the `id` for one in `financeWorkspace.cards`) |
| `draw`, `question` | the `id` in `homeStatus.loan.draws` or `homeStatus.questions` |
| `constructionTarget` | `target` |
| `task`, `repair` | the `id` in `tasks` or `snags` |
| `checkpoint` | the `id` in `healthWorkspace.milestones` |
| `loanRate` | `rate` |
| `held`, `jobStep` | the `id` in `financeWorkspace.heldMoney` or `financeWorkspace.jobSwitch.leads` |
| `holdingsSort`, `holdingsStale` | `sort`, `old` |

A name that matches nothing changes nothing. A line cannot cover another money plan line.

## Rules

- **No secrets.** No token, password, key file or `.p12`. Those live in the Keychain of the phone or the Mac.
- Mask identity, account and loan numbers before a paper goes into `documents/`.
- Limits: a plan under 10 MB, 100 PDFs of up to 50 MB, 20 videos or pictures of up to 1 GB, 2 GB in all.
- Anyone who can read this folder can read your plan. Share it with nobody.
