<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hub-icon-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/hub-icon-light.png">
  <img alt="Hub app icon" src="docs/images/hub-icon-light.png" width="128" height="128">
</picture>

# Hub

**One iPhone app for buying a home, planning the money around it and keeping your health on track.**

No account, no Hub cloud, no analytics. What you enter stays on your phone unless you connect something.

[Install](#install) · [What leaves your phone](PRIVACY.md) ·
[Report a problem](https://github.com/ayush5harma/hub/issues/new/choose)

![iOS 27](https://img.shields.io/badge/iOS-27%2B-lightgrey)
[![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

</div>

<!-- SCREENSHOT PLACE 1: Today, light and dark, sample data only. -->
_Screenshots will go here, taken with the built-in sample data._

## What it does

Five tabs: **Today**, **Home**, **Finance**, **Health** and **Search**.

- **Today** shows what is due and what comes next across everything you keep.
- **Home** follows one house from booking to move-in: its papers, to-dos, loan
  and draws, construction stages and payments, hand-over repairs, move-in
  shopping and a walkthrough video.
- **Finance** holds a dated money plan with a floor your bank balance should
  not cross, a home loan payoff plan, cards and rewards, investments, the tax
  year, money you hold for other people and a job switch.
- **Health** runs a fixed-length sprint: daily blocks and checkpoints.
  Measurements stay in Apple's Health and Fitness apps.

A figure Hub does not know is shown as unknown. It is never filled in with zero
or a guess.

Hub does not move money, place trades, apply for a loan or contact anyone, and
nothing in it is financial, tax, legal or medical advice.

## Who it is for

Someone in **India** who is buying a home and wants the purchase, the money and
their own routine in one private place. It began as one person's app for exactly
that, and it is still shaped that way:

- **Rupees only.** There is no other currency.
- **Tax is India's tax year 2026-27, new regime,** and nothing else. Much of the
  estimate has not been checked against a real filing: treat it as a sketch.
- **Statement and document readers know a few layouts:** savings statements from
  SBI, IDFC FIRST and IndusInd, one lender's home loan statement, one payslip
  layout, Groww capital gains reports and the Annual Information Statement.
  Holdings can be read from INDmoney.
- **Card reward rules** cover a small catalogue of Indian cards. Other cards work,
  and their rules read as not known.
- **A regional feature:** a to-do can check a land record or a revenue case on
  the public portals of **Madhya Pradesh**. The land record portal shows a
  captcha, which Hub reads on the phone; you type it when that fails.

If you live elsewhere, the home, to-do and health parts will still work and the
money and tax parts will not fit you.

## With and without a hub

A **hub** is a small server you run yourself, which asks Claude to read text and
web pages for the app. It is a separate project:
[claude-for-safari](https://github.com/ayush5harma/claude-for-safari), folder
`bridge/`. There is no shared or hosted hub, and running one needs your own
server and your own Claude access. **Hub is meant to be useful without it.**

| On the phone alone | Needs your own hub |
| --- | --- |
| Home, loan, draws, construction, papers, to-dos, repairs, shopping list | Researching move-in prices on the web |
| Money plan, loan payoff plan, investments, tax year, held money | Checking your loan's rate on the lender's pages |
| Cards added by hand, which card to use, due-date reminders | Reading a card statement PDF into transactions, checking card reward rules |
| Bank and loan statements, tax papers, payslips, broker reports | |
| Job switch tracker, and pasting roles in its one-line format | Searching for roles, and reading a pasted recruiter message |
| Ask Hub with Apple Intelligence, on an iPhone that has it | Ask Hub answered by Claude, and "Update with AI" from pasted text |
| Health sprint, backups, Reminders and Calendar, Siri and Shortcuts | |

Three optional connections need no hub: your own Google Sheet for a shared job
ledger ([tools/hub-ledger](tools/hub-ledger/README.md)), INDmoney for holdings,
and the two government portals above.

## Install

Hub needs **iOS 27** on an iPhone or iPad. It is not on the App Store.

There are three ways. Whichever you pick, keep a backup
(**Settings > Backup & restore**): a re-installed or re-signed copy can start
empty.

### 1. Sideload the release IPA

Download the `.ipa` from the
[latest release](https://github.com/ayush5harma/hub/releases/latest). It is
**unsigned**: sign it with your own certificate and install it with the
sideloading tool you use. With a free Apple account the signature lasts seven
days, after which you sign it again. This build has **no Home Screen widget**.

### 2. With Eider

[Eider](https://github.com/ayush5harma/eider), by the same author, installs apps
from sources. Add Hub's source:

```
https://ayush5harma.github.io/hub/apps.json
```

or open `eider://source/https://ayush5harma.github.io/hub/apps.json`. Eider for
iOS signs the app with your own certificate and installs it on the phone. Eider
on an Apple silicon Mac installs it as a Mac app; Hub has not been tested that
way.

### 3. Build from source

You need a Mac with Xcode 27.

```sh
git clone https://github.com/ayush5harma/hub.git
cd hub
open Hub.xcodeproj
```

The checked-in project names no Apple team and builds for a simulator as it is.
For your own device, write `Hub.local.json` at the top of the clone with your
Apple team id and a bundle id of yours:

```json
{ "team": "YOURTEAMID", "bundleId": "com.example.myhub" }
```

```sh
python3 scripts/generate_project.py
open Hub-local.xcodeproj
```

`Hub.local.json` and the generated `-local` project are ignored by git. A build
with a team includes the widget. Every other setting is in
[`template/profile/build.json`](template/profile/build.json).

With a [profile folder](template/profile) that holds a `build.json`, you can
build your own data into the app too:

```sh
python3 scripts/generate_project.py --profile ~/HubProfile   # the same -local project, with your data
scripts/release_personal.sh --profile ~/HubProfile           # or build, sign and keep the signed app
```

To make the unsigned IPA of the first way yourself, run `scripts/build-ipa.sh`.
It writes `build/release/Hub-<version>.ipa`.

## Start

On first launch Hub asks what you want:

- **Start fresh:** an empty app. Pick which of Home, Money and Health you want
  to keep here, then follow the "Set up" rows.
- **Look around with sample data:** an invented household, never saved as yours.
- **Restore:** a backup saved earlier, or a profile folder.

<!-- SCREENSHOT PLACE 2: the first screen. -->
<!-- SCREENSHOT PLACE 3: Home, Finance and Health, set up with sample data. -->

The **Home Screen widget** (source builds only) is added the usual way: touch and
hold the Home Screen, **Edit > Add Widget**, search for Hub.

## Where your data lives

- **On the phone.** The plan, cards, documents and photos are files in the app's
  own storage, protected by iOS file encryption. Tokens and statement passwords
  are in the Keychain, on this device only. iOS device backups (iCloud or
  computer) include the app's files.
- **In backups you save.** **Settings > Backup & restore** writes one file with
  everything. With a password it is encrypted; without one, anyone who gets the
  file can read your data.
- **In a profile folder, if you want one.** A plain folder in Files or iCloud
  Drive with your plan, cards and documents, which Hub can import. Start one with
  `python3 scripts/hub_profile.py init <folder>`; see
  [template/profile](template/profile). Keep it out of any git repository.

Hub asks GitHub for its list of releases once a day (again after an hour if that
failed), to tell you about a newer version, unless you switch that off under
**Settings > Updates**. Nothing about you is sent.

[PRIVACY.md](PRIVACY.md) lists every place data can go, and how to keep it from
going there.

## Not done yet

- One country, one currency, one tax year and regime.
- No widget in the sideloaded build, no App Store or TestFlight build.
- English only.
- No app lock: anyone holding your unlocked phone can read Hub, and the app
  switcher shows its last screen.
- No screens to edit ownership facts, open questions, money plan assumptions or
  health reference notes.
- Installing a re-signed copy and then checking that saved passwords and tokens
  still work has not been verified on a real device.
- Screenshots are still to come.

## Source and checks

`Core/` is a Foundation-only Swift package with the models and calculations,
`Hub/` the app, `HubWidgets/` the widget, `Shared/` what both use, and
`scripts/generate_project.py` writes the Xcode project.

```sh
swift test --package-path Core
python3 scripts/generate_project.py
xcodebuild test -project Hub.xcodeproj -scheme Hub \
  -destination 'platform=iOS Simulator,name=<an iOS 27 simulator>' \
  CODE_SIGNING_ALLOWED=NO
scripts/public-tree-check.sh
```

The app icon is drawn by code in [`Design/`](Design/README.md).

## Contributing and security

Bug reports and pull requests are welcome: read
[CONTRIBUTING.md](CONTRIBUTING.md) and the
[code of conduct](CODE_OF_CONDUCT.md). Report a vulnerability privately, as
[SECURITY.md](SECURITY.md) says.

## Licence

MIT. See [LICENSE](LICENSE). iPhone, iPad, Mac, Siri and App Store are
trademarks of Apple Inc. Hub is an independent project, not affiliated with or
endorsed by Apple, Anthropic, any bank or broker named here, or any government.
