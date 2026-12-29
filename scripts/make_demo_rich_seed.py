#!/usr/bin/env python3
"""Write Hub/Resources/DemoRichPlan.json: the example plan plus FICTIONAL rows for every
screen that is empty on the example seed (a Health sprint with its week plan, a home loan, banks,
evidence, journey tasks, snags, furniture, payments, holdings and tax lots).

Every name, amount and date here is invented for screenshots. Never put the owner's data in it.
Dates are written against ANCHOR; a DEBUG build launched with -HubDemoRich shifts every
yyyy-MM-dd string by (today - ANCHOR) days, so the sprint is always on day 27 and the tour
screenshots stay comparable from one day to the next.

Run from any directory: python3 scripts/make_demo_rich_seed.py
"""
from __future__ import annotations

import datetime
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXAMPLE = ROOT / "Hub/Resources/ExamplePlan.json"
OUTPUT = ROOT / "Hub/Resources/DemoRichPlan.json"
# Keep in step with DemoSeed.anchor in Hub/DemoSeed.swift.
ANCHOR = datetime.date(2026, 11, 16)


def day(offset: int) -> str:
    return (ANCHOR + datetime.timedelta(days=offset)).isoformat()


plan = json.loads(EXAMPLE.read_text())
plan["title"] = "Home Purchase · Fictional demo"
plan["propertyName"] = "Fictional villa 7"
plan["propertyAddress"] = "7 Example Lane, Sample Nagar (fictional)"
plan["generalNotes"] = "Fictional demonstration data for screenshots. Not a real plan."
plan.pop("pendingPatches", None)

inputs = plan["inputs"]
inputs.update(
    price=11_500_000, requestedLoan=8_000_000, annualRate=8.4, years=20,
    stampValue=11_500_000, stampDuty=862_500, registrationFee=345_000, otherFees=40_000,
    alreadyPaid=200_000, tokenRequested=200_000, bankCash=650_000,
    emergencyReserve=450_000, operatingReserve=150_000, cardDues=38_000,
    monthlyNetIncome=190_000, monthlySpending=72_000, otherMonthlyEMIs=0, monthlySIPs=25_000,
    closingDate=day(74),
    inputNotes="Fictional amounts for the demo seed. GST and mortgage charges are left unknown on purpose.",
)

plan["banks"] = [
    dict(id="demo-bank-a", name="Example Bank A", product="Home loan, floating", rate=8.4, offsetRate=None,
         quotedOn=day(-9), status="Provider snapshot", servicing="Branch in Sample Nagar",
         structure="Plot and construction in stages", costs="0.5% processing, capped",
         questions=["Is the rate linked to an external benchmark?"], sourceURLs=["https://example.com/bank-a"],
         notes="Fictional quote."),
    dict(id="demo-bank-b", name="Example Bank B", product="Home loan with offset", rate=8.75, offsetRate=8.75,
         quotedOn=day(-4), status="Reported", servicing="Online", structure="Single disbursal",
         costs="Flat fee", questions=[], sourceURLs=[], notes="Fictional quote; offset account available."),
]
plan["evidence"] = [
    dict(id="demo-ev-title", title="Title search report", summary="Fictional: 30-year chain reviewed, no encumbrance shown.",
         status="Document verified", asOf=day(-12), source="Fictional advocate", url=None, important=True),
    dict(id="demo-ev-map", title="Approved layout plan", summary="Fictional: plot 7 matches the approved layout.",
         status="Reported", asOf=day(-20), source="Fictional builder", url=None, important=False),
    dict(id="demo-ev-rate", title="Guideline value", summary="Fictional: rate per sq m still to be confirmed.",
         status="Pending", asOf=day(-2), source="To confirm", url=None, important=True),
]
# One of each group, one with a planned use, one unsorted and one older than 45 days.
plan["holdings"] = [
    dict(id="demo-hold-fund", name="Example index fund", value=820_000, invested=700_000, asOf=day(-15),
         status="Provider snapshot", source="Fictional fund statement", note="Long-term; not for the purchase.",
         access="anytime", plannedUse="Sell 1 Apr, goes to the loan"),
    dict(id="demo-hold-fd", name="Example fixed deposit", value=500_000, invested=480_000, asOf=day(-15),
         status="Provider snapshot", source="Fictional bank statement", note="", access="locked", availableOn=day(196)),
    dict(id="demo-hold-pf", name="Example provident fund", value=640_000, asOf=day(-80),
         status="Document verified", source="Fictional passbook", note="", access="locked"),
    dict(id="demo-hold-gold", name="Example gold bond", value=150_000, asOf=day(-15),
         status="Reported", source="Fictional note", note=""),
]
plan["lots"] = [
    dict(id="demo-lot-1", instrument="Example index fund", folio="DEMO-001", acquiredOn=day(-700), units=1200,
         unitCost=250, taxClass="Equity / equity-oriented fund", exitLoadPercent=0, exitLoadDays=0, sttPercent=0.001),
    dict(id="demo-lot-2", instrument="Example index fund", folio="DEMO-001", acquiredOn=day(-200), units=900,
         unitCost=330, taxClass="Equity / equity-oriented fund", exitLoadPercent=1, exitLoadDays=365, sttPercent=0.001),
]
plan["tasks"] = plan["tasks"] + [
    dict(id="demo-task-docs", stage="meeting", title="Collect the fictional document set",
         detail="Sale deed chain, layout approval, tax receipts.", required=True, complete=True, dueDate=day(-20), notes=""),
    dict(id="demo-task-title", stage="Title & inspection", title="Advocate's title opinion",
         detail="Fictional: report received.", required=True, complete=True, dueDate=day(-12), notes=""),
    dict(id="demo-task-inspect", stage="Title & inspection", title="Structural inspection",
         detail="Fictional engineer visit.", required=True, complete=False, dueDate=day(6), notes=""),
    dict(id="demo-task-agree", stage="Sale agreement", title="Draft agreement with refund clause",
         detail="Fictional: refund if the loan is not sanctioned.", required=True, complete=False, dueDate=day(18), notes=""),
    dict(id="demo-task-sanction", stage="Loan sanction", title="Sanction letter from Example Bank A",
         detail="Fictional.", required=True, complete=False, dueDate=day(40), notes=""),
]
# The demo is set after registration: the pre-purchase checks are done and the open
# to-dos are the house's own, one of them overdue so the Home alert has something to show.
for task in plan["tasks"]:
    if task["id"].startswith("demo-task-"):
        task["complete"] = True
