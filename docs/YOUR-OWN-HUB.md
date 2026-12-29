# Your own Hub

The order to do things in, from nothing to a new phone. Your data is never part of the source: it is in the
app, in backups you save, and, if you want one, in a **profile folder** of your own.

**Set it up with Claude:** open your clone in Claude Code and ask it to "make my hub", or run `/make-my-hub`.
It does the steps below with you. What you tell it goes to the model. A figure you would rather keep to
yourself you type into the app, or, for the purchase figures it has no screen for, into the plan file.

## 1. Choose how to start

**In the app, with nothing.** Install Hub ([ways to install](../README.md#install)), open it and tap
**Start fresh**. Choose which of Home, Finance and Health to keep, then follow the "Set up" rows. No Mac, no
files. Skip to step 3.

**From a profile folder**, when you would rather type your plan into files on a computer:

```sh
python3 scripts/hub_profile.py init ~/HubProfile     # writes the invented template into an empty folder
python3 scripts/hub_profile.py check ~/HubProfile    # says what is there and what is wrong with it
python3 scripts/hub_profile.py leftovers ~/HubProfile  # lists what is still the template's
```

Replace the invented content with yours and run `check` and `leftovers` again (`check` passes the untouched
template). Every part is optional: delete what you do not want. The layout is in the folder's own
[README](../template/profile/README.md), the plan's fields in [PLAN-FORMAT.md](PLAN-FORMAT.md), and the other
files in [PROFILE-FILES.md](PROFILE-FILES.md). The scripts need Python 3.9 or newer (the one that comes with
Xcode's command line tools will do).

## 2. Put the folder on the phone

**Import it** (any way of installing Hub): copy the folder to iCloud Drive or the phone's Files, then in Hub
tap the round button at the top of **Today** and go to **Backup & restore > Import a profile folder > Choose
folder**. On a new
install it is also on the first screen: **Restore a backup or a profile > Import a profile**. Hub shows what
it found and what would change, and waits for **Import**.

**Or build it into the app** (a Mac with Xcode 27). In `build.json` write two things, `bundleId` (an id of
your own, such as `com.yourname.hub`) and `team` (your 10-character Apple team id):

```sh
python3 scripts/generate_project.py --profile ~/HubProfile
open Hub-local.xcodeproj
```

Choose your phone and Run. `scripts/release_personal.sh --profile ~/HubProfile` instead builds and signs
without opening Xcode; it needs the signing files the folder's README
[lists](../template/profile/README.md#signing-for-release_personalsh). A build with your data in it holds
that data: do not share the app.

## 3. Change things in the app

The app is where the plan lives from here on: what you change there is saved on the phone, and rebuilding with
an older folder does not overwrite it. A plan update is different: one that adds an item you have deleted brings
it back. Settings, under the round button, holds your name and the areas shown.
What the app has no screen for yet, change in an exported folder (next step) and import it again; the import
**replaces** the plan on the phone and keeps a copy of the old one.

## 4. Export the profile folder

**Backup & restore > Export profile folder > Export profile folder**, then choose where in Files to save it.

The folder holds your plan, cards and their statements, papers, videos, repair photos, the résumé and its
copies, your name and areas, and the hub and sheet addresses. It does not hold tokens, keys, statement
passwords, the sheet's sharing switches, other app settings, or your Reminders and calendar events. It is
**not encrypted**. It is the same format you started with: import it, build from it, edit it, and run
`hub_profile.py check` on it. To build from it on a Mac, add a `build.json`
(copy `template/profile/build.json` and fill in step 2's two lines).

## 5. Back up with a password

**Backup & restore**, type a password twice and tap **Back up now**, then save the file to iCloud Drive. A
backup is the protected copy and holds everything, saved passwords and tokens included (without a password
they are left out). Without the password the file cannot be opened.

## 6. Move to a new phone

Install Hub on it first. Then either:

| | Restore the backup | Import the profile folder |
| --- | --- | --- |
| Where | first screen, **Restore a backup or a profile > Restore a backup** | first screen, **Restore a backup or a profile > Import a profile** |
| Plan, cards, papers, photos, résumé | yes | yes |
| App settings | yes | name and areas only |
| Saved tokens, passwords, the sheet connection | yes, from a password backup | no: type or connect them again |
| Readable and editable as files | no | yes |

Use the backup for a move. Use the folder when you want your data in plain files, or to start a build of your
own.

## Moving from a build of your own to the public app

A build made with `--profile` keeps your papers, videos and pictures inside the app. Its backup takes them
along only if it was made by a build that has **Export profile folder** on the Backup & restore page, so
first rebuild yours from the current source and install it over the old one. Then:

1. In your build: **Backup & restore**, type a password twice, **Back up now**, save the file to iCloud Drive.
2. Install the public app ([ways to install](../README.md#install)). Keep your own build until step 4.
3. On the first screen: **Restore a backup or a profile > Restore a backup**, pick the file, type the
   password and confirm. It asks before it takes a hub or sheet address. A profile folder also works here
   (**Import a profile**), without tokens, passwords or app settings.
4. Check: open a document and the walkthrough video, the résumé, your cards and loan, and the hub and sheet
   connections in Settings. Then delete your own build. Do not use it in between: what you change there after
   step 1 does not come along.

What does not come along:

- The Home Screen widget: the published app has none. Delete the old one from the Home Screen.
- The sheet's sharing switches: they start off, and the tabs they filled are emptied at the next sync. Turn
  them on again if you use them.
- Permissions: allow Reminders and Calendar again when asked. The reminders and events themselves stay in
  Apple's apps; open a linked to-do to see that its link still holds.
- Shortcuts and automations you made with your build's actions belong to it: make them again.
- Updates of your plan that you write as files in your folder: import them
  (**Import a profile folder**) instead of building them in.

## What stays on the phone

Your data goes only to what you connect, or where you send a file yourself. Tokens, the hub and sheet keys and
statement passwords are in this device's Keychain and are never written into a profile folder. Reminders and
calendar events stay in Apple's apps. [PRIVACY.md](../PRIVACY.md) lists every place data can go, the update
check included.
