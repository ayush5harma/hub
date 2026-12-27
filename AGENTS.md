# Hub

A SwiftUI app for iOS 27 with a Foundation-only Swift package, `Core/`
(HubCore), for models and calculations. India-first: rupees, Indian tax year
2026-27. `README.md` says what it is for; `CONTRIBUTING.md` has the rules.

- Financial inputs keep missing and unknown states. Never silently invent duty,
  valuation, sanction, tax lots or available cash. Show a figure's source date and
  evidence status.
- Every stored field added is optional with a safe default, with a test that a
  plan saved before it still loads. A blank plan validates and prints no invented
  figure.
- All data in the repository is invented. Personal bundles, raw financial
  documents, profiles and credentials stay outside git; run
  `scripts/public-tree-check.sh` before committing.
- The Xcode project is generated: `python3 scripts/generate_project.py`.
- Core checks: `swift test --package-path Core`. App checks use the generated
  project and a simulator.
- Do not perform brokerage or bank transactions, and do not send anything to a
  real hub or service from a test.
- No emoji in code, comments, documentation or commits.