plan["tasks"] = plan["tasks"] + [
    dict(id="demo-task-mutation", stage="After purchase", title="Apply for the property tax mutation",
         detail="Fictional: municipal office, with a copy of the registered deed.", required=True, complete=False,
         dueDate=day(-3), notes="",
         # A to-do's web page with the number to paste into its search box; example.com and an invented number.
         link=dict(title="Check the case status", url="https://example.com/case-status",
                   note="Fictional case DEMO-0042/2026"),
         # A live check with one earlier answer and no stage yet, so Check now (the stub in a demo
         # launch) shows a change. Invented number, court and dates; "InProces" is the portal's own word.
         # checkedAt is a date-time, which the seed's day shift leaves alone: it always reads weeks old.
         liveCheck=dict(kind="mpRCMSApplicationStatus", reference="DEMO-APP-0042",
                        lastResult=dict(checkedAt="2026-11-14T05:30:00Z", status="InProces",
                                        caseNumber="DEMO-0042/2026", court="Fictional revenue court, Example tehsil",
                                        filedOn=day(-10)))),
    dict(id="demo-task-land", stage="After purchase", title="Check the land record shows your name",
         detail="Fictional: the land records portal lists the plot's owners; the name should appear after the mutation.",
         required=True, complete=False, dueDate=day(12), notes="",
         # A land-record live check with one earlier answer (name not on the record yet), so Check now (the
         # stub in a demo launch) shows a change. Invented village id, survey number and name; the digest
         # is 16 arbitrary hex characters. checkedAt is a date-time, which the seed's day shift leaves alone.
         liveCheck=dict(kind="mpBhulekhOwnerRecord", reference="123/4",
                        landRecord=dict(villageID=900001, place="Fictional village, Example tehsil",
                                        surveys=[dict(surveyNo="123/4")], lookFor=["Test Person Example"]),
                        lastResult=dict(checkedAt="2026-11-14T05:30:00Z", status="notListed", ownerListed=False,
                                        ownerCount=3, area="0.0850", landUse="Agriculture",
                                        recordDigest="00112233445566ff"))),
    dict(id="demo-task-bills", stage="Funds & payments", title="Send the slab bills to the bank",
         detail="Fictional: the bank asks for bills before the next draw.", required=True, complete=False,
         dueDate=day(9), notes="",
         # A fictional reminder id: no simulator has it, so the row shows the fallback note.
         reminderID="DEMO-REMINDER-0001"),
    dict(id="demo-task-insure", stage="After purchase", title="Insure the house under construction",
         detail="Fictional: a builder's all-risk cover or a home policy.", required=False, complete=False,
         dueDate=day(25), notes=""),
    dict(id="demo-task-inspect-final", stage="Possession & repairs", title="Book the possession inspection",
         detail="Fictional: an engineer walks the house before the keys.", required=True, complete=False,
         dueDate=day(218), notes=""),
    dict(id="demo-task-old-offer", stage="Sale agreement", title="Compare the second offer",
         detail="Fictional: no longer applies after registration.", required=False, complete=False,
         dueDate="", notes="", retired=True),
]
plan["snags"] = [
    dict(id="demo-snag-1", room="Kitchen", issue="Fictional: tap leaks at the joint", agreedFix="Replace the cartridge",
         responsible="Fictional builder", dueDate=day(30), status="Builder agreed", notes="", photoNames=[]),
    dict(id="demo-snag-2", room="Bedroom 2", issue="Fictional: hairline crack above the window", agreedFix="",
         responsible="", dueDate="", status="Open", notes="Ask the engineer.", photoNames=[]),
]
plan["furniture"] = [
    dict(id="demo-furn-1", name="Modular kitchen", disposition="Included", condition="Good", agreedValue=150_000,
         confirmed=True, notes=None),
    dict(id="demo-furn-2", name="Wardrobes (2)", disposition="To confirm", condition="Inspect", agreedValue=None,
         confirmed=False, notes="Fictional."),
]
plan["payments"] = [
    dict(id="demo-pay-token", title="Token", date=day(-28), grossAmount=200_000, tdsWithheld=0, paid=True,
         receipt="Fictional receipt 001", note=""),
    dict(id="demo-pay-agreement", title="On agreement", date=day(-24), grossAmount=1_300_000, tdsWithheld=13_000,
         paid=True, receipt="Fictional receipt 002", note="Fictional."),
    dict(id="demo-pay-registration", title="On registration", date=day(-18), grossAmount=4_500_000, tdsWithheld=45_000,
         paid=True, receipt="Fictional receipt 003", note="Fictional; mostly the loan."),
    dict(id="demo-pay-stage-1", title="Construction: foundation", date=day(-17), grossAmount=600_000, tdsWithheld=0,
         paid=True, receipt="Fictional builder receipt 01", note="Fictional."),
    dict(id="demo-pay-stage-2", title="Construction: ground floor slab", date=day(20), grossAmount=480_000, tdsWithheld=0,
         paid=False, receipt="", note="Fictional; due when the slab is cast."),
]

