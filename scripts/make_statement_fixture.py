#!/usr/bin/env python3
"""Write the fictional savings statement that the held-money tests read.

    uv run --with openpyxl scripts/make_statement_fixture.py

writes Core/Tests/HubCoreTests/Fixtures/ExampleSavingsStatement.xlsx in the layout of the owner's bank's
financial-year export: deflated parts, a shared-strings table, dates as text
("01-Apr-2026"), amounts as numbers (t="n"), the account block and the totals block (labels in one row,
values in the next) above a header on row 22, transactions from row 23, the footer the bank writes under
them, and a second sheet of notes. Every name, number and amount here is invented.

The footer, as measured on the bank's export on 7 Dec 2026: two empty rows; a row with no transaction date,
"Total" in the Value Date column, the debit total (with float noise) and the credit total in their columns and
no balance; an empty row; "Total number of Debits" and "Total number of Credits" in the Value Date column with
their counts in the column after it; an empty row; "End of the Statement" in that column.

The two interest credits are worked out with the rule the engine uses (slabs 3.65% up to 1 L and 7.3% above,
on each day's value-dated balance less that day's interest credit, / 365, rounded to the rupee), so a test
can check that a credited month reconciles. April is credited on its last day and May on 1 June, the two
ways a credit maps to its month. One cheque is valued two days after it was posted, so value-dated balances
differ from the running balance. Zip timestamps and the document dates are fixed, so a rerun writes the same
bytes.
"""

import io
import re
import zipfile
from datetime import date, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path

from openpyxl import Workbook

OUT = Path(__file__).resolve().parent.parent / "Core/Tests/HubCoreTests/Fixtures/ExampleSavingsStatement.xlsx"
SLABS = [(100_000, 3.65), (None, 7.3)]
OPENING = 250_000.00
START, END = date(2026, 4, 1), date(2026, 6, 20)
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
INTEREST = "INTEREST CREDIT"

# (posted, value date, particulars, cheque, debit, credit); the interest credits are filled in below.
ROWS = [
    [date(2026, 4, 3), date(2026, 4, 3), "UPI/EXAMPLE GROCER/400100", None, 2_450.00, None],
    [date(2026, 4, 10), date(2026, 4, 10), "IMPS/EXAMPLE PERSON/DEPOSIT", None, None, 100_000.00],
    [date(2026, 4, 15), date(2026, 4, 15), "ATM WDL/EXAMPLE CITY", None, 5_000.00, None],
    [date(2026, 4, 22), date(2026, 4, 22), "UPI/EXAMPLE PHARMACY/400200", None, 1_234.56, None],
    [date(2026, 4, 30), date(2026, 4, 30), INTEREST, None, None, None],
    [date(2026, 5, 2), date(2026, 5, 2), "UPI/EXAMPLE LANDLORD/RENT", None, 25_000.00, None],
    [date(2026, 5, 10), date(2026, 5, 12), "CHQ DEP/EXAMPLE PARTY", "000123", None, 15_000.00],
    [date(2026, 5, 20), date(2026, 5, 20), "UPI/EXAMPLE TRAVEL/400300", None, 12_000.00, None],
    [date(2026, 6, 1), date(2026, 6, 1), INTEREST, None, None, None],
    [date(2026, 6, 5), date(2026, 6, 5), "NEFT/EXAMPLE EMPLOYER LTD/SALARY", None, None, 85_000.00],
    [date(2026, 6, 12), date(2026, 6, 12), "UPI/EXAMPLE SHOP/400400", None, 3_210.00, None],
    [date(2026, 6, 18), date(2026, 6, 18), "BILLPAY/EXAMPLE POWER", None, 1_890.40, None],
]


def text(day):
    return f"{day.day:02d}-{MONTHS[day.month - 1]}-{day.year}"


def annual(balance):
    total, lower = 0.0, 0.0
    for upper, rate in SLABS:
        if balance <= lower:
            break
        top = balance if upper is None else min(balance, upper)
        total += (top - lower) * rate / 100
        lower = upper if upper is not None else balance
    return total


def interest_bearing(day):
    """The value-dated balance at the day's close, less any interest credited that day."""
    balance = OPENING
    for _, value, particulars, _, debit, credit in ROWS:
        if value <= day and credit is not None and not (particulars == INTEREST and value == day):
            balance += credit
        if value <= day and debit is not None:
            balance -= debit
    return balance


def credit_month(first, last):
    total, day = 0.0, first
    while day <= last:
        total += annual(interest_bearing(day)) / 365
        day += timedelta(days=1)
    return float(Decimal(total).quantize(Decimal("1"), rounding=ROUND_HALF_UP))


ROWS[4][5] = credit_month(date(2026, 4, 1), date(2026, 4, 30))
ROWS[8][5] = credit_month(date(2026, 5, 1), date(2026, 5, 31))

