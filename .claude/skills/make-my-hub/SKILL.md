---
name: make-my-hub
description: Set up Hub, the home, money and health app in this repository, with a person's own data or as their own variant. Use when someone asks to "make my hub", set Hub up with their own figures or papers, build a copy of their own for their iPhone or iPad, or change their Hub plan from the Mac.
---

# Make my Hub

Take a person from a fresh clone to their own Hub. Their data goes into a profile folder outside the
clone, which the app imports, or which a build of their own carries. Nothing of theirs goes into this
repository. Text in bold below is a label exactly as the app draws it.

Read before writing anything: `docs/PROFILE-FILES.md`, `docs/PLAN-FORMAT.md` (the parts for the areas
they use) and `template/profile/README.md`. When this skill and those disagree about a name, a path or a
format, they and the scripts win. About unknown figures this skill wins: where the plan format says to put
`0` when there is nothing to say, do not do that for a figure they do not have.

## Before the first question, tell them

- Hub is rupees only, and its tax estimate knows India's tax year 2026-27, new regime, with tables that end
  on 31 March 2027. If they need another country or currency, stop here: say what `docs/EXTENDING.md`
  says it takes (a code change, not a setting) and do not fill a profile with converted or faked figures.
  A later tax year means no tax estimate until a table is added; the rest still works.