# What Purchase record keeps from before the purchase: the property's identity and checks, and how
# the discussion ended. All invented.
plan["meetingDate"] = day(-45)
plan["meetingNotes"] = "Fictional: the seller agreed the price in writing and to leave the kitchen fittings."
plan["negotiationTarget"] = 11_200_000
plan["maximumOffer"] = 11_800_000
plan["propertyReview"] = dict(
    status="Reviewed", asOf=day(-30), scope="Desk review of the fictional papers.",
    summary="Fictional: layout and title matched; the built-up area is still to be measured.",
    officialProjectName="Sample Nagar Residency (fictional)", officialPromoter="Example Developers (fictional)",
    individualAuthorityStatus="Fictional: the seller holds the plot in their own name.",
    approvedPlotSqM=111.48, marketedAreaSqFt=1_450, marketedAreaBasis="Builder's super built-up figure",
    measuredBuildingAreaSqFt=None, measuredBuildingAreaBasis="",
    reportSections=[
        dict(id="layout", title="Layout approval", body="Fictional: plot 7 is on the approved layout.",
             status="Checked", sourceURLs=["https://example.com/layout"]),
        dict(id="authority", title="Right to sell", body="Fictional: title chain ends with the seller.",
             status="Checked", sourceURLs=[]),
    ],
    comparables=[dict(id="demo-comp-1", title="Fictional plot on the same road", askingPrice=11_900_000, soldPrice=None,
                      areaSqFt=1_200, areaBasis="Plot", sourceURL="https://example.com/listing", checkedAt=day(-40),
                      caveats="Asking price only.")],
    valuationInputs=dict(sourceNote="", asOf=""),
)
plan["decisionWorkspace"] = dict(
    tokenOptions=[dict(id="demo-token", title="Seller's request", amount=200_000, refundable=True,
                       refundTerms="Fictional: refunded if the loan is refused.", status="Reported")],
    protections=[dict(id="refundClause", kind="refundClause", confirmed=True, evidence="Fictional: in the receipt.")],
    scenarios=[], bankTerms=[],
    meetingOutcome="Fictional: price fixed, token paid against a written refund clause.",
    nextAction="Fictional: sign the agreement and ask the bank for the sanction.",
)

