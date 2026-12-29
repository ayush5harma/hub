# Hub

A SwiftUI app for iOS 27 with a Foundation-only Swift package, `Core/`
(HubCore), for models and calculations. India-first: rupees, Indian tax year
2026-27. `README.md` says what it is for; `CONTRIBUTING.md` has the rules for
people; this file is what an agent must not undo. Each rule names the change that
taught it, so read the code it points at before altering that behaviour.

## Standing rules

- Financial inputs keep missing and unknown states. Never silently invent duty,
  valuation, sanction, tax lots or available cash. Show a figure's source date and
  evidence status.
- Every stored field added is optional with a safe default, with a test that a
  plan saved before it still loads. A blank plan validates and prints no invented
  figure. A new field also goes into `docs/PLAN-FORMAT.md`
  (`scripts/plan_format.py` writes it; a test fails when the two drift).
- All data in the repository is invented. Personal bundles, raw financial
  documents, profiles and credentials stay outside git; run
  `scripts/public-tree-check.sh` before committing. Screenshots show the sample
  plan only.
- The Xcode project is generated: `python3 scripts/generate_project.py`. Never
  edit `Hub.xcodeproj` by hand; CI fails when the checked-in project differs.
- Core checks: `swift test --package-path Core`. App checks use the generated
  project and one simulator.
- Do not perform brokerage or bank transactions, and do not send anything to a
  real hub or service from a test.
- Insurance (29 Dec 2026) is only what the person typed: no estimate, score, policy number or nominee, and
  `insurance` is sent nowhere. "Covers the loan" is said only when the cover reaches the largest sum the
  records could mean (`LoanCoverCheck.of`); a cover's to-do reads its record (`InsurancePlan.isOpen`).
- No emoji in code, comments, documentation or commits. Comments say why and
  what was measured, with the date.

## One public tree, private data beside it

- The public build and a person's own build come from the same source. What is
  theirs lives in a profile folder outside git (`template/profile/` is the
  shape, `scripts/hub_profile.py check` validates it, `scripts/release_personal.sh`
  builds from it). Nothing about one person may become a default in the source:
  no name, city, bank, employer, bundle id, team id or figure.
- `.claude/skills/make-my-hub/` walks a person through setting this up; it quotes these scripts, docs and
  screen labels, so change it with them (`scripts/tests/test_skill.py` catches a missing one).
- A person's own changes to their plan travel as update groups (JSON-patch
  `test` then `replace`/`add`/`remove`). A built copy applies the groups listed
  in the bundled plan's `pendingPatches`, once, on first open; a file in the
  profile's `plan/updates/` is only what the in-app import reads. Writing the
  file alone changes nothing in a build (27 Dec 2026: a build shipped without
  its group for exactly this reason). Pin an added field to its object with a
  `test` on that object's `id`. Rows can be deleted in the app since 3.9, so a
  group that changes or removes `/list/N/...` must first `test` something of
  row N; `hub_profile.py check` refuses one that does not.
- The plan saved on the phone wins over a rebuilt profile. Never ship code that
  overwrites a saved plan from a bundle.
- Update groups are written against a phone's saved plan, which also holds
  edits made in the app, so a bundled base plan drifts: on a fresh install
  groups whose `test` no longer matches are skipped and the old figures show
  (28 Dec 2026: 35 of 39 skipped on a second device). Refresh the base from the
  phone's own `plan.json` now and then (drop `ledger`, keep `appliedPatches`,
  carry `pendingPatches` over); `hub_profile.py check` skips recorded groups.
- Reminders and Calendar (29 Dec 2026): Hub knows its own items by their `hub://health/...` link or by the
  identifier it saved when it linked one, never by title or notes. Whether one is moved,
  removed or only shown as "Check" is decided by the pure functions in
  `Hub/HealthRecordRules.swift`, which the EventKit code calls; change a rule
  there with a test per case, and never add a delete that skips them. Creating,
  removing, series replacement and restarts wait for Apply. Linked items
  (`LinkedSync`) move neither way before this device's one-time yes
  (`AppleSync.agreed`); after it, both ways. Never change an item's time zone,
  or write or take in a repeating one (routine series aside); "Removed" needs
  two looks 30 s apart while its list can be seen. No test may touch a person's
  own lists: `EventKitLiveFlowTests` is simulator only and the fakes missed four
  defects it found; `EventKitSyncLiveTests` works in a list of its own name.
  Measured (iOS 27.0): an occurrence changed by hand has no recurrence rule and its own identifier, so
  group a series by external identifier without "/RID=" and remove those one by one; compare dates by field.
  Calendar/list settings: absent = a saved plan's old names, never a new one's. A readable saved plan keeps its own:
  files only add left-alone calendars; updates only clear `eventCalendarID` (no `eventCalendarName` or follow pick).
- `Shared/HubBuildConfig.swift` is the only place build identity is read. A
  build someone makes for themselves follows no repository for updates unless
  its `build.json` names one (`updateRepository`); the published build follows
  `ayush5harma/hub`.

## The to-do list

- There is one list: `TodoList.items` on `Overdue` (`Core/Sources/HubCore/TodoList.swift`, `DueItems.swift`). Every
  screen, count, widget line and the assistants' agenda reads it. Do not build a second list or a second "late" rule.
- Some rows are derived from records (advance tax from the tax year, loan
  interest from the loan account). A money roadmap line may name the rows it
  stands for in `covers`; while that line is open the derived row is not listed,
  and closing the line settles nothing in the record. Keep both halves.

## Security rules (review of 27 Dec 2026)