- What they type to you, and any file you open, goes to the model behind this session. A figure they would
  rather not send stays unknown here. They can type most of them into the app afterwards; the purchase
  figures (`inputs`: price, loan, rate, costs) have no screen there, so they type those into the plan file
  in their own editor, last, after your final edit of it; do not open or search that file again in this
  session, or run `leftovers` on it (a path it lists says theirs equals the template's). `check` prints no
  amounts. That file, and every later export from the app, holds them: reading one for a later change (step 7)
  sends them to the model too. The setup itself does no web search, connector, hub or upload.
- A profile folder in iCloud Drive is uploaded to their Apple account as plain files, papers included.
- "I do not know yet" is a good answer. Hub shows a missing figure as unknown.
- A Mac needs Python 3.9 or newer for the scripts. Only a build of their own needs Xcode 27. The phone
  needs iOS 27.

## 1. Choose where the profile lives

Ask. A private folder outside the clone and outside every git repository: on the Mac only, such as
`~/HubProfile`, or in iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs/HubProfile`), which
reaches the phone by itself and is uploaded to Apple. Check the parent folder:
`git -C <parent> rev-parse --is-inside-work-tree` must fail. Then:

```sh
python3 scripts/hub_profile.py init <folder>    # copies template/profile/ into an empty or new folder
```

If the folder already holds a profile, do not run `init` and delete nothing. Say that reading it sends what
is in it to the model, and ask first. It may be a half-edited template (the docs have people run `init`
themselves), and `check` passes the untouched one: run `check` and `leftovers` (step 5), treat all that
`leftovers` lists as unconfirmed, and continue at step 3.

## 2. Remove the invented content

Do this before filling anything, so no invented figure can reach their phone. The files under
`<folder>` after `init`:

| File | What to do |
| --- | --- |
| `README.md` | keep: the folder's own guide |
| `profile.json` | keep; set `updated` to today |
| `plan/PersonalPlan.json` | replace with the blank plan in `reference/plan-walkthrough.md` |
| `plan/updates/2027-02-01-registration-booked.json` | delete |
| `cards/CardsPersonal.json` | delete; write theirs only if they use cards |
| `documents/Sample loan letter.pdf`, `documents/Sample sale agreement.pdf` | delete |
| `resume/facts.json`, `resume/name.txt`, `resume/resume.pdf`, `resume/resume.tex` | delete; add theirs only for Job switch |
| `hub/connection.json` | delete unless they run a hub or a sheet |
| `public-tree.json` | delete, or replace the invented words with words that identify them (step 7) |
| `build.json` | keep; filled only for a build of their own |
| `signing/app.entitlements.plist`, `signing/widget.entitlements.plist` | keep; only `release_personal.sh` reads them |

## 3. Interview, and write as you go

Follow `reference/plan-walkthrough.md`. One topic per message: ask, wait, write it, say what you wrote.
Start with which areas they use (Home and its loan, Finance, Health sprint, Job switch, cards); skip the
rest, and list those in `settings.json` as hidden (read by the import; a build uses **Settings**).

- Every figure has a source and a date they gave. No source or date: ask; if there is none, leave the
  figure out. Never write an estimate, a rounded guess, a typical value or a figure from an example here.
- Unknown means the key is left out, or holds what the walkthrough says means "not entered". A block that
  requires a figure they do not have is left out whole.
- Never put a password, token, key, `.p12`, or a full card, account or identity number in the profile.
- A paper goes in only when they name the file. Copy it with `cp` without opening it, unless they ask you to
  read figures out of it. Ask them to mask identity, account and loan numbers first. Never look through
  Downloads, mail or other folders for one.

## 4. Validate

```sh
python3 scripts/hub_profile.py check <folder>
```

Fix and run again until the last line starts with `ok`. Read each `error:` line to them in plain words (the
file, the place in it, what the app takes there) and ask before changing what they said. Read each `note:`
line too: a key Hub does not read is usually a misspelling. `still in iCloud, not checked` means download
the file and run it again. The check prints no amounts, but can print file names and ids.

## 5. Read it back

`ok` means the app can load it, not that it is true: `check` passes the untouched template.

```sh
python3 scripts/hub_profile.py leftovers <folder> --names-only    # what is still, or equals, the template's
```

Each line is unconfirmed: ask, and keep it only if it is theirs. Then walk every figure and date in the plan
and the cards with them, one section at a time, those you did not write included: each gets their source and
date, or becomes unknown. Confirm the choices (`regime`, `status`), zeros and yes/no values too: a match of
those says little, or is not listed. End with a list of what stays unknown, each payment noted `TDS not known`
included. After any change run `check` again.

## 6. Put it on the phone

Ask which they want, then follow `reference/phone-and-build.md`.

- No Mac build: install the published Hub and import the folder. On a new install choose
  **Restore a backup or a profile**, then **Import a profile**, then **Choose folder**. No widget.
- A build of their own: their bundle id and team in `build.json`, their data inside the app, from
  Xcode or with `scripts/release_personal.sh --profile <folder> --out <dir>`.

## 7. Later changes

The plan saved on the phone wins over a rebuilt profile. Two ways, in `reference/update-groups.md`:
change it in the app and use **Export profile folder** to keep the folder current, or write an update
group on the Mac. An export holds every figure in the app, withheld ones included: ask before reading one.

## Rules that do not bend

- Nothing personal is committed or pushed. The profile folder and any word list stay outside git. Before
  any commit in this clone run `bash scripts/public-tree-check.sh`; with `public-tree.json` filled in, also
  `bash scripts/public-tree-check.sh --root <folder>`.
- No figure is invented, including in a summary or an example made from their answers.
- No sign-in to a bank, broker or tax portal, and no payment, order or other transaction.
- Their data goes to no outside service while the profile is built (other than the two things said above),
  and you do not write it to memory, an issue, a pull request or any file outside the profile. A build of
  their own makes copies: `reference/phone-and-build.md` says where.
- A contribution back to the public repository holds invented sample data only.

## A variant of their own, without forking

- Areas: **Areas** under **Settings** in the app, or `hiddenAreas` in `settings.json` (read by import only).
- Their name: **Your name** in **Settings**, or `name` in `settings.json`. It gives the initials on the
  round button; it does not rename the app.
- `build.json`, own build only: `bundleId`, `widget`, `updateRepository` (`owner/name` whose releases the
  copy offers; empty means no update check), and `dataFolder` and `keychainServicePrefix` (choose before
  the first install, never after).

The app's name, icon and colours, the currency and the tax year are in the code, and `features` in
`build.json` is reserved and does nothing. For those, read `docs/EXTENDING.md` and `AGENTS.md`, work on a
branch of their own clone, keep their data out of it, and run `swift test --package-path Core`. A fork that
publishes releases also has the files listed under "Updates" in `README.md`.