plan["homeStatus"] = {
    "asOf": day(-15),
    "headline": "Fictional plot registered, loan part drawn, ground floor slab under way.",
    "phases": [
        dict(id="purchase", title="Purchase", status="Done", date=day(-18), summary="Fictional plot 7 registered in the buyer's name."),
        dict(id="loan", title="Loan", status="Done", date=day(-55), summary="Example Bank A sanctioned 80 lakh; draws follow the build."),
        dict(id="construction", title="Construction", status="In progress", date=day(226),
             summary="Foundation done; the ground floor slab is next."),
        dict(id="handover", title="Handover", status="Upcoming", date=day(226), summary="Keys and completion papers on the agreement's target."),
        dict(id="repayment", title="Repayment", status="Upcoming", date=day(329), summary="First EMI after the interest-only year."),
    ],
    "ownership": [
        dict(id="plot", label="Plot", value="Fictional plot 7, 112 sq m, east facing", source="Fictional sale deed", status="Document verified"),
        dict(id="owner", label="Owner on the deed", value="Example Buyer, full share", source="Fictional sale deed", status="Document verified"),
        dict(id="guideline", label="Guideline value", value="₹21 L", source="Fictional registration receipt", status="Document verified"),
        dict(id="covenant", label="Covenants", value="Elevation and gate as per the layout", source="Fictional sale deed", status="Reported"),
        dict(id="mutation", label="Mutation and property tax", value="Not applied yet", source="Fictional checklist", status="Pending"),
    ],
    "documents": [
        dict(id="deed", title="Sale deed", kind="deed", reference="DEMO-DEED-0007", date=day(-18),
             location="Files: Fictional house folder/1. Sale deed.pdf", status="Document verified"),
        dict(id="mortgage", title="Registered mortgage", kind="mortgage", reference="DEMO-MORT-0007", date=day(-18),
             location="Files: Fictional house folder/2. Mortgage.pdf", status="Document verified"),
        dict(id="sanction", title="Sanction letter and key facts", kind="loan", reference="DEMO-LOAN-77", date=day(-55),
             location="Files: Fictional house folder/3. Sanction.pdf", status="Provider snapshot",
             # Opens in-app only where a file of this name is bundled; the demo build has none, and
             # the UI tests hand the app a fictional PDF of this name (-HubTestDocument).
             bundledFile="Demo sanction letter.pdf"),
        dict(id="valuation", title="Valuation report", kind="report", reference=None, date=day(-30),
             location="Photos album: Fictional house papers", status="Reported", note="Photographed pages only."),
        dict(id="agreement", title="Construction agreement", kind="agreement", reference=None, date=day(-27),
             location="Photos album: Fictional house papers", status="Reported", note="Builder's signature not seen."),
        # The fictional clip every build bundles, so a video document plays in the demo and UI tests.
        dict(id="walk-video", title="Walkthrough video", kind="other", reference=None, date=day(-10),
             location="Photos album: Fictional house papers", status="Reported", bundledFile="DemoWalkthrough.mp4"),
    ],
    "loan": {
        "lender": "Example Bank A", "scheme": "Fictional home loan, plot and construction",
        "sanctionedOn": day(-55), "sanctionedAmount": 8_000_000, "annualRate": 8.4,
        "rateBasis": "Fictional floating rate: benchmark plus a fixed spread, reset quarterly",
        # A repo rate of 6% plus this spread is the 8.4% above, so the stub hub's lookup reads "unchanged".
        "rateLink": dict(benchmark="EBLR", spreadOverRepo=2.4,
                         sources=["https://www.centralbank.example/", "https://www.bank.example/rates"]),
        "tenureMonths": 240, "moratoriumMonths": 12,
        # The EMI that clears the bank's illustrative schedule (12 months' interest added to the
        # 80 L, then 227 EMIs and a near-equal last instalment), so the demo's table looks like a
        # lender's rather than ending on a balloon.
        "emi": 76_250, "firstEMIDate": day(329), "apr": 8.7,
        "sanctionValidUntil": day(157), "prepaymentNote": "Fictional: no charge on prepayment from own funds.",
        "draws": [
            # A month before registration, so the statement below has two month ends of interest.
            dict(id="draw-1", plannedDate=day(-49), amount=4_000_000, status="drawn", drawnOn=day(-48),
                 note="Fictional: released to the seller ahead of registration."),
            dict(id="draw-2", plannedDate=day(-11), amount=700_000, status="unconfirmed", note="Fictional: no bank message seen."),
            dict(id="draw-3", plannedDate=day(12), amount=1_000_000, status="planned"),
            dict(id="draw-4", plannedDate=day(119), amount=1_000_000, status="planned"),
            dict(id="draw-5", plannedDate=day(211), amount=1_300_000, status="planned"),
        ],
        "drawRequirements": ["Stage certificate from the architect", "Bills or invoices for the stage",
                             "Margin money for the stage paid in"],
        # The bank applies part-period interest at each month end and adds it to the balance:
        # 40 L x 8.4% for 2 days (paid) and for 31 days (not yet paid), so the statement's balance
        # is the release plus the unpaid month.
        "account": {
            "asOf": day(-16), "outstanding": 4_028_536.99, "source": "Fictional loan account statement",
            "interest": [
                dict(id="interest-1", appliedOn=day(-47), amount=1_841.10, paidOn=day(-44)),
                dict(id="interest-2", appliedOn=day(-16), amount=28_536.99),
            ],
        },
    },
    "construction": {
        "builder": "Fictional Builders", "agreementDate": day(-27), "contractAmount": 2_400_000,
        "durationNote": "Eight months from the agreement; no start date written", "targetDate": day(226),
        "signedByAllParties": False,
        "stages": [
            dict(id="stage-1", title="Foundation", amount=600_000, condition="Foundation and plinth complete", status="complete"),
            dict(id="stage-2", title="Ground floor slab", amount=480_000, condition="Ground floor slab cast", status="inProgress",
                 note="Fictional: shuttering started."),
            dict(id="stage-3", title="First floor slab", amount=720_000, condition="First floor slab cast", status="notStarted"),
            dict(id="stage-4", title="Finishing and fittings", amount=480_000, condition="Plaster, flooring and fittings complete",
                 status="notStarted"),
            dict(id="stage-5", title="Handover", amount=120_000, condition="Keys handed over with completion papers", status="notStarted"),
        ],
        "paymentIDs": ["demo-pay-stage-1", "demo-pay-stage-2"],
        "lastProgress": "Fictional: plinth beams done; ground floor shuttering started.",
        "lastProgressDate": day(-4),
    },
    "questions": [
        dict(id="q-draw-2", title="Was the second draw released?",
             detail="Fictional: the schedule shows it 11 days ago and no bank message was seen. Ask the branch.",
             dueDate=day(-2), resolved=False),
        dict(id="q-receipts", title="Collect receipts for payments made to individuals",
             detail="Fictional: the bank asks for bills and payment to the builder.", dueDate=day(4), resolved=False),
        dict(id="q-signature", title="Get the builder's signature on the agreement",
             detail="Fictional: the bank wants the signed original.", resolved=False),
        dict(id="q-guideline", title="Confirm the guideline value on the receipt",
             detail="Fictional: matched the registration receipt.", dueDate=day(-10), resolved=True),
    ],
}

