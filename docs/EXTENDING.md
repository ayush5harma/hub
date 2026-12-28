# Extending Hub

The limits in the README are written into the code. This says where, from reading it on 2026-12-27. None of
these changes has been tried.

## Add the next tax year (India)

The rules for a year are one value, `TaxRules`, in `Core/Sources/HubCore/TaxEngine.swift`.

1. Add a table beside `newRegime2026` with `year: "2027-28"`: standard deduction, slabs, equity gain rates and
   exemption, rebate, surcharge bands and cap, cess, advance tax threshold, interest rate and instalment dates.
   Take every figure from that year's Finance Act. The comment above `TaxRules` says how little of the 2026-27
   table has been checked against a paper; check yours.
2. Make `TaxRules.published(_:)` return the new table for its year and keep the old one for 2026-27.
   `published` is what the tax year page, the offer check, the payslip reader and the lot sale estimate ask, so
   they follow it.
3. `TaxRules.year(_:)` ignores its argument and returns the 2026-27 table. Look at its callers before relying
   on it.
4. Change the sentence in `Hub/Views/Pages/Finance/TaxYearPage.swift` that says Hub has 2026-27 only.
5. Add tests with worked figures to `Core/Tests/HubCoreTests`.

That is enough only while the law keeps the same shape. A new kind of rule, or different arithmetic, is a change
to `TaxEngine.estimate` and `levy`, not a table.

Also outside the table: the 1% tax withheld on a house purchase of 50 lakh or more is in
`Core/Sources/HubCore/FinanceEngine.swift`. The old regime is not implemented anywhere.

## Another currency

This is a large change, not a setting.

- Formatting: `Core/Sources/HubCore/Rupees.swift` (currency code `INR`, locale `en_IN`), and
  `HubFormat.exactRupees` in `Shared/HubTheme.swift` with the widget's formatter in
  `Shared/HubWidgetViews.swift`. Tests compare the first two.
- Many screens and sentences write the rupee sign, lakh and crore directly. `grep -rn "₹" Core/Sources Hub Shared`
  finds the sign; it does not find "lakh".
- Amount entry fields assume Indian digit grouping (`Hub/Views/Design/HubFields.swift`).
- Stored names carry it: `budgetINR` and `priceINR` in a plan's `moveIn`. Renaming them needs the old keys read
  too, or saved plans lose the figures.
- The statement, payslip and tax readers parse Indian documents. They are not made general by changing a symbol.

## Keep something new in the app

The profile folder is how a person takes their data out (`Core/Sources/HubCore/ProfileExport.swift` writes it,
`ProfileFolder.swift` reads it, `HubProfileImport` in the app applies it). `ProfileExportInventory` lists every
key of the plan and the cards, the file names the app writes and every setting, each as exported or left out
on purpose, and a Core test fails until a new key, setting or literal file name is listed (a name held in a
constant is not seen, so add it by hand). A part that is exported also needs: a reader in
`ProfileFolder`, a check in `scripts/hub_profile.py`, the import in `HubProfileImport`, a line in
[PROFILE-FILES.md](PROFILE-FILES.md), and its place in the round-trip test. Tokens and passwords stay in the
Keychain and out of the folder.
