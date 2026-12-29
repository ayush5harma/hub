# Security policy

## Reporting a vulnerability

Report security problems privately, through GitHub's private vulnerability
reporting: open the repository's **Security** tab and choose **Report a
vulnerability**
([direct link](https://github.com/ayush5harma/hub/security/advisories/new)).
Do not open a public issue or pull request for it.

Include the app version or commit, what you did, what happened and what an
attacker could get from it. Use invented data in any file you attach, never your
own statements or backup. The report stays private until a fix is ready; the
advisory then credits you unless you prefer otherwise.

## Scope

In scope:

- Secrets: the hub app token, the sheet key or a statement password reaching a
  log, a file, a backup that is not encrypted, or any address other than the one
  it was entered for.
- What leaves the phone: anything sent that [PRIVACY.md](PRIVACY.md) does not
  list, or masking that lets through what the screen says is masked.
- Files you bring in: a backup, profile folder, plan, statement or spreadsheet
  that crashes Hub, writes outside its storage, exhausts it, or changes something
  the preview did not show.
- Answers from outside: a hub, sheet or website response that changes your data
  without your confirmation, or gets Hub to open or fetch what it should not.
- `tools/hub-ledger/Code.gs`: reading or writing the sheet without its key.
- The scripts that build and publish: a way to get private data into a build, an
  export or a release.

Out of scope: a phone that is already unlocked in an attacker's hand or is
jailbroken, a hub or Google account you do not control, vulnerabilities in iOS
or in the services Hub connects to (report those to their owners), and the hub
server itself, which has its own repository.

## How Hub treats what it gets

- Files, hub answers, sheet rows and web pages are untrusted input and are
  checked. Changes that your hub or a web page proposes to your plan's money,
  dates and to-dos wait for you to confirm. After your one-time yes on a
  device, dates, ticks and to-do or money line names changed in Reminders and
  Calendar on items Hub linked are saved without a further confirmation. Some
  answers are saved by themselves:
  found jobs, rows in the sheet's Leads tab (with their status and next date,
  which can show on your to-do list), first shopping options, job fit ratings,
  the last answer of a record check, and a loan rate check that found no change.
- A backup, profile folder or plan update cannot redirect where events and
  reminders go on a device that has a plan; on one without, the preview names the file's choices.
- The app talks to your hub over https only and follows no redirect from it.
- Secrets are Keychain items on this device, not synced.
- A backup with a password is encrypted with AES-256-GCM, with the key derived
  from the password. Without a password it is readable by anyone who has it.

## Known limits

No app lock and no cover in the app switcher. The widget can show amounts and
health figures on the Home Screen. Anyone who can change your shared sheet or its
script can read what you chose to share there.

`main` takes changes only by pull request with the leak check and Core tests
passing, and release tags cannot be moved or deleted (repository settings,
2026-12-27).

## Supported versions

Only the latest release.
