<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hub-icon-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/hub-icon-light.png">
  <img alt="Hub app icon" src="docs/images/hub-icon-light.png" width="128" height="128">
</picture>

# Hub

**One iPhone and iPad app for buying a home, planning the money around it and keeping your health on track.**

No account, no Hub cloud, no analytics. What you enter stays on your phone unless you connect something.

[The page](https://ayush5harma.github.io/hub/) · [Guide](https://ayush5harma.github.io/hub/guide.html) ·
[Install](#install) · [What leaves your phone](PRIVACY.md) ·
[Report a problem](https://github.com/ayush5harma/hub/issues/new/choose)

![iOS 27](https://img.shields.io/badge/iOS-27%2B-lightgrey)
[![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

</div>

**Making it yours:** [Your own Hub](docs/YOUR-OWN-HUB.md) goes from a first install to a new phone, in order.

## Set it up with Claude

Open your clone in [Claude Code](https://claude.com/claude-code) and ask it to "make my hub", or run
`/make-my-hub`. It asks for your figures, keeps them in a profile folder outside git and walks you to the phone.
What you tell it goes to the model. You can leave a figure out and type it into the app, or, for the purchase
figures the app has no screen for, into the plan file yourself.

[Releases](https://github.com/ayush5harma/hub/releases). Screenshots of the built-in sample data are on
[the page](https://ayush5harma.github.io/hub/#look).

## What it does

Five tabs: **Today**, **Home**, **Finance**, **Health** and **Search**.

- **Today** shows what is due and what comes next across everything you keep.
- **Home** follows one house from booking to move-in: its papers, to-dos, loan
  and draws, construction stages and payments, hand-over repairs, move-in
  shopping and a walkthrough video, and the term cover meant to clear the loan:
  whether it is assigned to the lender and whether it is large enough.
- **Finance** holds a dated money plan with a floor your bank balance should
  not cross, a home loan payoff plan, cards and rewards, investments, the tax
  year, money you hold for other people and a job switch.
- **Health** runs a fixed-length sprint: daily blocks and checkpoints.
  Measurements stay in Apple's Health and Fitness apps. If Hub has made
  reminders or calendar blocks for the sprint and you move its start, it lists
  what it would change in them and waits for **Apply**. It also lists your
  health and accident covers and an advisor call you noted.

For health and term cover you can type in up to four quotes and read them side
by side: the lowest premium and the largest cover are marked, premium per lakh
is worked out, and what a quote does not say shows as not known. There is no
score and no "best". Hub fetches no quote, estimates no premium and handles no
claim.

You add, change and delete things on the phone: to-dos, money plan lines,
holdings, job leads, held money, house papers, stages and payments, move-in
items and the sprint. On iPad every page sits in a reading column, with a second
one when the screen is wide enough.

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
  Holdings can be read from INDmoney, with a hub connected.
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
server and your own Claude access, both of which can cost money. **Hub works
without it.** [Setting up a hub](docs/hub-server.md) has the steps.

| On the phone alone | Needs your own hub |
| --- | --- |
| Home, loan, draws, construction, papers, to-dos, repairs, shopping list | Researching move-in prices on the web |
| Money plan, loan payoff plan, investments, tax year, held money | Checking your loan's rate on the lender's pages |
| Cards added by hand, which card to use, due-date reminders | Reading a card statement PDF into transactions, checking card reward rules |
| Bank and loan statements, tax papers, payslips, broker reports | |
| Job switch tracker, and pasting roles in its one-line format | Searching for roles, and reading a pasted recruiter message |
| Ask Hub with Apple Intelligence, on an iPhone that has it | Ask Hub answered by Claude, and "Update with AI" from pasted text |
| Health sprint, backups, Reminders and Calendar, Siri and Shortcuts | |

Two optional connections need no hub: your own Google Sheet for a shared job
ledger ([tools/hub-ledger](tools/hub-ledger/README.md)) and the two government
portals above. The sheet also has a **Snapshot** tab for your headline figures,
written only if you turn on **Share headline figures**. Refreshing holdings
from INDmoney needs a hub: the figures it reads are saved through "Update with AI",
which sends them to your hub when you tap Send. Your INDmoney sign-in never goes there.

## Install

Hub needs **iOS 27** on an iPhone or iPad. It is not on the App Store, so every
way below ends with an app signed by **your** Apple account:

- A free Apple account works; the signature lasts **seven days**, after which you
  sign and install again.
- A paid Apple Developer Program membership (99 USD a year) signs for a year.

Whichever way you pick, keep a backup (**Settings > Backup & restore**): a
re-installed or re-signed copy can start empty.

| Way | You need | Widget | Your own data built in |
| --- | --- | --- | --- |
| [Sideload the release IPA](#1-sideload-the-release-ipa) | A Mac or Windows computer, a cable | No | No (import it on the phone) |
| [Build from source](#2-build-from-source) | A Mac with Xcode 27 | With a team | Optional |
| [Eider](#3-with-eider) | Your own `.p12` certificate and provisioning profile | No | No |

### 1. Sideload the release IPA

Download `Hub-<version>.ipa` from the
[latest release](https://github.com/ayush5harma/hub/releases/latest). It is
**unsigned**, so iOS will not install it as it is. A sideloading tool signs it
with your account. These steps use
[Sideloadly](https://sideloadly.io) (macOS or Windows); they come from the
tool's and Apple's own pages and **have not been run with Hub by this project**.

1. Install Sideloadly. On Windows it needs iTunes and iCloud from Apple's
   website, not the Microsoft Store versions.
2. Connect the iPhone by cable and tap **Trust** on the phone.
3. Drag the `.ipa` into Sideloadly, enter your Apple account and press **Start**.
4. On the phone: **Settings > General > VPN & Device Management**, and trust the
   developer profile that carries your account.
5. **Settings > Privacy & Security > Developer Mode**, switch it on, restart,
   and confirm
   ([Apple's instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)).
6. With a free account, repeat step 3 before the seven days end (Sideloadly can
   refresh it for you while the computer is reachable).

[AltStore Classic](https://faq.altstore.io) is another such tool: its AltServer
runs on the computer, the AltStore app on the phone installs the `.ipa`, and a
free account is limited to three sideloaded apps.

### 2. Build from source

You need a Mac that runs Xcode 27, Python 3.9 or newer for the scripts (the one that comes with Xcode's
command line tools will do), and your Apple account added under **Xcode > Settings > Accounts**.

```sh
git clone https://github.com/ayush5harma/hub.git
cd hub
open Hub.xcodeproj
```

The checked-in project names no Apple team and builds for a simulator as it is.
For your own device, write `Hub.local.json` at the top of the clone with your
Apple team id and a bundle id of yours:

```json
{ "team": "YOURTEAMID", "bundleId": "com.yourname.hub" }
```

The team id is the 10-character code on your Apple Developer account's
Membership page; with a free account it is the "Organizational Unit" of your
"Apple Development" certificate in Keychain Access.

```sh
python3 scripts/generate_project.py
open Hub-local.xcodeproj
```

In Xcode choose the `Hub` scheme and your phone, then **Run**. The first time,
switch on Developer Mode on the phone and trust your developer profile (steps 4
and 5 above).

`Hub.local.json` and the generated `-local` project are ignored by git. A build
with a team includes the widget. A build of your own looks for no updates unless
you name a repository ([Updates](#updates)). Every other setting is in
[`template/profile/build.json`](template/profile/build.json).

With a [profile folder](template/profile) that holds a `build.json`, you can
build your own data into the app too:

```sh
python3 scripts/generate_project.py --profile ~/HubProfile   # the same -local project, with your data
scripts/release_personal.sh --profile ~/HubProfile           # or build, sign and keep the signed app
```

The second needs signing files:
[what each one is and where it comes from](template/profile/README.md#signing-for-release_personalsh).

To make the unsigned IPA of the first way yourself, run `scripts/build-ipa.sh`.
It writes `build/release/Hub-<version>.ipa`.

### 3. With Eider

[Eider](https://github.com/ayush5harma/eider), by the same author, is an app that
installs other apps from "sources", which are lists of releases. It is the
harder way: Eider for iOS is itself an unsigned IPA that you have to sign and
install first, and signing on the phone needs your `.p12` certificate, its
password and a `.mobileprovision`, plus either a manifest server on another
computer or a pairing file. Read
[Eider's iOS guide](https://github.com/ayush5harma/eider/blob/main/docs/IOS.md)
first; it says which parts have not been run on a device. Then add Hub's source:

```
https://ayush5harma.github.io/hub/apps.json
```

or open `eider://source/https://ayush5harma.github.io/hub/apps.json`. Eider on an
Apple silicon Mac (`brew install --cask ayush5harma/eider/eider`, after
`brew tap ayush5harma/eider https://github.com/ayush5harma/eider`) installs it as
a Mac app; Hub has not been tested that way.

## Updates

The published IPA asks GitHub for this repository's releases once a day (again
after an hour if that failed) and offers a newer one, unless you switch that off
under **Settings > Updates**. Nothing about you is sent.

A build you make from a profile or `Hub.local.json` asks **nobody** and shows no
update settings. To have it follow releases, name a repository in `build.json`
(or `Hub.local.json`):

```json
{ "updateRepository": "owner/name" }
```

A fork that publishes its own releases also has the published repository and
bundle id written in `scripts/hub_identity.py` (`PUBLIC_UPDATE_REPOSITORY`,
`PUBLIC_BUNDLE_ID`), `scripts/build-ipa.sh` (`PUBLIC`), `scripts/own-source.py`
(`BUNDLE_ID`, `RELEASES`) and `site/`.

## Start

On first launch Hub asks what you want:

- **Start fresh:** an empty app. Pick which of Home, Finance and Health you want
  to keep here (change it later under **Settings > Areas**), then follow the
  "Set up" rows.
- **Look around with sample data:** an invented household, never saved as yours.
- **Restore a backup or a profile:** a backup saved earlier, or a profile
  folder.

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
  Drive with your plan, cards, papers, photos and résumé, which Hub imports and
  **Settings > Backup & restore > Export profile folder** writes. It is not
  encrypted and never holds passwords, tokens or keys. Start one by hand with
  `python3 scripts/hub_profile.py init <folder>`; see
  [template/profile](template/profile), [the plan format](docs/PLAN-FORMAT.md)
  and [the other files](docs/PROFILE-FILES.md). Keep it out of any git
  repository.

A published build also asks GitHub for new releases ([Updates](#updates)).

[PRIVACY.md](PRIVACY.md) lists every place data can go, and how to keep it from
going there.

## Known limits

- **The tax estimate knows one year: India's 2026-27, new regime.** From 1 April
  2027 Hub keeps your papers and figures but estimates nothing until a table for
  the new year is added.
- **Rupees only.** The currency is written into the code and the field names.
- **Reminders and Calendar are kept in step only while Hub is open.** A date,
  time or tick changed there on an item Hub linked is taken into Hub, and a
  change made in Hub is written there, only after a one-time yes; until then
  nothing moves either way without **Apply**, and Hub creates and removes nothing
  without it. A to-do you linked to a reminder yourself is the exception: it
  always shows that reminder's date and tick, and a tick in Hub is written to the
  reminder at once unless the reminder repeats. Hub never changes an item's time zone by itself. Two devices with
  their own plans and the same reminders take in each other's changes. Reminders
  you make yourself are not imported.
- **A plan update can undo a delete.** One that adds an item you have deleted
  brings it back.
- **Which calendar and list Hub uses** is set under **Connections**. New events
  go to the calendar you choose, else the device's default; reminders to the list
  you choose, else your default list (with neither, Hub may create a list named
  **Hub Health** when you apply); a calendar listed under **Calendars to leave
  alone** is never written. A plan from an earlier Hub keeps what it did, by
  name: the iCloud calendar **Calendar**, **Family** left alone, and the list
  with "Master Plan" in its name or one named **Hub Health**. A backup, a
  profile folder or a reset does not change these on a device that has a plan;
  it can only add calendars to leave alone.

[docs/EXTENDING.md](docs/EXTENDING.md) says where each of these lives and what
changing it takes.

## Not done yet
- No widget in the sideloaded build, no App Store or TestFlight build.
- English only.
- No app lock: anyone holding your unlocked phone can read Hub, and the app
  switcher shows its last screen.
- No screen to edit the ownership facts, or which records a money plan line
  stands for (`covers`). Both come from your plan file or a plan update.
- Installing a re-signed copy and then checking that saved passwords and tokens
  still work has not been verified on a real device.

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