- Restoring a backup never silently changes where the app sends data. A hub or
  sheet address that differs from the one in use is applied only after the
  person confirms it (`BackupEngine.addressChanges`); a refused change keeps the
  phone's own address and secret; a backup that has no connection does not
  remove one.
- No number from a file, a backup, a hub answer or a typed field reaches a
  trapping conversion. Use `Int(saturating:)` and `AmountLimit.holds`
  (`Core/Sources/HubCore/AmountLimit.swift`); never write `Int(someDouble)` on a
  value that did not come from the code itself. Validation refuses non-finite
  and out-of-range amounts at every import boundary.
- What "Apply" writes after an AI answer is exactly what the preview showed:
  every field an action saves, its time and notes included, appears in the
  preview. Text that is not shown is not written. Invisible characters are
  stripped; links in AI-supplied notes are shown or refused.
- An AI answer is data. It is validated on the phone, previewed, and applied
  only on the person's tap. A proposal that would overwrite a bank balance
  starts unticked. Removing a to-do is its own confirmed step.
- `PRIVACY.md` lists everything that leaves the phone, to whom and when. A
  change that sends something new updates that file in the same pull request,
  and nothing personal (a resume, a statement, a plan) is sent merely because a
  screen opened: the control that sends it says so.
- Secrets (hub token, ledger key, broker sign-in) live in the Keychain only,
  never in the plan, a backup in the clear, a log or a screenshot. A broker
  sign-in is used on the phone and revoked there; it never goes to a hub.
- The ledger script gives its key only inside the ten-minute window its owner
  opens from the sheet's menu.
- Sharing the headline figures (the sheet's Snapshot tab) is off by default,
  only the person on the phone turns it on (whatever takes the plan's place
  goes through `LedgerState.keepSharing`; a plan built into the app starts with
  no ledger state at all, `PlanStore.seedPlan`), and it writes only figures the
  screens already show: never documents, account or card numbers, addresses,
  body measurements or medication names
  (`Core/Sources/HubCore/LedgerSnapshot.swift`).
- Report a vulnerability privately (`SECURITY.md`); private reporting is on for the repository.

## iPad layout (28 Dec 2026)

- Every page goes through `HubPageColumns` / `HubPageColumn` (`Hub/Views/Design`):
  one reading column on iPhone and narrow iPad widths, two columns when the
  width allows. A new page uses them; it never sets its own margins or widths.
- The large title sits on the column's grid at the same height on every tab.
  Nothing goes in the middle of the navigation bar on iPad (it adds a row and
  pushes the title down 57 pt).
- Areas push pages; there is no list-and-detail split per area (decided
  28 Dec 2026: it would leave pushed pages too narrow for two columns). The one
  split is the full to-do list on a page 864 pt or wider. Its detail never
  moves on to the next item after an action: a second tap would record the next
  payment (a test holds this).
- Text that names the device goes through the one device-name helper.
- The iPhone must draw exactly as before: compare screenshots when layout code
  changes. `HubUITests/HubIPadLayoutTour` walks every page in both orientations.

## The update check

- On open, at most once a day, a failed automatic check shows nothing, "Later"
  hides the banner until the next open, "Skip this version" survives automatic
  checks. Only stable tags `v<major>.<minor>.<patch>` that carry the IPA count.
- "Update" tries the Eider link and then the release page. A build that bundles
  a person's own plan never hands over to Eider (it would replace their build
  with the public one). Release notes are untrusted text: plain text with light
  Markdown, cut at 20,000 characters.

## Changing and releasing

- `main` changes only by pull request with the `public-tree` and `core` checks
  green; do not rename those two jobs. Read the check results before merging:
  `gh pr checks --watch` followed by a merge does not stop on a failure
  (27 Dec 2026: a pull request was merged with `core` red that way).
- Release tags are final: a `v*` tag cannot be moved or deleted. A mistake is
  fixed by the next version.
- To release: raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
  `scripts/generate_project.py` and `HubWhatsNew.edition`, regenerate, merge,
  tag, let the Release workflow build the IPA, publish its draft, then record
  the file with `scripts/own-source.py` in `site/apps.json` by pull request.
  What's New holds five to nine items (a test enforces it): drop the oldest when
  adding one.
- `site/` is the public page and the Eider source. `apps.json` entries must
  point at release files; never hand-edit a size or hash.

## Testing on this kind of machine

- One simulator at a time. Under heavy load simulators fail to launch and
  timing tests fail; wait, do not loosen the test. `CaptchaReaderTests` skips
  where text recognition returns nothing (hosted runners).
- A walk on a real phone checks `app.state == .runningForeground` before every
  step and runs only when its owner says the phone is free: taps sent while the
  owner uses the phone land in whatever app is in front.

## Data goes in and comes out

- The app writes the profile folder it reads (29 Dec 2026). Anything new that a
  person can keep is added to `ProfileExportInventory` as exported or left out
  on purpose. A test fails until a new plan key, card key, setting, or file name
  written as a literal is listed; a name held in a constant is not seen.
  `docs/EXTENDING.md` says what exporting it takes.
- A launch only adds from a bundled seed. Only an import the person chooses
  updates what is already on the phone.
- `build.json` in the template leaves every derivable field empty: example
  values that pass the check and then fail to sign are refused.
- A build made from a profile keeps files inside the app, and a backup made there
  takes them along (`BundledFiles`, 29 Dec 2026), since the person may move to the
  published build, which has none of them. A new bundled file the app reads is
  added there.

## Known limits, on purpose

Tax tables end 31 March 2027 and the currency is rupees. `docs/EXTENDING.md`
says where each lives. Do not paper over them with partial support.
