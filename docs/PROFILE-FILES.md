# Profile folder files

The folder's layout and what Hub does with each part on import is in
[template/profile/README.md](../template/profile/README.md). The plan's fields are in
[PLAN-FORMAT.md](PLAN-FORMAT.md). This page is the other files. Every one is optional, and
`python3 scripts/hub_profile.py check <folder>` reads them all.

## cards/CardsPersonal.json

```json
{
  "schemaVersion": 1,
  "profiles": [
    { "id": "sample-everyday", "productKey": "sample-everyday", "nickname": "Everyday card",
      "issuer": "Sample Bank", "network": "visa", "last4": "0000", "creditLimitINR": 100000,
      "statementDay": 5, "dueOffsetDays": 20 }
  ],
  "transactions": [],
  "maskTerms": []
}
```

A card needs `id` (yours to choose, unique, kept the same from then on) and `productKey`. Everything else may
be left out.

| Field of a card | What it takes |
| --- | --- |
| `nickname`, `issuer`, `note` | text |
| `productKey` | the card's product; one of the catalogue's keys gets its reward rules, any other reads as not known |
| `network` | `visa`, `mastercard`, `rupay`, `amex`, `diners` or `unknown` |
| `last4` | four digits, as text. Never the whole number |
| `creditLimitINR` | rupees; `sharedLimitGroup` names cards that share one limit |
| `statementDay`, `cycleEndDay` | a day of the month, 1 to 31 |
| `dueOffsetDays` | days from the statement to the due date, 0 to 60 |
| `datesEstimated` | `true` when those days are your estimate |
| `anniversary` | `"MM-DD"`, when the card year starts |
| `isDebit`, `active` | `true` or `false` |
| `chasingMilestoneIds`, `plannedBills`, `acceptedSpendTypes`, `billPayments` | written by the app |

`maskTerms` is a list of words, such as your name, hidden from statement text before it goes anywhere.

`transactions` are charges: each needs `id`, `cardId`, `date` (`YYYY-MM-DD`) and `amountINR`, and may have
`description`, `merchantKey`, `category`, `channel`, `direction` (`debit` or `credit`) and `kind`. A row you
write by hand is provisional until a statement brings the same charge.

An exported folder also has, and you would not normally write:

| Field | What it is |
| --- | --- |
| `statements` | the imported statements: period, due date, totals, rewards |
| `ruleOverrides` | reward rules you checked and approved, with earlier versions |
| `quarantinedOverrides` | rules set aside as wrong |
| `lastRulesRefresh` | when the rules were last checked |

A `transactions` row whose `statementId` names one of `statements` belongs to it.

**Importing** adds cards the phone does not have and updates the ones it has from what the file states; a
field you leave out keeps the phone's value. Statements and charges are added: a statement the phone already
has for the same period is not added again, and one you removed on the phone stays removed. A charge goes only
where importing the statement itself would replace it: a typed one that a statement accounts for, or a yearly
statement's row for a month that has its own statement. A rule you approved later on the phone stays.
A build with `--profile` is gentler: at launch it only **adds** cards and rows, so a change you made on the
phone is never undone by the file.

## settings.json

```json
{ "name": "Sam", "hiddenAreas": ["health"] }
```

`name` is the name behind the round button. `hiddenAreas` lists the areas switched off: `home`, `money`,
`health`, `homeLoan`, `cards`, `investments`, `tax`, `heldMoney`, `jobSwitch`. Built into an app with
`--profile` this file is not used; import the folder.

## resume/

| File | What it is |
| --- | --- |
| `resume.tex`, `resume.pdf` | the main résumé |
| `facts.json` | what an AI rewrite may and must not claim |
| `name.txt` | one line: the name the PDF is shared under |
| `index.json`, `versions/<id>.tex`, `versions/<id>.pdf` | the earlier copies, as the app keeps them (written by an export) |

`facts.json` is your own JSON. It is sent as text with a rewrite, so name things plainly:

```json
{
  "mayClaim": ["Software engineer at Sample Company since 2022"],
  "mustNotClaim": ["Managing a team"]
}
```

The earlier copies come in only when the phone keeps none of its own, and only if `index.json` names files
that are all there and every `fileName` is a plain file name. Edit `resume.tex` or `resume.pdf`, not the files in `versions/`: the import gives the
main copy what those two hold. A build with `--profile` includes the main résumé and not the copies.

## photos/

The pictures of repairs, `.jpg` only, under the names the plan's `snags[].photoNames` give. Not built into an
app with `--profile`; import the folder.

## hub/connection.json

```json
{ "address": "https://hub.example.com", "sheetAddress": "https://script.google.com/macros/s/.../exec" }
```

Addresses only. An import fills them into the connection screens; the token is yours to type. Never put a
token or a key in a profile.