finance = plan["financeWorkspace"]
finance["cards"] = [
    dict(id="demo-card-a", name="Example Rewards card", outstanding=24_000, dueDate=day(9), note="Fictional."),
    dict(id="demo-card-b", name="Example Travel card", outstanding=14_000, dueDate=day(21), note="Fictional."),
]
finance["repayment"].update(
    principal=8_000_000, annualRate=8.5, termMonths=240, firstPaymentDate=day(45),
    monthlyExtra=10_000, baselineNetIncome=150_000, targetNetIncome=190_000, jobSwitchDelayMonths=6,
    # The Home loan page reads these two beside the loan record: the goal month and the month a
    # higher-paying job is assumed to start.
    debtFreeGoal="2035-12", jobSwitchMonth="2027-06",
)
# Held money (3.2): one fictional person's money in the account, with a short statement so the page has
# figures. The statement carries no interest credits on purpose: a launch shifts every date by
# (today - ANCHOR), so a month-end credit would land mid-month, pay the wrong month and raise a mismatch.
# Every balance stays above her amount, so there are no shortfall days; the days after the statement's
# end are the one warning the page shows.
finance["heldMoney"] = [
    dict(id="held-1", person="Example Relative", accountLabel="Example savings", accountLast4="0042",
         principal=200_000, heldFrom=day(-75), taxRatePercent=31.2,
         rateTables=[dict(effectiveFrom=day(-400), slabs=[dict(upTo=100_000, ratePercent=3.0), dict(ratePercent=3.5)])],
         payments=[],
         statement=dict(importedOn=day(-3), periodFrom=day(-75), periodTo=day(-4), accountLast4="0042",
                        balances=[dict(date=day(-75), balance=350_000), dict(date=day(-50), balance=420_000),
                                  dict(date=day(-30), balance=310_000), dict(date=day(-12), balance=380_000)],
                        interestCredits=[]),
         note="Fictional demo entry."),
]

# Insurance (29 Dec 2026): invented covers and offers, from insurers that do not exist. Three health
# quotes and two term quotes, each leaving something unsaid so the comparison shows "Not known"; the
# term cover is short of the loan and its lien is still to do.
plan["insurance"] = dict(
    covers=[
        dict(id="demo-cover-health", kind="health", holder="Self", status="toBuy", coverAmount=1_000_000,
             dueDate=day(24)),
        dict(id="demo-cover-parents", kind="health", holder="Parents", status="active", insurer="Example Insurer A",
             planName="Invented family plan", coverAmount=500_000, yearlyPremium=28_000, dueDate=day(27)),
        dict(id="demo-cover-term", kind="term", holder="Self", status="active", insurer="Example Life D",
             planName="Invented term plan", coverAmount=3_500_000, yearlyPremium=9_800, dueDate=day(140),
             assignedTo="Example Bank A", assignmentStatus="planned"),
    ],
    quotes=[
        dict(id="demo-quote-a", coverID="demo-cover-health", insurer="Example Insurer A", planName="Plan One",
             coverAmount=1_000_000, yearlyPremium=13_400, roomRentLimit="No limit", copayPercent=0,
             existingIllnessWaitMonths=36, restoration="yes", noClaimBonus="Cover grows each claim-free year",
             hospitalsNearby="12 near Sample Nagar", claimRatioPercent=97.5, claimRatioYear="2025-26",
             source="Invented brochure", asOf=day(-6)),
        dict(id="demo-quote-b", coverID="demo-cover-health", insurer="Example Insurer B", planName="Plan Two",
             coverAmount=1_000_000, yearlyPremium=11_200, roomRentLimit="Single private room", copayPercent=10,
             existingIllnessWaitMonths=24, restoration="no", claimRatioPercent=94, claimRatioYear="2025-26",
             source="Invented brochure", asOf=day(-6)),
        dict(id="demo-quote-c", coverID="demo-cover-health", insurer="Example Insurer C", planName="Plan Three",
             coverAmount=1_500_000, yearlyPremium=17_900, roomRentLimit="No limit", existingIllnessWaitMonths=36,
             restoration="unknown", source="Invented advisor note", asOf=day(-3)),
        dict(id="demo-quote-d", coverID="demo-cover-term", insurer="Example Life D", planName="Invented term plan",
             coverAmount=5_000_000, yearlyPremium=12_600, coverUntilAge=60, claimRatioPercent=98.2,
             claimRatioYear="2025-26", disabilityWaiver="yes", criticalIllnessRider="no", source="Invented brochure",
             asOf=day(-6)),
        dict(id="demo-quote-e", coverID="demo-cover-term", insurer="Example Life E", planName="Another invented plan",
             coverAmount=5_000_000, yearlyPremium=13_900, coverUntilAge=65, disabilityWaiver="unknown",
             criticalIllnessRider="yes", source="Invented brochure", asOf=day(-3)),
    ],
    advisorCall=dict(who="Example advisor", date=day(3), time="18:30",
                     note="Fictional: ask about the room rent limit."),
)

start = ANCHOR - datetime.timedelta(days=26)

# Tax this year. Invented figures that agree with the 2026-27 rules: the payroll
# tax is the tax on the salary alone. Tax figures count only inside their year, so their dates are written
# out here and DemoSeed does not shift them or the adv-tax reminder with the launch day.
def imported(kind):
    return {"kind": "document:" + kind, "importedOn": "2026-12-01"}


def income(line_id, kind, label, entries, source, through=None, expected=None):
    line = dict(id=line_id, kind=kind, label=label, entries=[dict(date=d, amount=a) for d, a in entries], source=source)
    if through:
        line["through"] = through
    if expected:
        line["expectedMore"] = expected
    return line


