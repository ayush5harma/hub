#!/usr/bin/env python3
"""Write the fictional loan account statement that the statement-upload tests read.

    python3 scripts/make_loan_statement_fixture.py

writes Core/Tests/HubCoreTests/Fixtures/ExampleLoanStatement.xlsx in the layout measured on the bank's
loan account export on 24 Dec 2026: one sheet "Report"; every cell a string held inline (no
sharedStrings.xml part); the header block one cell per row in column A; the table from column B, with line
breaks inside some headings; dates day first; amounts as text with a leading space and Indian grouping, a
lone space for an empty one; balances suffixed DR (owed) or CR; merged ranges and an image part; a footer
under the table. Every name, number and amount here is invented.

The rows carry the export's quirks: the sanction as a memo that does not move the balance, a charge printed
twice with the balance moving once, a "CHARGE DEMAND" memo, the charges then paid by a deposit, releases,
month-end interest and repayments.

The releases, the September and October interest and their dates are the DEMO loan's in
scripts/make_demo_rich_seed.py, unshifted (the seed's ANCHOR, 16 Nov 2026), so an upload on that seed finds
some of them already recorded. New against the seed: its second draw released on 10 Nov, the two repayments
(the second pays October's interest and prepays the rest) and November's interest.

Zip timestamps are fixed, so a rerun writes the same bytes.
"""

import struct
import zipfile
import zlib
from pathlib import Path
from xml.sax.saxutils import escape

OUT = Path(__file__).resolve().parent.parent / "Core/Tests/HubCoreTests/Fixtures/ExampleLoanStatement.xlsx"

HEADER = [
    "Example Bank A\nSAMPLE NAGAR.\n1 EXAMPLE ROAD.",
    "Branch Code: 100",
    "IFSC Code: EXAM0000100",
    "Account Number: 1234567890",
    "Product Type: ExampleHome Ln(Plot cum Con)",
    "Mr. EXAMPLE BUYER",
    "7 SAMPLE NAGAR",
    "EXAMPLE TOWN",
    "Statement Date :Mon Nov 30 18:05:09 IST 2026",
    "Email: D",
    "Cleared Balance: 2800000.000",
    "Drawing Power:",
    "STATEMENT OF ACCOUNT from 22/09/2026 to 30/11/2026",
]
HEADINGS = ["Post Date", "Value\nDate", "Branch\nCode", "Cheque\nNumber", "Transaction Description", "Debit", "Credit", "Balance"]

# (date, description, debit, credit) in paise. The balance is worked out below; "memo" rows leave it alone.
ROWS = [
    ("22/09/2026", "LOAN SANCTIONED", 750_000_000, 0, "memo"),
    ("22/09/2026", "Documentation Charges", 135_000, 0, ""),
    ("22/09/2026", "GST", 24_300, 0, ""),
    ("22/09/2026", "CIC Consumer Charge", 20_000, 0, ""),
    ("22/09/2026", "CIC Consumer Charge", 20_000, 0, "memo"),
    ("22/09/2026", "CHARGE DEMAND", 0, 179_300, "memo"),
    ("22/09/2026", "DEPOSIT TRANSFER", 0, 179_300, ""),
    ("29/09/2026", "TO TRF UPI EXAMPLE SELLER", 400_000_000, 0, ""),
    ("30/09/2026", "PART PERIOD INTEREST", 184_110, 0, ""),
    ("03/10/2026", "BY TRANSFER", 0, 184_110, ""),
    ("31/10/2026", "INTEREST", 2_853_699, 0, ""),
    ("10/11/2026", "TO TRF UPI EXAMPLE BUILDER", 70_000_000, 0, ""),
    ("20/11/2026", "BY TRANSFER", 0, 5_000_000, ""),
    ("30/11/2026", "INTEREST", 3_041_250, 0, ""),
]


def grouped(paise):
    rupees, rest = divmod(abs(paise), 100)
    text = str(rupees)
    head, tail = text[:-3], text[-3:]
    groups = []
    while head:
        groups.insert(0, head[-2:])
        head = head[:-2]
    return ",".join(groups + [tail]) + f".{rest:02d}"


def amount(paise):
    return f" {grouped(paise)}" if paise else " "


