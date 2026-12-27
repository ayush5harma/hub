#!/usr/bin/env python3
"""Write the fictional bank statement that the "Update from files" tests pick.

    python3 scripts/make_tax_import_fixture.py

writes Core/Tests/HubCoreTests/Fixtures/ExampleTaxBankStatement.xlsx in the layout of an SBI statement:
opening 1,00,000, two savings interest credits of 2,000 and 1,000, one payment of
15,000 to the tax department, closing 88,000. Every name, number and amount here is invented. Only the standard
library is used, and zip timestamps are fixed, so a rerun writes the same bytes.
"""

import zipfile
from pathlib import Path
from xml.sax.saxutils import escape

OUT = Path(__file__).resolve().parent.parent / "Core/Tests/HubCoreTests/Fixtures/ExampleTaxBankStatement.xlsx"

ROWS = [
    ["State Bank of India"],
    ["Account Name  :  Mr. Example Person"],
    ["Account Number  :  00000012345"],
    ["Statement From  :  01-04-2026  to  25-12-2026"],
    [],
    ["Date", "Details", "Ref No/Cheque No", "Debit", "Credit", "Balance"],
    ["25/06/2026", "INTEREST CREDIT--", "", "", "2,000.00", "1,02,000.00"],
    ["14/09/2026", "INB Central Board of Direct T--", "", "15,000.00", "", "87,000.00"],
    ["25/09/2026", "INTEREST CREDIT--", "", "", "1,000.00", "88,000.00"],
    [],
    ["Statement Summary : 01-04-2026  To  25-12-2026"],
    ["Brought Forward", "Dr Count", "Cr Count", "Total Debits", "Total Credits", "Closing Balance"],
    ["1,00,000.00CR", "1", "2", "15,000.00", "3,000.00", "88,000.00CR"],
]

NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
RELATIONSHIPS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def sheet() -> str:
    rows = []
    for number, row in enumerate(ROWS, start=1):
        cells = "".join(
            f'<c r="{"ABCDEF"[column]}{number}" t="inlineStr"><is><t>{escape(text)}</t></is></c>'
            for column, text in enumerate(row) if text)
        rows.append(f'<row r="{number}">{cells}</row>')
    return f'<worksheet xmlns="{NS}"><sheetData>{"".join(rows)}</sheetData></worksheet>'


PARTS = {
    "xl/workbook.xml": f'<workbook xmlns="{NS}" xmlns:r="{RELATIONSHIPS}"><sheets>'
                       '<sheet name="Statement" sheetId="1" r:id="rId1"/></sheets></workbook>',
    "xl/_rels/workbook.xml.rels": f'<Relationships><Relationship Id="rId1" Type="{RELATIONSHIPS}/worksheet" '
                                  'Target="worksheets/sheet1.xml"/></Relationships>',
    "xl/worksheets/sheet1.xml": sheet(),
}

with zipfile.ZipFile(OUT, "w") as book:
    for name, text in PARTS.items():
        info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        book.writestr(info, text)
print(f"Wrote {OUT}")