finance["taxYear"] = {
    "year": "2026-27", "regime": "new",
    "salary": dict(taxableIncome=2_400_000, taxForYear=312_000, taxCutToDate=208_000, asOfMonth="2026-11",
                   source=imported("payrollStatement")),
    "payslips": [],
    "lines": [
        income("bank:example:4321:savingsInterest", "savingsInterest", "Example Bank savings ending 4321",
               [("2026-06-30", 6_000), ("2026-09-30", 7_000)], imported("bankStatement"),
               through="2026-11-30", expected=9_000),
        income("bank:example:deposit", "depositInterest", "Example Bank fixed deposit", [("2026-09-30", 40_000)],
               imported("bankStatement"), expected=20_000),
        income("ais:dividend:example", "dividend", "Example Company Limited", [("2026-08-12", 12_000)],
               imported("annualInformationStatement")),
        income("broker:example:short", "equityShortTerm", "Example Broker, sold within a year",
               [("2026-11-30", 30_000)], imported("brokerGains")),
        income("broker:example:long", "equityLongTerm", "Example Broker, held over a year",
               [("2026-11-30", 205_000)], imported("brokerGains")),
        income("hand:line-1", "otherInterest", "Example savings certificate", [("2026-10-01", 15_000)],
               {"kind": "manual", "importedOn": "2026-12-01"}),
    ],
    "payments": [dict(id="ais:advance:2026-09-14", kind="advanceTax", date="2026-09-14", amount=10_000,
                      source=imported("annualInformationStatement"))],
    "documents": [
        dict(id="payrollStatement", kind="payrollStatement", title="Example payroll statement, November 2026",
             periodTo="2026-11-30", importedOn="2026-12-01"),
        dict(id="annualInformationStatement", kind="annualInformationStatement", title="Example AIS",
             periodTo="2026-09-30", importedOn="2026-12-01"),
        dict(id="bankStatement:example:4321", kind="bankStatement", title="Example Bank statement to 30 November",
             periodTo="2026-11-30", importedOn="2026-12-01"),
        dict(id="brokerGains:example", kind="brokerGains", title="Example Broker gains to 30 November",
             periodTo="2026-11-30", importedOn="2026-12-01"),
    ],
}
finance["roadmap"]["events"].append(
    dict(id="adv-tax-mar", date="2027-03-15", title="Example advance tax, final", kind="tax", direction="outflow",
         amount=30_000, status="toConfirm", source="Fictional estimate", remind=True))

finance["roadmap"]["events"].append(
    dict(id="demo-tax-proofs", date=day(34), title="Example: send investment proofs to payroll", kind="tax",
         direction="neutral", status="planned", source="Fictional note", note="Fictional demo entry.", remind=False))

# Part payments against the loan: one made, a lump before the first EMI and two years of monthly ones.
def part_payment(number, offset, amount, status="planned"):
    return dict(id=f"demo-prepay-{number}", date=day(offset), title="Loan prepayment", kind="prepayment",
                direction="outflow", amount=amount, status=status, source="Fictional plan")


finance["roadmap"]["events"] += [part_payment(0, -5, 25_000, "done"), part_payment(1, 200, 300_000)] + [
    part_payment(month + 2, 50 + 30 * month, 20_000) for month in range(24)]

# Actions (the money roadmap's To do): invented steps with their reasons, one overdue, several this week,
# one later and one done, so every section of the list has something in it.
def todo(event_id, offset, title, why, steps, link=None, amount=None, direction="neutral", status="planned"):
    action = dict(why=why, steps=steps)
    if link:
        action["link"] = link
    event = dict(id=event_id, date=day(offset), title=title, kind="deadline", direction=direction, status=status,
                 source="Fictional adviser note", remind=False, action=action)
    if amount is not None:
        event["amount"] = amount
    return event


finance["roadmap"]["events"] += [
    todo("do-epf", -5, "Opt into the provident fund at work",
         "Your employer adds an example ₹1,800 a month that you lose by staying out.",
         ["Open the example payroll portal", "Choose Provident fund and opt in", "Save the acknowledgement"],
         link="https://example.com/payroll"),
    todo("do-deposit", 1, "Check the fixed deposit will not renew",
         "Keeps an example ₹2,00,000 free for the construction stage.",
         ["Open the deposit in the bank app", "Set maturity to credit the savings account"], status="toConfirm"),
    todo("do-sips", 4, "Pause three monthly fund investments",
         "Keeps an example ₹25,000 a month in the bank for three months.",
         ["Pause each of the three investments for three months", "Note the month they restart"]),
    todo("do-cover", 6, "Buy term and health cover",
         "Protects the household if income stops while the loan runs.",
         ["Compare two quotes for each", "Declare health history in full", "Pay the first premium"],
         amount=32_000, direction="outflow"),
    todo("do-interest", 13, "Pay two months of loan interest by hand",
         "Stops unpaid interest being added to an example loan.",
         ["Open the loan account", "Pay the interest shown for both months"], link="hub://repayment",
         amount=9_800, direction="outflow"),
    todo("do-losses", 34, "Book two losses before the tax year ends",
         "Sets an example ₹40,000 of losses against this year's gains.",
         ["Open the holdings", "Sell the two holdings showing a loss", "Keep the contract notes"], link="hub://tax"),
    todo("do-statement", -12, "Download last year's tax statement",
         "Needed to check what has already been taxed.", ["Sign in to the example tax portal", "Download the statement"],
         status="done"),
]
next(e for e in finance["roadmap"]["events"] if e["id"] == "adv-tax-mar").update(
    title="Pay the advance tax balance", action=dict(
        why="Paying by the date avoids interest on an example shortfall.",
        steps=["Open the example tax portal", "Pay as advance tax", "Upload the receipt under Tax"], link="hub://tax"))
titles = {"a-salary": "Salary arrives late in the month", "a-tax": "Advance tax not yet worked out"}
for assumption in finance["roadmap"]["assumptions"]:
    assumption["title"] = titles[assumption["id"]]

# Job switch: an invented search profile and package, and five leads at invented companies, one with an interview.
# Three carry a rating against the demo's resume (the stamp of Hub/Resources/DemoResume.tex);
# two are left unrated, so the stub hub has work to do.
FIT_RESUME_STAMP = "c2c1f3f0cafb"