table, owed = [], 0
for posted, words, debit, credit, kind in ROWS:
    if kind != "memo":
        owed += debit - credit
    table.append([posted, posted, "100", " ", words, amount(debit), amount(credit),
                  f" {grouped(owed)} {'DR' if owed > 0 else 'CR'}"])

LETTERS = "ABCDEFGHI"
cells = {}
for index, line in enumerate(HEADER, start=1):
    cells[index] = [("A", line)]
head_row = len(HEADER) + 2
cells[head_row] = list(zip(LETTERS[1:], HEADINGS))
for offset, values in enumerate(table, start=1):
    cells[head_row + offset] = list(zip(LETTERS[1:], values))
footer = head_row + len(table) + 2
cells[footer] = [("B", "* Statement Downloaded By EXAMPLE BUYER on 30/11/2026")]
cells[footer + 1] = [("B", "Unless the constituent notifies the bank of any discrepancy, the entries are taken as correct.")]
cells[footer + 3] = [("B", "END OF STATEMENT - from Internet Banking.")]


def cell(ref, value):
    return f'<c r="{ref}" t="inlineStr"><is><t xml:space="preserve">{escape(value)}</t></is></c>'


rows_xml = "".join(
    f'<row r="{number}">' + "".join(cell(f"{column}{number}", value) for column, value in cells[number]) + "</row>"
    for number in sorted(cells))
merges = [f"A{number}:I{number}" for number in range(1, len(HEADER) + 1)]
merges += [f"B{footer}:I{footer}", f"B{footer + 1}:I{footer + 1}", f"B{footer + 3}:I{footer + 3}"]
merge_xml = f'<mergeCells count="{len(merges)}">' + "".join(f'<mergeCell ref="{m}"/>' for m in merges) + "</mergeCells>"


def png():
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    # A single grey pixel: the export carries the bank's logo here.
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\x00\x80")) + chunk(b"IEND", b""))


XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PACKAGE = "http://schemas.openxmlformats.org/package/2006/relationships"
DRAWING = "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"
A = "http://schemas.openxmlformats.org/drawingml/2006/main"


def relationships(*pairs):
    return XML + f'<Relationships xmlns="{PACKAGE}">' + "".join(
        f'<Relationship Id="rId{index}" Type="{REL}/{kind}" Target="{target}"/>'
        for index, (kind, target) in enumerate(pairs, start=1)) + "</Relationships>"


parts = {
    "[Content_Types].xml": XML + '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
    '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
    '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>'
    "</Types>",
    "_rels/.rels": relationships(("officeDocument", "xl/workbook.xml")),
    "xl/workbook.xml": XML + f'<workbook xmlns="{MAIN}" xmlns:r="{REL}"><sheets>'
    '<sheet name="Report" sheetId="1" r:id="rId1"/></sheets></workbook>',
    "xl/_rels/workbook.xml.rels": relationships(("worksheet", "worksheets/sheet1.xml")),
    "xl/worksheets/sheet1.xml": XML + f'<worksheet xmlns="{MAIN}" xmlns:r="{REL}"><sheetData>{rows_xml}</sheetData>'
    f'{merge_xml}<drawing r:id="rId1"/></worksheet>',
    "xl/worksheets/_rels/sheet1.xml.rels": relationships(("drawing", "../drawings/drawing1.xml")),
    "xl/drawings/drawing1.xml": XML + f'<xdr:wsDr xmlns:xdr="{DRAWING}" xmlns:a="{A}" xmlns:r="{REL}"><xdr:oneCellAnchor>'
    '<xdr:from><xdr:col>8</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>0</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>'
    '<xdr:ext cx="9525" cy="9525"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id="1" name="logo"/><xdr:cNvPicPr/></xdr:nvPicPr>'
    '<xdr:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>'
    '<xdr:spPr><a:prstGeom prst="rect"/></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor></xdr:wsDr>',
    "xl/drawings/_rels/drawing1.xml.rels": relationships(("image", "../media/image1.png")),
    "xl/media/image1.png": png(),
}

OUT.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(OUT, "w") as target:
    for name, data in parts.items():
        info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
        target.writestr(info, data.encode() if isinstance(data, str) else data, compress_type=zipfile.ZIP_DEFLATED)

print(f"wrote {OUT.relative_to(Path.cwd()) if OUT.is_relative_to(Path.cwd()) else OUT}")
print(f"rows {len(ROWS)}, merged ranges {len(merges)}, closing {grouped(owed)} DR")
