# The interview, and where each answer goes

`plan/PersonalPlan.json` is described field by field in `docs/PLAN-FORMAT.md`. Read the section for a type
before you write a row of it: it says which keys a row must have. Amounts are plain numbers in rupees,
dates are `"YYYY-MM-DD"`, months `"YYYY-MM"`. An `id` is any text you choose, different within its list;
never reuse or change one once the phone has the plan.

## Start from a blank plan

Replace the template's plan with this, which is what Hub's **Start fresh** saves, and set `asOf` to today.

<!-- test: plan -->
```json
{
  "schemaVersion": 2,
  "title": "",
  "asOf": "2027-01-15",
  "propertyName": "Your home",
  "propertyAddress": "",
  "mapURL": "https://maps.apple.com/",
  "meetingDate": "",
  "advertisedPlotSqFt": 0,
  "approvedPlotSqM": 0,
  "inputs": {
    "price": 0,
    "requestedLoan": 0,
    "annualRate": 0,
    "years": 20,
    "registeredAgreement": false,
    "bankCash": 0,
    "cardDues": 0,
    "confirmedAdditionalCash": 0,
    "confirmedNetRedemptions": 0,
    "monthlyNetIncome": 0,
    "closingDate": "",
    "offsetBalance": 0,
    "offsetRate": 0,
    "alternativeAfterTaxYield": 0,
    "annualOffsetFees": 0,
    "inputNotes": ""
  },
  "banks": [],
  "evidence": [],
  "holdings": [],
  "lots": [],
  "tasks": [],
  "snags": [],
  "furniture": [],
  "payments": [],
  "meetingNotes": "",
  "selectedBankID": "",
  "generalNotes": ""
}
```

## Unknown is not zero

- Optional key: leave it out.
- `inputs.price`, `inputs.requestedLoan`, `inputs.annualRate`, `inputs.offsetRate` and the two plot areas:
  0 means "not entered".
- `inputs.years` has no unknown: a blank plan carries 20. If they give a price and no term, say that 20 is
  Hub's starting value, not their figure, and write that in `inputs.inputNotes`.
- `inputs.bankCash`, `inputs.cardDues` and `inputs.monthlyNetIncome` must be present: leave them at 0. The
  bank balance and card dues they give go in `financeWorkspace` (below), which the app reads.
- Do not ask for monthly income, spending, EMIs, SIPs or reserves as `inputs` keys: no screen shows them.
  Money coming and going is the money plan (below).
- A row that requires a number they do not have is left out, not given 0: a holding's value, a tax lot's
  exit load and securities transaction tax, the tax rate on held money, a payslip or salary figure.
- `inputs.registeredAgreement` is `false` unless they say an agreement is registered.
- A `payments` row must hold `tdsWithheld`, and the format has no unknown for it. When they did not say,
  write 0, put `TDS not known` in that row's `note`, and tell them that the app still draws it as no tax
  withheld, with the whole amount as net to the seller. List it with the unknowns at the end. Never say none
  was deducted.

