# Contributing to Hub

Thank you for looking. Hub started as one person's private app and is published
so that others can use it for the same goals. It is deliberately narrow: one
country, one currency, a home, the money around it and a health routine. A change
that makes those work better is welcome; a new area is worth an issue first.

## Before you start

- Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
- **Open an issue first** for anything beyond a small fix: what is wrong or
  missing, how you noticed, what you propose.
- One issue, one branch, one pull request. Renames and drive-by cleanups are
  their own pull requests.

## Build and test

You need a Mac with Xcode 27 for the app; `Core/` alone builds with its Swift
toolchain.

```sh
swift test --package-path Core              # models and calculations
python3 scripts/generate_project.py         # after adding or removing a file
xcodebuild test -project Hub.xcodeproj -scheme Hub \
  -destination 'platform=iOS Simulator,name=<an iOS 27 simulator>' \
  CODE_SIGNING_ALLOWED=NO
python3 -m unittest discover -s scripts/tests   # profile, plan format, generator
bash scripts/tests/public_tree_test.sh      # the leak check and the export
```

The project file is generated: change `scripts/generate_project.py`, never the
`.xcodeproj` by hand, and commit both together. Where there is logic, write the
test that fails without your change first. UI tests run against the invented
example plan.

## What the code holds to

- **Unknown stays unknown.** A figure nobody entered is shown as unknown, never
  as zero, and Hub never invents an amount, a rate, a date or a balance.
- **A saved plan keeps loading.** Every new stored field is optional with a safe
  default, with a test that decodes a plan saved before it. Describe it in
  `scripts/plan_schema.py` and run `python3 scripts/plan_format.py`; a test
  fails until you do.
- **Say where a figure came from** and as of when.
- **Nothing changes by itself.** What a hub or a sheet proposes is shown and
  confirmed. The one exception is linked Reminders and Calendar items after the
  person's one-time yes on that device.
- Comments say why, and what was measured with its date. No emoji in code,
  documentation or commits.

## No personal data, ever

Every name, address, account, amount and document in the repository is invented.
Never commit a plan of yours, a statement, a payslip, a paper, a backup, a
profile folder, a provisioning profile, a key or a team id, and never attach one
to an issue. Fixtures are built by the `scripts/make_*` tools or written by
hand. Invented team ids are `YOURTEAMID` or `ABCDE12345`.

### The leak check

`scripts/public-tree-check.sh` runs in CI and fails on a PDF, a seed or profile
file, a backup, a key or provisioning profile, an Apple team id or a path into
someone's home directory. The only PDFs it lets through are the invented one-page
samples under `template/` and the app's demo resume. Run it before you push:

```sh
scripts/public-tree-check.sh
```

It can also count words that identify **you**. Keep a `public-tree.json` in a
folder outside the repository:

```json
{
  "private": ["Private/", "PersonalDocuments/"],
  "words": ["<your surname>", "<your street>", "<your employer>"],
  "allowed": ["<your GitHub handle>"],
  "expected": {}
}
```

`words` are matched without regard to case, four characters or more, in file
contents, file names and spreadsheets. `allowed` names may stand although a word
is inside them. `expected` names a file that mentions you on purpose and how
often, for example `{"LICENSE": 2}`. `private` lists paths that never leave your
own copy. Then:

```sh
scripts/public-tree-check.sh --root <that folder>                        # this checkout
scripts/public-tree-check.sh --root <that folder> --tree <dir> --expect-zero
```

It cannot read words drawn in an image or a video, so look at a screenshot before
you add it, and take screenshots with the sample data only.

## Pull requests

The [template](.github/PULL_REQUEST_TEMPLATE.md) asks what changed, how you
checked it, which tests ran and what you could not verify. A screen change needs
a screenshot with sample data, at the default text size and the largest.

## Security issues

Do not open a public issue for a vulnerability; see [SECURITY.md](SECURITY.md).

## Licence

By contributing you agree that your contribution is licensed under the
[MIT licence](LICENSE) of this repository.
