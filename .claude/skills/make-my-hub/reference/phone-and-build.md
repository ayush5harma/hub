# Onto the phone

Both routes end with an app signed by their own Apple account (a free one signs for seven days, a paid
developer membership for a year). Do not install or sign anything without asking first.

## A. The published Hub, then import the folder

1. Install, as `README.md` under "Install" describes: sideload `Hub-<version>.ipa` from
   https://github.com/ayush5harma/hub/releases/latest (the file is unsigned; the sideloading steps there
   have not been run with Hub by this project), or with Eider, whose source is
   https://ayush5harma.github.io/hub/apps.json (the harder way). This build has no widget.
2. Get the folder to the phone: it is already there if it is in iCloud Drive and has finished syncing;
   otherwise copy it into the Files app.
3. In Hub, on a new install: **Restore a backup or a profile** on the first screen, then
   **Import a profile**, then **Choose folder**. On an app already set up: the round button at the top of
   **Today**, then **Backup & restore**, **Import a profile folder**, **Choose folder**.
4. They read **In this folder**, **What changes**, **Stays as it is** and, if shown, **Not imported**, then
   tap **Import** (on a new install, then **Continue**).

What an import brings: the plan (it replaces the one on the phone; a copy is kept), cards (added, or
updated from what the file states), documents, videos, pictures and repair photos, the résumé, the name and
hidden areas. Hub and sheet addresses only fill in the connection screens.

A paper, video, picture or repair photo with the same file name as one on the phone is written over it; **What
changes** says how many, so have them read it. The résumé is not replaced on a phone that keeps saved résumé
copies (a build of their own has one from its first launch): only `facts.json` and `name.txt` are updated.

What it does not bring: tokens, passwords and keys, other app settings, Reminders and calendar events. It
does not apply the files in `plan/updates/`; each is applied with **Apply a plan update**. It never reads
`build.json`, `signing/` or `public-tree.json`.

## B. A build of their own

Needs a Mac with Xcode 27 and their Apple account under Xcode > Settings > Accounts.

In `<folder>/build.json` set `bundleId` (an id of their own, never one starting `com.example.`; changing it
later makes a second, empty app) and `team` (10 upper-case letters and digits: the Membership page of their
developer account, or with a free account the "Organizational Unit" of their Apple Development
certificate). Leave everything else empty unless they need it. `hub_profile.py check` refuses a team with
no `bundleId`, the example ids and teams, and a `signing.identity` still holding the example name. With a
team, the widget is built too; `"widget": false` leaves it out. Run `check` again.

### Run from Xcode (no signing files)

```sh
python3 scripts/generate_project.py --profile <folder>
open Hub-local.xcodeproj
```

`check`'s notes about missing signing files or example entitlements do not matter on this route. They choose
the phone and press Run (Developer Mode on, their developer profile trusted). On first launch
the button reads **Start with my plan**.

The command copies their files into `.hub-local/` in the clone, and Xcode builds an app holding them under
`~/Library/Developer/Xcode/DerivedData/`, in a folder starting `Hub-local-`. git ignores `.hub-local/` and
`Hub-local.xcodeproj`, but these are copies of their data: once installed, offer to delete all three
(`rm -rf .hub-local Hub-local.xcodeproj`, then that DerivedData folder; the generator makes them again). It also rewrites `Hub.xcodeproj`, the public
project, which `git status` should show as unchanged.

### Build and sign without opening Xcode

`release_personal.sh` also needs, in `build.json`: `signing.identity`, `signing.appProfile`,
`signing.appEntitlements`, and with the widget `signing.widgetProfile` and `signing.widgetEntitlements`.
"Signing, for `release_personal.sh`" in `template/profile/README.md` says where each comes from. In the
copied entitlement files the invented team and ids must be replaced. That section also says the sample
entitlement files have not been signed against a real profile. A profile is a file they name; do not go
looking through their folders for one.

```sh
scripts/release_personal.sh --profile <folder> --out <dir>
```

`<dir>` is outside the clone and the profile and not a synced folder (the default is `~/.cache/hub-release`);
the signed app there holds their data. The script works on a temporary copy of the source and stops before
installing: it prints the `xcrun devicectl device install app` command. Run that only if they ask.

### What a build does not carry

The plan, cards, `documents/`, `media/` and the main résumé are built in. `plan/updates/`,
`settings.json`, `photos/` and `hub/connection.json` are not: import the folder on the phone for those
(route A, step 3), remembering that it replaces the plan.

A build of their own is a separate app from the published one, and data does not move between them by
itself. "Moving from a build of your own to the public app" and "Move to a new phone" in
`docs/YOUR-OWN-HUB.md` use a password backup for that.
