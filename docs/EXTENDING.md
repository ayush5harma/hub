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

## Export a profile folder from the app

A profile goes in (`Core/Sources/HubCore/ProfileFolder.swift` reads it, `HubProfileImport` in the app applies
it); nothing writes one out. Today the ways out are a backup file (**Settings > Backup & restore**) and **Share
Plan**, which writes the plan alone, in the same JSON as `plan/PersonalPlan.json`.

An exporter would write that layout from the stores: the plan as `plan/PersonalPlan.json`, the cards as
`cards/CardsPersonal.json`, the app's `Documents` folder as `documents/`, the résumé files under the names
`ProfileFolder` reads, and `profile.json`. The reader is the specification, so the test to write first is export
then `ProfileFolder.read`, with nothing left out. Tokens and passwords are in the Keychain and must stay out.
