# Hub ledger

A Google Sheet ("Hub ledger", tabs Leads, Agenda, Inbox and, if shared, Snapshot) that the owner and any assistant can edit
with their own Google access. The Hub app reads and writes it through `Code.gs`, a web app bound to the sheet.
`Code.gs` is the contract between the two.

## Make the sheet (owner, once)

The sheet is yours, in your own Google Drive. Nothing here makes it for you.

1. Open [sheets.new](https://sheets.new) and give the sheet a name, for example "Hub ledger".
2. Make three tabs named exactly `Leads`, `Agenda` and `Inbox` (rename the first one, add two).
3. In each tab, copy its line below and paste it into cell **A1**. The words are separated by tabs, so they
   land in separate columns. If they land in one cell, use Data > Split text to columns.

**Leads**

```text
Company	Role	Pay	Work mode	Location	Link	Where found	Found on	Status	Note	Next date	Updated on	Updated by
```

**Agenda**

```text
Date	Time	Area	Item	Status	Detail
```

**Inbox**

```text
Added on	Added by	Kind	Title	Date	Amount	Detail	Link	Status	Handled on
```

The script finds columns by these names, not by position, and answers "layout_changed" when a tab or a name is
missing. A "Read me" tab of your own notes is optional; the script does not read it.

What the columns take: **Work mode** is `remote`, `hybrid`, `office` or `unknown`; a lead's **Status** is `new`,
`shortlisted`, `applied`, `interviewing`, `offer`, `rejected` or `skipped`; an inbox **Kind** is `task`, `bill`,
`date` or `note`; dates are written `YYYY-MM-DD`.

## The Snapshot tab

Off until you switch on **Share headline figures** in Hub. The script creates the tab the first time figures
arrive, so there is nothing to make by hand. Each sync replaces its rows, and Hub syncs whenever it opens or comes
to the front. Switching the toggle off empties it on the next sync, and **Disconnect** empties it first; if it
cannot, Hub says so, and deleting the tab removes the figures. Columns: **Area**, **Section**, **Item**, **Value**,
**As of**, **Note**, at most 200 rows; past that the longest lists are cut and the last line says by how many.

The script never fails a sync over this tab. If you rename a column it stops writing there and Hub says why (it
can still empty the tab). A tab of your own called Snapshot, with other columns, is left as it is.

It holds your bank and account balances, investments, tax, card bills, money held for others (with the person's
name), job-switch counts, house, loan and move-in figures, and the health sprint's day, training blocks and the
date of the next checkpoint. Four or more digits together in a name or title are masked. Figures the app does not know have no row. Parts of the app you have switched off are left out.
Anyone, or any assistant, who can open the sheet can read all of it.

**If your sheet was set up before this tab existed**, paste the new `Code.gs` over the old one and deploy a new
version (below). Until then Hub says the script is older and writes no figures; everything else keeps working.

## Deploy the script (owner, once)

1. In the sheet, open Extensions > Apps Script.
2. Paste `Code.gs` over the editor's contents and save.
3. Deploy > New deployment > Web app. Execute as: Me. Who has access: Anyone. Google asks you to authorise your
   own script the first time.
4. In the sheet, choose Hub ledger > Allow a phone to connect (reload the sheet if the menu is missing).
5. Within 10 minutes, copy the URL ending in `/exec` and paste it into Hub: Finance > Job switch > Shared
   ledger > Connect.

"Anyone" means anyone who has the URL can call the script, so treat the URL as private. Only the app holding the
key can read or write rows.

The app that connects receives the key. Outside those 10 minutes no new key is given. Hub ledger > Reset
connection forgets the key, which is needed before another phone can connect.
After changing `Code.gs`, use Deploy > Manage deployments > Edit > New version, so the URL stays the same.

## Check

    node test.js        # Code.gs against an in-memory sheet (sheet.js)
    node samples.js     # one answer of each kind; its output is the Swift tests' fixture
    node serve.js 8787  # the same script on 127.0.0.1, for the Swift end-to-end test