def job_fit(score, level, basis, matches, gaps, summary):
    return dict(score=score, level=level, basis=basis, matches=matches, gaps=gaps, summary=summary,
                ratedOn=day(-1), resumeStamp=FIT_RESUME_STAMP)


def job_lead(number, company, role, pay, mode, location, status, note, **more):
    return dict(id=f"demo-lead-{number}", company=company, role=role, payText=pay, workMode=mode, location=location,
                link=f"https://example.com/careers/{number}", source="example.com", foundOn=day(-number), status=status,
                note=note, **more)


finance["jobSwitch"] = dict(
    profile=dict(roles=["Platform Engineer", "Backend Engineer"], skills=["Swift", "Kubernetes", "PostgreSQL"],
                 minFixedAnnual=3_000_000, targetFixedAnnual=3_600_000, remotePreferred=True,
                 officeCities=["Example City"], officeExtraAnnual=300_000, exclude=["Example Staffing"]),
    current=dict(fixedAnnual=2_400_000, bonusAnnual=200_000, monthlyInHand=150_000, joinedOn=day(-200), noticeDays=60,
                 paybackAmount=100_000, paybackUntil=day(120), source="Fictional offer letter"),
    leads=[
        job_lead(1, "Example Cloudworks", "Platform Engineer", "32-38 lakh", "remote", "India", "new",
                 "Fictional: asks for Kubernetes.",
                 fit=job_fit(58, "stretch", "pasted", ["Kubernetes, named in the note saved with this job"],
                             ["The note asks for on-call experience the resume does not show"],
                             "Fictional: the platform work fits in part; only the saved note was read.")),
        job_lead(2, "Sample Ledger Labs", "Backend Engineer", None, "hybrid", "Example City", "shortlisted",
                 "Fictional: pay not stated.",
                 fit=job_fit(82, "strong", "listing", ["Six years of backend work", "PostgreSQL in production"],
                             ["Kafka is asked for and not shown"],
                             "Fictional: a close match for the backend role; streaming is the gap.")),
        job_lead(3, "Demo Freight Systems", "Senior Engineer", "34 lakh", "office", "Sample Nagar", "interviewing",
                 "Fictional: first round with the team.", nextDate=day(4),
                 fit=job_fit(55, "stretch", "title", ["Senior backend experience"], [],
                             "Fictional: only the title was available, so this is a cautious guess.")),
        job_lead(4, "Placeholder Analytics", "Backend Engineer", "30 lakh", "remote", "India", "applied",
                 "Fictional: sent the form."),
        job_lead(5, "Fictional Orbit Works", "Senior Backend Engineer", "36-44 lakh", "remote", "India", "new",
                 "Fictional: asks for Swift services and PostgreSQL."),
    ],
    updatedOn=day(-1))

# The week plan of a fictional sprint coach (3.1): training, walks, care sessions and a weigh-in.
# Sleep, meals and medicines are left to Apple's apps, so the demo plan carries none. Weekdays are
# Calendar's, 1 Sunday ... 7 Saturday; an empty list is every day.
habits = [
    ("h1", "Strength training", "06:00", "Fictional split: upper, lower, rest, repeat.", "Training", [2, 3, 5, 6], 60),
    ("h2", "Morning walk", "07:15", "Outdoors if the weather allows.", "Movement", [], 45),
    ("h3", "Weekly weigh-in", "06:45", "Same scale, before breakfast; record it in Health.", "Check-in", [2], 5),
    ("h4", "Afternoon walk", "14:30", "A short one after lunch.", "Movement", [], 15),
    ("h5", "Evening walk", "18:30", "An easy pace.", "Movement", [], 30),
    ("h6", "Clinic session", "07:00", "Fictional example of a weekly care booking.", "Care", [7], 180),
    ("h7", "Skin care", "08:00", "Fictional example of a weekly care booking.", "Care", [1], 90),
    ("h8", "Fictional supplement review", "", "Example only; confirm any real one with a clinician.", "Clinical review", [], None),
]
health = {
    "startDate": start.isoformat(), "durationDays": 100,
    "sourceTitle": "Fictional example sprint", "sourceDate": (start - datetime.timedelta(days=7)).isoformat(),
    "sourceNotes": "Invented for screenshots; not a real plan.",
    "habits": [dict(id=i, title=t, time=tm, detail=de, category=c, weekdays=w, enabled=(i != "h8"),
                    requiresClinicalConfirmation=(i == "h8"), **({"durationMinutes": m} if m else {}))
               for i, t, tm, de, c, w, m in habits],
    "milestones": [
        dict(id="m1", title="Week 4 weigh-in", dayOffset=27, time="07:00",
             detail="Compare against day 1 under the same conditions.", completed=False, requiresClinicalConfirmation=False),
        dict(id="m2", title="Fictional lipid panel", fixedDate=day(9), time="09:00",
             detail="Example clinical date. Confirm with a clinician.", completed=False, requiresClinicalConfirmation=True),
        dict(id="m3", title="Day 50 review", dayOffset=49, time="", detail="Adjust the menu and training load.",
             completed=False, requiresClinicalConfirmation=False),
        dict(id="m4", title="Week 1 check-in", dayOffset=6, time="", detail="Routine settled?",
             completed=True, requiresClinicalConfirmation=False),
    ],
    "logs": [],
    "referenceSections": [
        dict(id="r1", title="Menu cycle", body="Six-week fictional rotation: oats, eggs, dal, vegetables, curd. Swap freely."),
        dict(id="r2", title="Training", body="Upper, lower, rest, repeat; walk every day."),
    ],
    "archivedCycles": [],
}
plan["healthWorkspace"] = health

