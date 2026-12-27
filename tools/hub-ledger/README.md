# Hub ledger

A Google Sheet ("Hub ledger", tabs Leads, Agenda, Inbox and Read me) that the owner and any assistant can edit
with their own Google access. The Hub app reads and writes it through `Code.gs`, a web app bound to the sheet.
`Code.gs` is the contract between the two.

## Deploy (owner, once)

1. Open the sheet, then Extensions > Apps Script.
2. Paste `Code.gs` over the editor's contents and save.
3. Deploy > New deployment > Web app. Execute as: Me. Who has access: Anyone.
4. Copy the URL ending in `/exec` and paste it into Hub: Finance > Job switch > Shared ledger > Connect.

The first app to connect receives the key; Hub ledger > Reset connection in the sheet menu forgets it, which is
needed before another phone can connect. After changing `Code.gs`, use Deploy > Manage deployments > Edit >
New version, so the URL stays the same.

## Check

    node test.js        # Code.gs against an in-memory sheet (sheet.js)
    node samples.js     # one answer of each kind; its output is the Swift tests' fixture
    node serve.js 8787  # the same script on 127.0.0.1, for the Swift end-to-end test