Put the source and date of each purchase figure in `inputs.inputNotes` (the app shows it under "Notes on the
figures"). Rows elsewhere have their own `source`, `asOf` or `status`. `status` is how sure a figure is:
`Document verified` only if the paper was read, else `Reported`, `Scenario` or `Pending`.

## Home purchase

Ask, in this order, and only what applies:

Ask for the loan and its rate together with the price. With a price but no loan or no rate, the report
behind **Prepare meeting report** (on the **Evidence** screen) still prints an instalment and a cash still
needed, worked from 0. Tell them not to rely on or share those two lines until both are entered.

1. What to call the property, its address, plot area as advertised and as approved: `propertyName`,
   `propertyAddress`, `advertisedPlotSqFt`, `approvedPlotSqM`.
2. Price and how much loan they want: `inputs.price`, `inputs.requestedLoan`, `inputs.annualRate`,
   `inputs.years`, `inputs.closingDate`.
3. Costs, each only from a quote or paper: `inputs.stampValue`, `inputs.stampDuty`,
   `inputs.registrationFee`, `inputs.gst`, `inputs.otherFees`, `inputs.mortgageCharges`,
   `inputs.alreadyPaid`; the bank's figures `inputs.bankValuation`, `inputs.bankAcceptedCost`,
   `inputs.sanctionedLoan`. Never work out duty, tax or a valuation for them.
4. Payments made or due: one row of `payments` each (title, date, gross amount, tax deducted, paid,
   receipt). Without an amount there is no row; make a to-do instead.
5. Where it stands, papers and open questions: `homeStatus` (below), and `tasks` for to-dos.
6. Offers being compared: `banks`. Claims to check: `evidence`. Repairs: `snags`. What comes with the house:
   `furniture`. Shopping for the move: `moveIn`, which needs the month.

`homeStatus` starts as this; `asOf` is the day their account of it was true.

<!-- test: section homeStatus -->
```json
{ "asOf": "2027-01-15", "headline": "", "phases": [], "ownership": [], "documents": [], "questions": [] }
```

Add `homeStatus.loan` only from a sanction letter, and only when they have every key `HomeLoanStatus`
needs (lender, scheme, date, amount, rate, rate basis, tenure, moratorium, EMI, first EMI date, draws, what
a draw needs). Otherwise leave the whole block out, keep what is known in `inputs`, and add a to-do to get
the letter. The same for `homeStatus.construction` (builder, agreement date, contract amount, stages).

A paper: copy it to `documents/`, add a row to `homeStatus.documents` whose `bundledFile` is the file's
name exactly, with `location` saying where the original is. Videos and pictures go in `media/` (a site plan
named `PropertyPlan.jpg`), repair photos in `photos/` as `.jpg`.

## Finance

Add `financeWorkspace` only if they use it.

<!-- test: section financeWorkspace -->
```json
{ "asOf": "", "sourceNote": "", "cards": [],
  "repayment": { "jobSwitchDelayMonths": 0, "incrementAllocationPercent": 100, "isSanctioned": false } }
```

The three values in `repayment` are the app's own starting settings, not figures.

1. Bank balance and the day it was read: `financeWorkspace.bankCash`, `financeWorkspace.asOf`,
   `financeWorkspace.balanceSource`. Unknown: leave `bankCash` out and `asOf` empty. Card dues:
   `financeWorkspace.cardDues`, `financeWorkspace.cardDuesAsOf`.
2. Money coming and going, salary, spending, EMIs and SIPs included: one line in
   `financeWorkspace.roadmap.events` for each dated payment (`id`, `date`, `title`, and `kind`,
   `direction`, `amount`, `status`). Hub does not repeat a line, so write the months they confirm, and say
   what the forecast leaves out. A dated thing with an unknown amount has no `amount`.
3. Money they keep back, a floor the balance should not cross: `financeWorkspace.roadmap.reserveFloor`.
4. Savings and investments: `holdings` (value, date, source); purchases of them, for tax: `lots`.
5. Payoff goal: `financeWorkspace.repayment.debtFreeGoal`.
6. Tax year: `financeWorkspace.taxYear` with `year` `"2026-27"`, only from a payroll statement, payslip or
   Annual Information Statement figure they give. Ask which regime they are on and write `regime` as `"new"`
   or `"old"`; Hub estimates the new regime only, and says so when it is `"old"`. If they do not know, leave
   `taxYear` out. Its salary block needs all its keys.
7. Money held for someone else: `financeWorkspace.heldMoney`.

## Cards

The Cards screen reads `cards/CardsPersonal.json`, not the plan. A card needs only `id` and `productKey`;
everything else may be left out (`docs/PROFILE-FILES.md`). Ask for a nickname, issuer, network, last four
digits, limit, statement day and days to the due date. Use a `productKey` from
`Core/Sources/HubCore/Resources/CardRulesCatalog.json` when the card is one of those; any other key works
and its rewards read as not known.

<!-- test: cards -->
```json
{ "schemaVersion": 1, "profiles": [ { "id": "daily", "productKey": "daily-card" } ],
  "transactions": [], "maskTerms": [] }
```

Write the file only when there is at least one card: the app refuses a cards file that holds none.

## Health sprint

Only their routine, as they state it. Do not suggest exercise, food, medicine or targets.

<!-- test: section healthWorkspace -->
```json
{ "startDate": "", "durationDays": 100, "sourceTitle": "", "sourceDate": "", "sourceNotes": "",
  "habits": [], "milestones": [], "logs": [], "referenceSections": [], "archivedCycles": [] }
```

Ask the first day (empty if not decided), how many days (`durationDays`; 100 is the app's starting value,
say so), the daily or weekly blocks (`habits`: title, time, weekdays with 1 for Sunday, minutes) and
checkpoints (`milestones`: title, `dayOffset` with 0 for day 1).

## Job switch

`financeWorkspace.jobSwitch`: `profile` (roles, skills, the lowest fixed pay a year, remote or which
cities), `current` (fixed and bonus pay a year, notice days), `leads`. A résumé goes in `resume/` as
`resume.tex` and `resume.pdf`, only from files they name, with `facts.json` (what a rewrite may and must not
claim, in their words) and `name.txt`.

## Name, areas, connections

`settings.json`, for the import:

<!-- test: settings -->
```json
{ "name": "", "hiddenAreas": [] }
```

Areas: `home`, `money`, `health`, `homeLoan`, `cards`, `investments`, `tax`, `heldMoney`, `jobSwitch`. At
least one of the first three stays.

`hub/connection.json`, only if they run a hub or a ledger sheet: `address` and `sheetAddress`, https only.
Never a token or a key; they type the token on the phone.