# Move-in items the owner added, one in each research state (Hub 3.1), so the page and its
# screenshots show every research line. A DEBUG launch with -HubDemoRich alone never researches
# them; with -HubCardsStubBridge the stub hub picks up the pending, researching, suggested and
# failed ones.
def apple_option(item_id, tier, name, price, where, why):
    return dict(id=f"{item_id}-apple-{tier}", name=name, priceINR=price, seller=where,
                saleNote=f"Apple Intelligence suggestion, no live price. {tier.capitalize()} pick: {why}",
                verified=False, source="privateCloud")


plan["moveIn"]["items"] += [
    dict(id="mi-lamp-demo", category="Lighting", title="Bedside lamp", status="toResearch", budgetINR=2500,
         needs="Warm light, fits a 40 cm bedside table", options=[], research=dict(state="pending")),
    dict(id="mi-rug-demo", category="Rugs", title="Living room rug", status="toResearch", budgetINR=None,
         needs="About 160 x 230 cm", options=[], research=dict(state="researching", source="hub", on=day(0))),
    dict(id="mi-shoe-rack-demo", category="Storage", title="Shoe rack", status="toResearch", budgetINR=4000,
         needs="Fits beside the main door, 90 cm wide at most", options=[
             apple_option("mi-shoe-rack-demo", "value", "Sample Fold Rack 3-tier", 1800, "Online marketplaces",
                          "Light and cheap"),
             apple_option("mi-shoe-rack-demo", "best", "Example Steel Shoe Cabinet", 3500, "Furniture stores",
                          "Closed doors keep dust out"),
             apple_option("mi-shoe-rack-demo", "premium", "Demo Wooden Bench Rack", 6900, "Furniture stores",
                          "Doubles as a seat"),
         ], research=dict(state="suggested", source="privateCloud", on=day(-1))),
    dict(id="mi-iron-demo", category="Appliances", title="Steam iron", status="toResearch", budgetINR=3000,
         options=[
             dict(id="mi-iron-demo-example-steam-1600", name="Example Steam 1600", priceINR=2290, seller="Example Appliances",
                  url="https://example.com/iron-1600", checkedOn=day(-2), verified=True, source="hub"),
             dict(id="mi-iron-demo-sample-glide", name="Sample Glide Pro", priceINR=2899, seller="Example Mart",
                  url="https://example.com/glide-pro", saleNote="Fictional festive offer", checkedOn=day(-2), verified=True,
                  source="hub"),
         ], research=dict(state="checked", source="hub", on=day(-2), note="Example Steam 1600 covers the need for less.")),
    dict(id="mi-planter-demo", category="Balcony", title="Balcony planters", status="toResearch", budgetINR=None,
         options=[], research=dict(state="failed", on=day(-3), failures=1,
                                    note="Apple Intelligence is not available right now. Connect the Hub to use Claude.")),
]

# A fictional house walkthrough (Hub 3.2): the 80-second clip bundled as DemoWalkthrough.mp4 stands in
# for the owner's phone video, split into four rooms 20 seconds apart. A UI test reads which room is
# current while the clip plays, and a UI query takes a second or two, so a room must last longer than that. One item is already in the house, two carry a note and a moment to watch.
def edit_item(item_id, **fields):
    item = next(i for i in plan["moveIn"]["items"] if i["id"] == item_id)
    item.update(fields)


edit_item("mi-chimney", status="inHouse", seenAt=25,
          houseNote="A chimney is already fitted above the hob, so there is nothing to buy.")
edit_item("mi-geyser-bath", seenAt=45,
          houseNote="Only the wall bracket and the pipes are there; no geyser is fitted.")
edit_item("mi-curtains", seenAt=5, houseNote="Both living room windows have no curtain rods.")
plan["moveIn"]["walkthrough"] = dict(
    file="DemoWalkthrough.mp4", recordedOn=day(-10), note="Fictional clip: a test pattern stands in for the house.",
    rooms=[
        dict(id="living", name="Living room", startSeconds=0, present=["Ceiling fan", "Two windows", "Switch boards"],
             missing=["Curtain rods", "Light fittings"], itemIDs=["mi-curtains", "mi-sofa", "mi-dining"]),
        dict(id="kitchen", name="Kitchen", startSeconds=20, present=["Chimney", "Gas hob", "Sink and tap"],
             missing=["Refrigerator", "Water purifier point"], itemIDs=["mi-chimney", "mi-fridge", "mi-geyser-kitchen"]),
        dict(id="bathroom", name="Bathroom", startSeconds=40, present=["Wall bracket for a geyser", "Shower mixer"],
             missing=["Geyser", "Exhaust fan"], itemIDs=["mi-geyser-bath"]),
        dict(id="bedroom", name="Bedroom", startSeconds=60, present=["Built-in wardrobe", "Window with grille"],
             missing=["Curtain rods", "Bedside sockets"], itemIDs=["mi-desk"]),
    ])

# The roadmap already has "Buy term and health cover", so it stands for the health cover's own to-do.
next(e for e in finance["roadmap"]["events"] if e["id"] == "do-cover")["covers"] = [
    dict(kind="coverDue", sourceID="demo-cover-health")]

OUTPUT.write_text(json.dumps(plan, indent=1, ensure_ascii=False) + "\n")
print("wrote", OUTPUT.relative_to(ROOT), "anchored", ANCHOR)