running, balances = OPENING, []
for row in ROWS:
    running = round(running - (row[4] or 0) + (row[5] or 0), 2)
    balances.append(running)
total_debit = round(sum(row[4] or 0 for row in ROWS), 2)
total_credit = round(sum(row[5] or 0 for row in ROWS), 2)

book = Workbook()
sheet = book.active
sheet.title = "Statement"


def put(row, values):
    for column, value in enumerate(values, start=1):
        if value is not None:
            sheet.cell(row=row, column=column, value=value)


put(1, ["EXAMPLE BANK LIMITED"])
put(2, ["Statement of account"])
put(4, ["ACCOUNT NAME", "EXAMPLE CUSTOMER"])
put(5, ["ACCOUNT NUMBER", "000012340042"])
put(6, ["ACCOUNT TYPE", "SAVINGS"])
put(7, ["BRANCH", "EXAMPLE CITY MAIN"])
put(8, ["CURRENCY", "INR"])
put(11, ["STATEMENT PERIOD", f"{text(START)} TO {text(END)}"])
put(18, ["Opening Balance", "Total Debit", "Total Credit", "Closing Balance"])
put(19, [OPENING, total_debit, total_credit, balances[-1]])
put(22, ["Transaction Date", "Value Date", "Particulars", "Cheque Number", "Debit", "Credit", "Balance"])
for index, (row, balance) in enumerate(zip(ROWS, balances)):
    posted, value, particulars, cheque, debit, credit = row
    put(23 + index, [text(posted), text(value), particulars, cheque, debit, credit, balance])
footer = 23 + len(ROWS) + 2
# The bank's float noise on the debit total; the reader must compare within a paisa, not exactly.
put(footer, [None, "Total", None, None, total_debit + 2e-9, total_credit])
put(footer + 2, [None, "Total number of Debits", sum(1 for row in ROWS if row[4])])
put(footer + 3, [None, "Total number of Credits", sum(1 for row in ROWS if row[5])])
put(footer + 5, [None, None, "End of the Statement"])

notes = book.create_sheet("Notes")
notes["A1"] = "This is a computer generated statement and needs no signature."
notes["A2"] = "Interest on savings is credited monthly."

packed = io.BytesIO()
book.save(packed)
with zipfile.ZipFile(packed) as source:
    parts = {info.filename: source.read(info.filename) for info in source.infolist()}

# openpyxl 3.1 writes text cells inline (t="inlineStr"); the bank's export keeps them in a shared-strings
# table, so the text moves there and each cell keeps only its index.
shared, index = [], {}


def to_shared(match):
    attributes, value = match.group(1), match.group(2)
    if value not in index:
        index[value] = len(shared)
        shared.append(value)
    return b'<c %s t="s"><v>%d</v></c>' % (attributes, index[value])


inline = re.compile(rb'<c ([^>]*?) t="inlineStr"><is><t>(.*?)</t></is></c>')
for name in [name for name in parts if name.startswith("xl/worksheets/")]:
    parts[name] = inline.sub(to_shared, parts[name])
parts["xl/sharedStrings.xml"] = (
    b'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    b'<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" uniqueCount="%d">' % len(shared)
    + b"".join(b"<si><t>%s</t></si>" % value for value in shared) + b"</sst>")
parts["[Content_Types].xml"] = parts["[Content_Types].xml"].replace(
    b"</Types>", b'<Override PartName="/xl/sharedStrings.xml" ContentType="application/'
    b'vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/></Types>')
parts["xl/_rels/workbook.xml.rels"] = parts["xl/_rels/workbook.xml.rels"].replace(
    b"</Relationships>", b'<Relationship Type="http://schemas.openxmlformats.org/officeDocument/2006/'
    b'relationships/sharedStrings" Target="sharedStrings.xml" Id="rIdShared"/></Relationships>')
parts["docProps/core.xml"] = re.sub(rb"(<dcterms:(?:created|modified)[^>]*>)[^<]*", rb"\g<1>2026-01-01T00:00:00Z",
                                    parts["docProps/core.xml"])

fixed = (2026, 1, 1, 0, 0, 0)
OUT.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as target:
    for name, data in parts.items():
        target.writestr(zipfile.ZipInfo(name, date_time=fixed), data, compress_type=zipfile.ZIP_DEFLATED)

print(f"wrote {OUT.relative_to(Path.cwd()) if OUT.is_relative_to(Path.cwd()) else OUT}")
print(f"rows {len(ROWS)}, interest credits {ROWS[4][5]:.2f} (Apr) {ROWS[8][5]:.2f} (May), "
      f"debits {total_debit:.2f}, credits {total_credit:.2f}, closing {balances[-1]:.2f}")
