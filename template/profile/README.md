# My Hub profile

One folder with everything of yours that Hub can use and its public source must not hold. Keep it anywhere
you like, for example in iCloud Drive. Everything in this template is invented: replace it or delete it.

Every part is optional. Hub ignores anything it does not know.

## Make your own

    python3 scripts/hub_profile.py init ~/HubProfile     # writes this template into an empty folder
    python3 scripts/hub_profile.py check ~/HubProfile    # says what is there and what is wrong with it
    python3 scripts/hub_profile.py leftovers ~/HubProfile    # lists what is still this template's

`check` prints file names, counts, the paths of wrong fields and what is expected there. It never prints
amounts, but it can print identifiers (such as your team and app ids) and file names from your profile. It applies the app's
own rules to the plan, so a plan it passes is one the app loads; every field is in
[docs/PLAN-FORMAT.md](https://github.com/ayush5harma/hub/blob/main/docs/PLAN-FORMAT.md). No Mac? Copy the
folder's layout by hand in the Files app; the app checks it again before it imports anything.

`check` passes this template as it stands. Run `leftovers` once you have replaced the content: it lists each
value of the plan, cards and settings files, each file, and each line of a text file or update that is still
the invented one. Add `--names-only` to leave the values out. Zeros and yes/no values are not compared.

## On the phone

Hub > Settings > Backup & restore > Import a profile folder > choose this folder.
The way back is **Export profile folder** on the same screen, which writes this layout from what is on the phone.

Hub shows what it found and what it would change, and waits for you to tap Import.

- The plan in the folder **replaces** the plan on the phone. A copy of the old one is kept first.
- Cards are **added**, and cards already on the phone are **updated** from what the file states. A field the file
  leaves out keeps the phone's value, and nothing is removed.
- Documents, videos and pictures are added; one with the same name replaces the copy on the phone.
- Repair photos are added. Your name and the areas switched off come from `settings.json`.
- The résumé replaces yours, unless the phone already keeps saved copies of it.
- The hub and sheet addresses only **fill in** the connection screens. You type the token or connect yourself.

To change part of a plan without replacing it, use **Apply a plan update** on the same screen and pick one file
from `plan/updates/`. Its checks must match what is on the phone, or nothing changes.

## On a Mac

    python3 scripts/generate_project.py --profile ~/HubProfile    # your bundle id, team and data
    scripts/release_personal.sh --profile ~/HubProfile            # build, sign, keep the signed app

Both need `build.json`, and for a phone two lines of it: `bundleId`, an id of your own such as
`com.yourname.hub`, and `team`. Built into the app: the plan, the cards, `documents/`, `media/` and the main
résumé. **Not** built in: `plan/updates/`, `settings.json`, `photos/` and `hub/connection.json`, which reach the
phone only through the import above. The earlier résumé copies come in through an import only on a phone that
keeps none, and a build with a résumé keeps that one from its first launch. Its `updateRepository` is empty:
your copy offers no updates unless you name a GitHub repository there.

### Rebuilding after you edit the plan

**A phone that already holds a plan keeps it**, and cards already saved there stay as they are. The `plan/PersonalPlan.json` built into the app only starts a
first install; a rebuild with an edited file changes nothing the phone shows (it can only add a whole section
the saved plan does not have at all). There are two ways to move a change to the phone:

- **Import the profile folder again** (above). The folder's plan replaces the phone's, so anything you changed
  on the phone since is only in the copy Hub keeps.
- **Send the change as a plan update**, one file in `plan/updates/`, and use **Apply a plan update**. The rest
  of the phone's plan is left alone.

**After a while, refresh the base plan from your phone.** Updates are checked against the plan saved on the
phone, which also holds what you changed in the app. `plan/PersonalPlan.json` does not, so on a new device (or
after a reset without a backup) an update whose check no longer matches is skipped and older figures show.
To refresh: **Export profile folder** on the phone, take its `plan/PersonalPlan.json`, carry the old file's
`pendingPatches` over, and run `hub_profile.py check`. (Without the export: copy `plan.json` out of the app's
data folder, which Xcode's Devices window or `xcrun devicectl device copy from` reads for a copy you signed
yourself, and remove its `ledger` entry.) Keep its `appliedPatches`: update files the plan already records are
skipped by the check, as they are on a phone.

Worked example: you booked the registration. Write `plan/updates/2027-02-01-registration-booked.json`:

    {
      "id": "2027-02-01-registration-booked",
      "summary": "Registration is booked: a new headline for the house and one to-do.",
      "ops": [
        { "op": "test", "path": "/homeStatus/headline", "value": "Loan sanctioned, registration next" },
        { "op": "replace", "path": "/homeStatus/headline", "value": "Registration booked for 12 February" },
        { "op": "add", "path": "/tasks/-", "value": {
          "id": "sample-registration", "stage": "Registration", "title": "Go to the registration",
          "detail": "Carry identity papers and the agreement.", "required": true, "complete": false,
          "dueDate": "2027-02-12", "notes": "" } }
      ]
    }

To change a row of a list, such as one to-do, name it by its place and check which row that is first, because
a row deleted in the app moves the later ones up:

    { "op": "test", "path": "/tasks/3/id", "value": "sample-registration" },
    { "op": "replace", "path": "/tasks/3/notes", "value": "Bring two photographs." }

`check` refuses an update that changes or removes a numbered row without such a `test` on that row.
An `add` is not checked against what you deleted: an update that adds an item you had removed in the app
brings it back.

Then check it before you send or build it:

    python3 scripts/hub_profile.py check ~/HubProfile

For each update `check` applies it to your `PersonalPlan.json` and says which of these it is:

- `applies to plan/PersonalPlan.json`: the change is not in your plan file yet, so a first install would start
  without it. After the phone has applied it, make the same change in `PersonalPlan.json` if you want the file
  to stay the whole picture.
- `would be skipped against plan/PersonalPlan.json`: a `test` does not match the file. That is expected once
  the file holds the change; otherwise fix the test value.
- an `error`: applying it would leave a plan the app refuses.

The phone's plan, not the file, decides: every `test` is checked against what is on the phone.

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
| `resume/index.json`, `resume/versions/` | earlier résumé copies, as an export writes them |
| `photos/*.jpg` | repair photos, by the names the plan's repairs give |
| `settings.json` | `{"name": "...", "hiddenAreas": ["health"]}` |
| `hub/connection.json` | `{"address": "https://...", "sheetAddress": "https://script.google.com/macros/s/.../exec"}` |
| `build.json` | Mac builds only: bundle id, team, signing identity and profiles, device |
| `signing/` | provisioning profiles and entitlement files that `build.json` names (no private keys); two sample entitlement files |
| `public-tree.json` | words that identify you, for the check run before publishing a copy of the source |
| `backups/` | a good place to save Hub's own backups from the phone |

The app never reads `build.json`, `signing/`, `public-tree.json` or `backups/`. The cards file, `settings.json`
and the résumé files are described in
[docs/PROFILE-FILES.md](https://github.com/ayush5harma/hub/blob/main/docs/PROFILE-FILES.md).

`hubConnections` in the plan says which calendar and reminder list the app uses. A plan without it (or without
`calendarsLeftAlone`, `eventCalendarName` or `reminderListByName`) is read as one from before those settings: the
calendar named Calendar, Family left alone and a list with Master Plan in its name, and `check` notes it. Keep the
template's lines unless that is what you want.

### A plan update

`id`, `summary` and `ops`. `ops` are `test`, `replace`, `add` and `remove`, with JSON Pointer paths into the plan
(the JSON Patch idea, RFC 6902; `-` adds at the end of a list). Every `test` must match or nothing changes, so
put one on what you are about to overwrite. A phone applies an `id` once. An update cannot change which calendar
or list the app uses; choose that in Connections. The example is
[above](#rebuilding-after-you-edit-the-plan).

## Signing, for `release_personal.sh`

Xcode signs a build you run from `Hub-local.xcodeproj` itself and needs none of this. The release script signs
with `codesign`, so `build.json` names these. `check` refuses a `signing.identity` that is still the example,
and, once you name a certificate, entitlement files that still hold the example team or ids.

| `build.json` | What it is | Where it comes from |
| --- | --- | --- |
| `signing.identity` | the certificate's name, such as `Apple Development: Example Person (ABCDE12345)` | your Keychain, after adding your Apple account in Xcode; `security find-identity -v -p codesigning` lists the names |
| `signing.appProfile` | a provisioning profile for `bundleId` that lists your phone | a paid account: developer.apple.com > Certificates, Identifiers & Profiles. Otherwise the profile Xcode made when you last ran the app on the phone, in `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` (seven days with a free account) |
| `signing.widgetProfile` | the same for `widgetBundleId`; only with `widget: true` | as above |
| `signing.appEntitlements` | what the app may do: its id, team and Keychain groups | copy `signing/app.entitlements.plist` and replace the invented team and ids |
| `signing.widgetEntitlements` | the same for the widget | copy `signing/widget.entitlements.plist` |
| `device.udid` | your phone, only used to print the install command | `xcrun devicectl list devices`, or Xcode > Window > Devices and Simulators |
| `bundleId` | an id of your own, such as `com.yourname.hub`. The widget's id and both Keychain groups follow from it | you choose it once; changing it makes a second app |
| `team` | your 10-character team id | the Membership page of your developer account; with a free account, the certificate's "Organizational Unit" |

To see which ids and Keychain groups a profile allows:

    security cms -D -i signing/app.mobileprovision

Its `Entitlements` must cover what your entitlements file asks for. Then:

    scripts/release_personal.sh --profile ~/HubProfile
    xcrun devicectl device install app --device <udid> "<the signed app it names>"

This signing route is the maintainer's; the sample entitlement files have not been signed against a real profile
in this form.

### A money plan line that stands for a to-do

Hub writes some to-dos itself, from your records: the advance tax instalment, a month's unpaid loan interest, a
card bill, an insurance renewal. If your money plan has its own line for that payment, on the day you chose, name the to-do in the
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
| `advisorCall` | `call` |
| `coverDue`, `termCoverDue`, `coverLien` | the cover's `id` in `insurance.covers` |

A name that matches nothing changes nothing. A line cannot cover another money plan line.

## Rules

- **No secrets.** No token, password, key file or `.p12`. Those live in the Keychain of the phone or the Mac.
- Mask identity, account and loan numbers before a paper goes into `documents/`.
- Limits: a plan under 10 MB, 100 PDFs of up to 50 MB, 20 videos or pictures of up to 1 GB, 2 GB in all.
- Anyone who can read this folder can read your plan. Share it with nobody.
