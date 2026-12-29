"""What a plan may hold, and whether a plan holds it: one table per type the app decodes.

scripts/hub_profile.py checks a profile with these tables, scripts/plan_format.py writes docs/PLAN-FORMAT.md
from them, and scripts/tests/test_plan_format.py compares them with the Swift sources, so a field added to the
app and not to this file fails CI. The names are Swift's. The rules are the app's: Core/Sources/HubCore's
PlanDecoding.swift (what is filled in or replaced), PlanValidation.swift and the engines' validate functions
(what refuses a plan). Where the app would silently drop or change something (a word it does not know, a
day it cannot read in a place that is only shown), this reports an error too, because nothing on the phone
says it happened.
"""
from __future__ import annotations

import copy
import datetime
import difflib
import math
import re
from urllib.parse import urlsplit

VERSIONS = (1, 2)
ABSENT = object()


class F:
    """One key of one type."""

    def __init__(self, name: str, kind: str, note: str = "", example: object = ABSENT, *, required: object = False,
                 of: str = "", words: tuple = (), also: tuple = (), low: float | None = None,
                 high: float | None = None, above: float | None = None, longest: int | None = None,
                 count: tuple | None = None, filled: bool = False, blank: bool = False, pattern: str = "",
                 says: str = "", items: list | None = None, legacy: bool = False, keeps_unknown: bool = False):
        self.name, self.kind, self.note, self.example = name, kind, note, example
        # True, False, or a sentence saying when it is needed.
        self.required = required
        self.of, self.words, self.also, self.low, self.high, self.above = of, words, also, low, high, above
        self.longest, self.count, self.filled, self.blank = longest, count, filled, blank
        self.pattern, self.says, self.items = pattern, says, items
        # Still read, no longer written: left out of the examples.
        self.legacy = legacy
        # A word the app keeps as written rather than replacing.
        self.keeps_unknown = keeps_unknown


def text(name, note="", example="", **kw):
    return F(name, "text", note, example, **kw)


def number(name, note="", example=0, **kw):
    return F(name, "number", note, example, **kw)


def money(name, note="", example=1000, **kw):
    kw.setdefault("low", 0)
    return F(name, "number", note or "rupees", example, **kw)


def percent(name, note="", example=8.5, **kw):
    return F(name, "number", note or "percent per year", example, low=0, high=100, **kw)


def whole(name, note="", example=1, **kw):
    return F(name, "whole", note, example, **kw)


def flag(name, note="", example=True, **kw):
    return F(name, "flag", note, example, **kw)


def day(name, note="", example="2027-01-15", **kw):
    return F(name, "day", note, example, **kw)


def month(name, note="", example="2027-06", **kw):
    return F(name, "month", note, example, **kw)


def clock(name, note="", example="09:30", **kw):
    return F(name, "time", note, example, **kw)


def stamp(name, note="", example="2027-01-15T04:30:00Z", **kw):
    return F(name, "stamp", note, example, **kw)


def web(name, note="", example="https://example.com/page", **kw):
    return F(name, "url", note, example, **kw)


def word(name, words, note="", example=ABSENT, **kw):
    return F(name, "word", note, words[0] if example is ABSENT else example, words=words, **kw)


def one(name, of, note="", **kw):
    return F(name, "object", note, of=of, **kw)


def many(name, of, note="", **kw):
    return F(name, "list", note, of=of, **kw)


def keyed(name, of, note="", **kw):
    """An object whose keys are names and whose values are all of one type."""
    return F(name, "map", note, of=of, **kw)


def texts(name, note="", example=None, **kw):
    return F(name, "list", note, ["Example"] if example is None else example, of="text", **kw)


def ident(example, note="yours to choose; keep it the same once a phone has the plan"):
    return F("id", "text", note, example, required=True, filled=True)


# The one word version 1 saved for the first stage (PlanDecoding.swift); the app renames it on reading.
FIRST_STAGE_IN_VERSION_1 = "18 October discussion"
EVIDENCE = ("Document verified", "Provider snapshot", "Reported", "Scenario", "Pending")
STAGES = ("meeting", "Title & inspection", "Sale agreement", "Loan sanction", "Funds & payments", "Registration",
          "Possession & repairs", "After purchase")
TAX_CLASSES = ("Equity / equity-oriented fund", "Slab-rate instrument", "Classification pending")
PROTECTIONS = ("writtenPrice", "paymentRecipient", "refundClause", "titleReview", "loanFailureClause",
               "paymentSchedule", "inventory", "possessionTerms")
DOCUMENTS = ("payrollStatement", "payslip", "annualInformationStatement", "bankStatement", "brokerGains",
             "consolidatedTaxReport")
LEAD_STATUS = ("new", "shortlisted", "applied", "interviewing", "offer", "rejected", "skipped")
PROVIDER = r"[A-Za-z0-9]{1,40}"
PROVIDER_SAYS = "1 to 40 letters or digits"
FILE_SAYS = "a plain file name ending {}, at most 120 characters, with no folder and no leading dot"


def status(name="status"):
    return word(name, EVIDENCE, "how sure the figure is", "Reported")


# name -> (one sentence, fields). The order is the order of docs/PLAN-FORMAT.md.
TYPES: dict[str, tuple[str, list[F]]] = {
    "PlanData": ("The whole plan: the top level of plan/PersonalPlan.json.", [
        whole("schemaVersion", "2 for a plan written today; 1 is still read and upgraded", 2,
              required="unless the plan has `inputs`"),
        text("title", "a name for the plan", "Sample plan"),
        day("asOf", "the day the plan's figures were gathered", blank=True),
        text("propertyName", "what Home calls the property", "Sample House"),
        text("propertyAddress", example="Plot 1, Sample Road, Sampletown"),
        web("mapURL", "where Home's map button goes", "https://maps.apple.com/?q=Sampletown", blank=True),
        day("meetingDate", "a coming meeting with the seller or a lender", blank=True),
        number("advertisedPlotSqFt", "square feet; 0 or absent is not entered", 1000, low=0),
        number("approvedPlotSqM", "square metres; 0 or absent is not entered", 92.9, low=0),
        one("inputs", "PurchaseInputs", "the purchase figures"),
        many("banks", "BankOffer", "loan offers being compared"),
        many("evidence", "EvidenceItem", "papers and claims about the property"),
        many("holdings", "HoldingSnapshot", "savings and investments, as a list of values"),
        many("lots", "TaxLot", "purchases of investments, for the tax on selling"),
        many("tasks", "JourneyTask", "the to-dos of the purchase"),
        many("snags", "SnagItem", "repairs to ask the builder for"),
        many("furniture", "FurnitureItem", "what comes with the house"),
        many("payments", "PaymentMilestone", "payments made or due on the purchase"),
        one("decisionWorkspace", "DecisionWorkspace", "token terms, protections and scenarios"),
        one("financeWorkspace", "FinanceWorkspace", "the Finance area"),
        one("ledger", "LedgerState", "written by the app when a shared sheet is connected; leave it out"),
        one("healthWorkspace", "HealthWorkspace", "the Health area"),
        one("propertyReview", "PropertyReviewData", "what is known about the property's value and papers"),
        one("homeStatus", "HomeStatus", "where the purchase stands: phases, documents, loan, construction"),
        one("hubConnections", "HubConnections", "which Reminders list and calendars the app uses"),
        one("meetingPreparation", "MeetingPreparation", "notes for a meeting"),
        one("moveIn", "MoveInPlan", "shopping for the move and the house walkthrough"),
        one("insurance", "InsurancePlan", "covers, quotes being compared and an advisor call"),
        many("pendingPatches", "PlanPatchGroup",
             "update groups a phone with a saved plan applies once, on its next launch"),
        many("appliedPatches", "AppliedPatch", "written by the app; leave it out"),
        text("meetingNotes"),
        money("negotiationTarget", "rupees: the price to aim for"),
        money("maximumOffer", "rupees: the most to offer"),
        text("selectedBankID", "the `id` of one of `banks`", "example-bank"),
        text("generalNotes"),
    ]),
    "PurchaseInputs": ("The figures the purchase sums are worked from. Absent means not entered.", [
        money("price", "rupees; 0 is not entered", 5000000),
        money("requestedLoan", "rupees", 3000000),
        percent("annualRate", "percent per year", 9),
        whole("years", "the loan's term; 20 when absent", 15, low=1, high=100),
        money("bankAcceptedCost", "rupees: the cost the bank lends against"),
        money("bankValuation"), money("sanctionedLoan"), money("stampValue", "rupees: the value duty is charged on"),
        money("stampDuty"), money("registrationFee"), money("gst"), money("otherFees"), money("mortgageCharges"),
        money("renovationBudget"), money("renovationLoan"),
        percent("renovationRate"),
        whole("renovationYears", example=5, low=1, high=100),
        money("alreadyPaid"), money("tokenRequested"),
        flag("sellerResident", "whether the seller is resident in India"),
        flag("registeredAgreement", "whether a sale agreement is registered", False),
        flag("isPromoterSale", "whether a builder or promoter is selling", False),
        money("bankCash", "rupees; `financeWorkspace.bankCash` replaces it once entered"),
        money("emergencyReserve", "rupees kept back and never spent on the house"),
        money("operatingReserve"), money("cardDues"), money("taxReserve"), money("otherCommitted"),
        money("confirmedAdditionalCash"), money("confirmedNetRedemptions"),
        money("monthlyNetIncome", "rupees a month, after tax"),
        money("monthlySpending"), money("otherMonthlyEMIs"), money("monthlySIPs"),
        number("expectedMonthlySurplus", "rupees a month; may be negative", 1000),
        day("closingDate", blank=True),
        money("offsetBalance"),
        percent("offsetRate"),
        percent("alternativeAfterTaxYield", "percent per year the offset money would earn elsewhere", 5),
        money("annualOffsetFees", "rupees a year"),
        text("inputNotes"),
    ]),
    "BankOffer": ("One lender's offer.", [
        ident("example-bank"), text("name", example="Sample Bank"), text("product", example="Home loan"),
        percent("rate"), percent("offsetRate"),
        day("quotedOn", blank=True), status(),
        text("servicing"), text("structure"), text("costs"),
        texts("questions"),
        F("sourceURLs", "list", "https pages", ["https://example.com/rates"], of="url", blank=True),
        text("notes"),
    ]),
    "EvidenceItem": ("One paper or claim.", [
        ident("example-evidence"), text("title", example="Sample deed"), text("summary"), status(),
        day("asOf", blank=True), text("source"), web("url", blank=True), flag("important"),
    ]),
    "HoldingSnapshot": ("What one holding was worth on a day.", [
        ident("example-holding"), text("name", example="Sample fund"), money("value", required=True),
        money("invested"), day("asOf", blank=True), status(), text("source"), text("note"),
        word("access", ("anytime", "locked"), "whether it can be sold today"),
        day("availableOn", "when a locked holding unlocks", blank=True),
        text("plannedUse"),
    ]),
    "TaxLot": ("One purchase of an investment.", [
        ident("example-lot"), text("instrument", example="Sample index fund", required=True, filled=True),
        text("folio", "account or folio label", "1234"),
        day("acquiredOn", required=True),
        number("units", example=10, required=True, above=0),
        money("unitCost", "rupees a unit", 100, required=True),
        word("taxClass", TAX_CLASSES, "\"Classification pending\" when absent"),
        percent("exitLoadPercent", "percent", 1),
        whole("exitLoadDays", "days the exit load applies for", 365, low=0),
        percent("sttPercent", "securities transaction tax, percent", 0.001,
                required="when `taxClass` is \"Equity / equity-oriented fund\""),
    ]),
    "JourneyTask": ("One to-do of the purchase.", [
        ident("example-task"),
        word("stage", STAGES, "which part of the purchase; \"After purchase\" when absent", "Title & inspection",
             also=(FIRST_STAGE_IN_VERSION_1,)),
        text("title", example="Check the title"), text("detail"),
        flag("required", "counted in the progress; true when absent"), flag("complete", example=False),
        day("dueDate", "empty when there is none", blank=True), text("notes"),
        flag("retired", "no longer relevant; kept on record", False),
        text("reminderID", "written by the app when the to-do is linked to an Apple Reminder", "example-reminder"),
        flag("tickedInHub", "written by the app: ticked in Hub while its reminder repeated, so the reminder was not", False),
        one("link", "TaskLink", "a web page the to-do is done on"),
        one("liveCheck", "TaskLiveCheck", "a status page Hub reads by itself"),
    ]),
    "TaskLink": ("A to-do's web page.", [
        text("title", example="Status page", required=True, filled=True),
        web("url", "https only", required=True),
        text("note", "what to paste into the page", "ABC/123"),
    ]),
    "TaskLiveCheck": ("A check of an outside office's status page. Only two Madhya Pradesh portals are known.", [
        word("kind", ("mpRCMSApplicationStatus", "mpBhulekhOwnerRecord"),
             "which page; another word is kept and never checked", "mpBhulekhOwnerRecord", keeps_unknown=True),
        text("reference", "what the page is searched by: letters, digits, `-`, `/`, `.`, `_`, at most 64",
             "12_1", required="for a known `kind`"),
        one("lastResult", "TaskLiveCheckResult", "written by the app"),
        stamp("changedAt", "when the answer last changed; written by the app"),
        one("landRecord", "LandRecordQuery", "what a land-record check looks up",
            required="when `kind` is \"mpBhulekhOwnerRecord\""),
    ]),
    "TaskLiveCheckResult": ("One answer from a status page; written by the app.", [
        stamp("checkedAt", required=True),
        text("status", "the portal's own words, at most 300 characters", "InProcess", required=True,
             filled=True, longest=300),
        text("stage", example="Submitted", longest=300), text("caseNumber", example="1/2027", longest=300),
        text("court", example="Sample court", longest=300), day("filedOn"), day("orderDate"),
        text("patwariReport", example="Received", longest=300), day("patwariReportDate"),
        text("noticeServed", example="Yes", longest=300), day("noticeDate"),
        flag("detailUnread", example=False), flag("ownerListed", example=False),
        text("ownerShare", example="12/1: 1/2", longest=300),
        whole("ownerCount", example=2, low=0, high=100000),
        text("area", example="0.01 ha", longest=300), text("landUse", example="Residential", longest=300),
        text("recordDigest", "16 lowercase hex characters", "0123456789abcdef", pattern=r"[0-9a-f]{16}",
             says="16 characters, 0-9 and a-f"),
    ]),
    "LandRecordQuery": ("What a land-record check asks the portal.", [
        whole("villageID", "the portal's own id of the village", 1, required=True, low=1),
        text("place", "shown only, at most 120 characters", "Sample village, Sample tehsil", longest=120),
        many("surveys", "LandSurvey", "1 to 4 survey numbers", required=True, count=(1, 4)),
        F("lookFor", "list", "1 to 6 spellings of your name, 4 to 80 characters each", ["Sample Person"],
          of="text", required=True, count=(1, 6)),
    ]),
    "LandSurvey": ("One survey number.", [
        text("surveyNo", "at most 14 of letters, digits, `-`, `/`, `.`, `_`", "12/1", required=True,
             pattern=r"[A-Za-z0-9\-/._]{1,14}", says="at most 14 of letters, digits, - / . _"),
        text("parcelID", "the portal's id for it, once known", "P-1", pattern=r"[A-Za-z0-9\-_.:]{1,64}",
             says="at most 64 of letters, digits, - _ . :"),
    ]),
    "SnagItem": ("One repair.", [
        F("id", "text", "made up by the app when absent", "example-snag", filled=True),
        text("room", example="Kitchen"), text("issue", example="Tap drips"), text("agreedFix"), text("responsible"),
        day("dueDate", blank=True),
        word("status", ("Open", "Builder agreed", "Repair claimed", "Reinspected & accepted")),
        text("notes"), texts("photoNames", "written by the app", ["example.jpg"]),
    ]),
    "FurnitureItem": ("One thing that comes with the house.", [
        ident("example-furniture"), text("name", example="Wardrobe"),
        text("disposition", "for example whether it stays", "To confirm"), text("condition", example="Inspect"),
        money("agreedValue"), flag("confirmed", example=False), text("notes"),
    ]),
    "PaymentMilestone": ("One payment on the purchase.", [
        F("id", "text", "made up by the app when absent", "example-payment", filled=True),
        text("title", example="Booking amount"), day("date", blank=True),
        money("grossAmount", "rupees, tax included", 100000, required=True),
        money("tdsWithheld", "tax deducted from it; never more than `grossAmount`", 1000),
        flag("paid", example=False), text("receipt"), text("note"),
    ]),
    "MeetingPreparation": ("Notes for a meeting.", [
        many("referenceBrief", "MeetingReference", items=[{"id": "example-brief"}]),
        many("lenderRouteNotes", "MeetingReference", items=[{"id": "example-lender-note"}]),
        many("liquidityTokenGuidance", "MeetingReference", items=[{"id": "example-token-note"}]),
        many("agreementAnnexureDraft", "MeetingReference", items=[{"id": "example-annexure"}]),
        text("outcome"), text("nextAction"),
        many("recommendedSnags", "SnagItem", "added to `snags` when this section first reaches a saved plan"),
    ]),
    "MeetingReference": ("One dated note.", [
        ident("example-reference", "unique across the four lists"), text("title", example="Sample note"),
        text("summary"), day("asOf", required=True), status(), text("source"), web("url", blank=True),
    ]),
    "DecisionWorkspace": ("Choices still open before paying.", [
        many("tokenOptions", "TokenOption"), many("protections", "DecisionProtection"),
        many("scenarios", "PurchaseScenario"), many("bankTerms", "BankDecisionTerms"),
        text("meetingOutcome"), text("nextAction"),
    ]),
    "TokenOption": ("One token amount the seller may ask for.", [
        ident("example-token"), text("title", example="Booking token"), money("amount"), flag("refundable"),
        text("refundTerms"), status(),
    ]),
    "DecisionProtection": ("One protection to have in writing.", [
        ident("example-protection"),
        word("kind", PROTECTIONS, "each at most once; a row with another word is left out", required=True),
        flag("confirmed", example=False),
        text("evidence", "where it is written", required="when `confirmed` is true"),
    ]),
    "PurchaseScenario": ("One way the purchase could be funded.", [
        ident("example-scenario"), text("title", example="With the bank's offer"), text("notes"),
        day("asOf", blank=True), one("inputs", "PurchaseInputs"), many("funding", "ScenarioFunding"),
    ]),
    "ScenarioFunding": ("One source of money in a scenario.", [
        ident("example-funding"), text("title", example="Savings"), money("amount"),
        word("availability", ("available", "expected", "conditional", "marketValue"), "\"expected\" when absent"),
        day("availableOn", blank=True), status(), text("note"),
        flag("purchaseUsable", "whether it can pay for the house; true when absent"),
    ]),
    "BankDecisionTerms": ("One bank's terms beside its offer.", [
        ident("example-terms"),
        text("bankID", "the `id` of one of `banks`; each bank at most once", "example-bank", required=True),
        money("processingFee"), money("otherUpfrontFees"), money("annualFees"), flag("offsetAvailable"),
        percent("confirmedOffsetRate"), money("expectedAverageOffset"), status("quoteStatus"),
        day("quotedOn", blank=True), text("conditions"),
    ]),
    "FinanceWorkspace": ("The Finance area.", [
        number("bankCash", "rupees in all accounts on `asOf`; negative when overdrawn", 400000,
               low=-1e12, high=1e12),
        money("cardDues", "rupees owed on cards", 5000, high=1e12),
        day("asOf", "the day `bankCash` was read", blank=True),
        day("cardDuesAsOf", "the day `cardDues` was read, when it is not `asOf`", blank=True),
        text("balanceSource", "where the balance came from", "Typed in from the bank app"),
        text("sourceNote"),
        many("cards", "FinanceCard", "card balances; the Cards screen keeps its own list"),
        many("referenceSections", "FinanceReferenceSection", "notes shown in Finance"),
        one("repayment", "RepaymentInputs", "the loan payoff's own settings"),
        one("roadmap", "FinanceRoadmap", "money in and out, month by month"),
        many("heldMoney", "HeldMoney", "money you keep for someone else"),
        one("taxYear", "TaxYearRecord", "what \"Tax this year\" is worked from"),
        many("accounts", "BankAccount", "each bank account's balance"),
        one("jobSwitch", "JobSwitchWorkspace", "the search for a new job"),
    ]),
    "FinanceCard": ("One card's balance.", [
        ident("example-card"), text("name", example="Sample card"), money("outstanding"), day("dueDate"),
        text("note"),
    ]),
    "FinanceReferenceSection": ("One note.", [
        ident("example-finance-note"), text("title", example="Notes"), text("body", example="Invented text"),
    ]),
    "RepaymentInputs": ("Settings of the loan payoff. The app reads `debtFreeGoal`, `incrementAllocationPercent`, "
                        "`jobSwitchMonth` and `addsInterestBeforeEMI`; the rest are kept for older plans.", [
        money("principal", high=1e12), percent("annualRate"), whole("termMonths", example=180, low=1, high=1200),
        money("contractualEMI", high=1e12), day("firstPaymentDate"), money("monthlyExtra", high=1e12),
        money("oneOffAmount", high=1e12), day("oneOffDate"), money("baselineNetIncome", high=1e12),
        money("targetNetIncome", high=1e12), whole("jobSwitchDelayMonths", example=0, low=0, high=1200),
        percent("incrementAllocationPercent", "percent of a pay rise that goes to the loan; 100 when absent", 100),
        money("livingCosts", high=1e12), money("monthlySIPs", high=1e12),
        money("otherMonthlyObligations", high=1e12), flag("isSanctioned", example=False),
        month("debtFreeGoal", "the month to be debt-free by", "2035-03"),
        month("jobSwitchMonth", "the month a new job is assumed to start paying"),
        flag("addsInterestBeforeEMI", "true when interest before the first EMI joins the loan", False),
    ]),
    "FinanceRoadmap": ("Money expected in and out.", [
        text("asOf", "YYYY-MM-DD, shown as written", "2027-01-04"),
        text("title", example="Money plan"),
        one("openingBalance", "RoadmapBalance",
            "old plans only: write `financeWorkspace.bankCash` and `asOf` instead", legacy=True),
        money("reserveFloor", "rupees the balance should not fall below", 100000),
        text("reserveNote"),
        many("assumptions", "RoadmapAssumption"),
        many("events", "RoadmapEvent"),
        texts("deletedEventIDs", "written by the app: lines deleted here, so their reminders can be completed",
              ["example-deleted-line"]),
    ]),
    "RoadmapBalance": ("The starting balance as plans saved it before `financeWorkspace.bankCash`.", [
        number("amount", "rupees", 400000, required=True, low=-1e12, high=1e12), day("asOf", required=True),
        text("source"),
    ]),
    "RoadmapAssumption": ("One thing the forecast takes as given.", [
        ident("example-assumption"), text("text", "the assumption", "Salary arrives on the 1st"),
        word("status", ("confirmed", "toConfirm"), "\"toConfirm\" when absent"), text("source"),
        text("title", "a few words for the list"),
    ]),
        # `covers` is described once, in template/profile/README.md; only its shape is checked (check_rules).
        # It is listed in PENDING so that it is not reported as a key Hub ignores.
    "RoadmapEvent": ("One line of money in or out, or a dated thing to do.", [
        F("id", "text", "letters, digits, `.`, `_`, `-`, at most 80", "example-event", required=True,
          pattern=r"(?!\.+$)[A-Za-z0-9._-]{1,80}", says="at most 80 of letters, digits, . _ - and not only dots"),
        day("date", required=True), clock("time"), text("title", example="Salary"),
        word("kind", ("salary", "emi", "construction", "tax", "insurance", "investment", "bill", "transfer",
                      "milestone", "deadline", "review", "prepayment", "other"), "\"other\" when absent"),
        word("direction", ("inflow", "outflow", "neutral"),
             "\"neutral\" when absent, which moves no money; a prepayment with none is \"outflow\""),
        money("amount", "rupees, never negative: `direction` says which way", 50000, high=1e12),
        word("status", ("planned", "toConfirm", "done", "skipped"), "\"toConfirm\" when absent"),
        text("source"), text("note"), flag("remind", "whether to add a reminder", False),
        one("action", "RoadmapAction", "what you have to do; without it the event is only a money line"),
    ]),
    "RoadmapAction": ("What to do for an event.", [
        text("why", "what it saves or protects"), texts("steps", "how, in order"),
        text("link", "an https page or a hub:// screen; anything else stays text", "https://example.com/pay"),
    ]),
    "HeldMoney": ("Money of someone else's in one of your savings accounts.", [
        ident("example-held"), text("person", example="A friend", required=True, filled=True),
        text("accountLabel", example="Sample Bank savings"),
        text("accountLast4", "last four digits", "1234", pattern=r"\d{4}", says="four digits"),
        number("principal", "rupees they put in", 10000, required=True, above=0, high=1e12),
        day("heldFrom", required=True),
        percent("taxRatePercent", "your tax rate on interest, percent", 30, required=True),
        many("rateTables", "HeldMoneyRateTable", "the bank's interest slabs, earliest first"),
        many("payments", "HeldMoneyPayment", "what you have given back"),
        one("statement", "HeldMoneyStatement", "written by the app from a bank statement"),
        text("note"), day("returnBy"),
    ]),
    "HeldMoneyRateTable": ("The slabs from a day on.", [
        day("effectiveFrom", "later than the table before it", required=True),
        many("slabs", "HeldMoneySlab", "lowest first; the last has no `upTo`", required=True,
             items=[{"upTo": 100000}, {"upTo": None}]),
    ]),
    "HeldMoneySlab": ("One slab.", [
        number("upTo", "the top of the slab in rupees; leave it out on the last one", 100000, above=0),
        percent("ratePercent", "percent per year", 3, required=True),
    ]),
    "HeldMoneyPayment": ("One amount given back.", [
        ident("example-held-payment"), day("date", required=True),
        number("amount", "rupees", 1000, required=True, above=0), text("note"),
    ]),
    "HeldMoneyStatement": ("The part of a bank statement the sums need.", [
        day("importedOn", required=True), day("periodFrom", required=True),
        day("periodTo", "not before `periodFrom`", "2027-01-31", required=True),
        text("accountLast4", example="1234", pattern=r"\d{4}", says="four digits"),
        many("balances", "HeldMoneyBalance", "one per day, earliest first"),
        many("interestCredits", "HeldMoneyCredit"),
    ]),
    "HeldMoneyBalance": ("The closing balance on a day.", [
        day("date", required=True), number("balance", "rupees", 20000, required=True),
    ]),
    "HeldMoneyCredit": ("One interest credit.", [
        day("date", required=True), money("amount", example=50, required=True),
    ]),
    "BankAccount": ("One bank account's balance.", [
        ident("example-account"), text("bank", example="Sample Bank"), text("last4", example="1234"),
        money("balance", example=20000, required=True, high=1e12), day("asOf", required=True),
        flag("fromStatement", "false when typed by hand", False),
    ]),
    "TaxYearRecord": ("India's tax year 1 April to 31 March.", [
        F("year", "taxyear", "written \"2026-27\"", "2026-27", required=True),
        word("regime", ("new", "old"), "only \"new\" is estimated; \"new\" when absent"),
        one("salary", "TaxSalary"), many("payslips", "TaxPayslip", "one per month"),
        many("lines", "TaxIncomeLine", "income other than salary"),
        many("payments", "TaxPayment", "tax paid outside payroll"),
        many("documents", "TaxDocumentRecord", "written by the app: the files read"),
        many("debitNotes", "TaxDebitNote", "written by the app: what a payment to the tax department was for"),
    ]),
    "TaxSalary": ("What payroll says about the year.", [
        money("taxableIncome", "rupees, after the standard deduction", 1000000, required=True, high=1e12),
        money("taxForYear", "rupees payroll will deduct by March", 50000, required=True, high=1e12),
        money("taxCutToDate", example=30000, required=True, high=1e12),
        month("asOfMonth", example="2027-01", required=True), one("source", "TaxSource", required=True),
    ]),
    "TaxPayslip": ("One month's payslip.", [
        month("month", example="2027-01", required=True),
        money("netPay", example=80000, required=True, low=-1e12, high=1e12),
        money("incomeTax", example=5000, required=True, low=-1e12, high=1e12),
        one("source", "TaxSource", required=True),
    ]),
    "TaxIncomeLine": ("One source of other income.", [
        ident("example-income"),
        word("kind", ("savingsInterest", "depositInterest", "otherInterest", "dividend", "foreignDividend",
                      "equityShortTerm", "equityLongTerm", "otherGains", "otherLongTerm", "other"),
             "\"other\" when absent"),
        text("label", example="Sample Bank interest"), many("entries", "TaxDatedAmount"),
        day("through", "the day the source runs to"),
        number("expectedMore", "rupees still expected this year", 100, low=-1e12, high=1e12),
        one("source", "TaxSource", required=True), text("note"),
    ]),
    "TaxDatedAmount": ("One dated amount.", [
        day("date", required=True),
        number("amount", "rupees; negative for a loss", 100, required=True, low=-1e12, high=1e12),
    ]),
    "TaxPayment": ("One payment of tax.", [
        ident("example-tax-payment"),
        word("kind", ("advanceTax", "selfAssessment", "taxDeductedElsewhere", "foreignTax"),
             "a row with another word is left out", required=True),
        day("date", required=True), money("amount", example=1000, required=True, high=1e12),
        one("source", "TaxSource", required=True), text("note"),
    ]),
    "TaxDocumentRecord": ("One file the figures were read from.", [
        ident("example-tax-document"),
        word("kind", DOCUMENTS, "a row with another word is left out", required=True),
        text("title", example="Sample payslip"), text("periodTo", example="2027-01-31"),
        text("importedOn", example="2027-02-01"),
    ]),
    "TaxDebitNote": ("What one payment to the tax department was for.", [
        day("date", required=True), number("amount", "rupees", 1000, required=True, low=-1e12, high=1e12),
        word("answer", ("advanceTax", "lastYearsReturn", "propertyPurchase", "somethingElse"),
             "\"somethingElse\" when absent"),
        flag("byOwner", "true when you chose the answer", False),
        text("debit", "which bank debit it is about", "example-debit"),
    ]),
    "TaxSource": ("Where a tax figure came from.", [
        word("kind", ("manual",) + tuple("document:" + d for d in DOCUMENTS), "\"manual\" when absent"),
        text("importedOn", "YYYY-MM-DD", "2027-02-01"),
    ]),
    "JobSwitchWorkspace": ("The search for a new job.", [
        one("profile", "JobSearchProfile"), one("current", "JobCurrentPackage"), many("leads", "JobLead"),
        day("updatedOn"), one("lastSearch", "JobSearchRun", "written by the app"),
        texts("removedLinks", "written by the app: postings deleted here, so a sync or search does not bring them back",
              ["https://example.com/jobs/9"]),
    ]),
    "JobSearchProfile": ("What to look for. Pay is fixed cash, rupees a year.", [
        texts("roles", example=["Sample role"]), texts("skills"), money("minFixedAnnual", high=1e12),
        money("targetFixedAnnual", high=1e12), flag("remotePreferred"),
        texts("officeCities", "cities where an office job is acceptable", ["Sampletown"]),
        money("officeExtraAnnual", "what an office job must pay over a remote one", high=1e12),
        texts("exclude", "companies or kinds of role to leave out"), text("notes"),
    ]),
    "JobCurrentPackage": ("What you are paid now and what leaving costs.", [
        money("fixedAnnual", high=1e12), money("bonusAnnual", high=1e12), money("monthlyInHand", high=1e12),
        day("joinedOn"), whole("noticeDays", example=60, low=0), money("paybackAmount", high=1e12),
        day("paybackUntil", "leaving on or before it means `paybackAmount` is owed"), text("source"),
    ]),
    "JobLead": ("One opening.", [
        ident("example-lead"), text("company", example="Sample Company", required=True, filled=True),
        text("role", example="Sample role", required=True, filled=True), text("payText", "as the listing wrote it"),
        word("workMode", ("remote", "hybrid", "office", "unknown"), "\"unknown\" when absent"),
        text("location", example="Sampletown"),
        F("link", "joblink", "the listing, http or https", "https://example.com/jobs/1", required=True),
        text("source"), day("foundOn"), word("status", LEAD_STATUS, "\"new\" when absent"), text("note"),
        day("nextDate"), one("fit", "JobFit", "written by the app; dropped if any required key is missing"),
        texts("ownFields", "written by the app: which of company, role and pay were changed here and a sync keeps",
              ["pay"]),
    ]),
    "JobFit": ("How well an opening fits the résumé; written by the app.", [
        whole("score", "0 to 100", 70, required=True, low=0, high=100),
        word("level", ("strong", "good", "stretch", "weak"), "worked out from `score`; ignored on reading", "good"),
        word("basis", ("listing", "pasted", "title"), required=True), texts("matches"), texts("gaps"),
        text("summary"), day("ratedOn", required=True),
        text("resumeStamp", "which résumé was rated", "example", required=True),
    ]),
    "JobSearchRun": ("The last search; written by the app.", [
        text("at", "ISO 8601 date and time", "2027-01-15T04:30:00Z"), whole("added", low=0),
        texts("remarks"),
    ]),
    "LedgerState": ("What the phone keeps about the shared sheet. The app writes all of it.", [
        F("changes", "map", "lead id to the fields changed on the phone", {"example-lead": ["status"]},
          words=("status", "note", "nextDate")),
        texts("known"), many("inbox", "LedgerInboxItem"),
        F("decisions", "map", "inbox id to \"taken\" or \"declined\"", {"example-inbox": "taken"},
          words=("taken", "declined")),
        many("notices", "LedgerRowNotice"), text("sheetName", example="Sample sheet"),
        text("sheetURL", example="https://docs.google.com/spreadsheets/d/EXAMPLE"),
        text("lastSyncedAt", example="2027-01-15T04:30:00Z"), flag("shareAgenda", example=False),
        flag("includeAmounts", example=False), flag("agendaNeedsClearing", example=False),
        flag("shareSnapshot", example=False), flag("snapshotNeedsClearing", example=False),
    ]),
    "LedgerInboxItem": ("One suggestion from the sheet.", [
        ident("example-inbox"), text("kind", "task, bill, date or note", "task"), text("title", example="Call"),
        text("date", example="2027-01-15"), text("dateText"), text("amount", example="100"), text("detail"),
        text("link", example="https://example.com"), text("addedBy"),
    ]),
    "LedgerRowNotice": ("A sheet row the phone could not use.", [
        word("tab", ("Leads", "Inbox"), required=True), whole("row", "row number", 2),
        text("reason", example="no link"),
    ]),
    "HealthWorkspace": ("The Health area: a plan of a number of days.", [
        text("cycleID", "written by the app", "example-cycle"),
        day("startDate", "day 1; empty before the start", blank=True),
        whole("durationDays", "100 when absent", 100, low=1, high=3660),
        text("sourceTitle"), text("sourceDate", example="2027-01-01"), text("sourceNotes"),
        many("habits", "HealthHabit", "the daily and weekly routine"), many("milestones", "HealthMilestone"),
        many("logs", "HealthLog", "measurements saved by builds before 3.1"),
        many("referenceSections", "HealthReferenceSection"),
        many("archivedCycles", "HealthCycleArchive", "earlier runs, written by the app"),
        texts("removedCheckpointIDs", "checkpoints removed by hand, written by the app", ["example-checkpoint"]),
        texts("retiredCycleIDs", "cycles taken back with Undo, written by the app", ["example-cycle"]),
    ]),
    "HealthHabit": ("One routine block.", [
        ident("example-habit", "unique within `habits`"), text("title", example="Walk"),
        clock("time", "empty for no set time", "06:30", blank=True), text("detail"),
        text("category", "\"Routine\" when absent", "Movement"),
        F("weekdays", "list", "1 is Sunday, 7 is Saturday; empty means every day", [2, 4], of="whole", low=1, high=7),
        flag("enabled", "true when absent"), flag("requiresClinicalConfirmation", example=False),
        whole("durationMinutes", "5 to 600", 30, low=5, high=600),
    ]),
    "HealthMilestone": ("One dated step.", [
        ident("example-milestone", "unique within `milestones`"), text("title", example="Checkup"),
        whole("dayOffset", "0 is day 1", 6, low=0, high=36599),
        day("fixedDate", "a date that does not move with the start; wins over `dayOffset`", blank=True),
        day("movedDate", "written by the app: the day it was moved to in Reminders or Calendar; wins over `dayOffset`",
            blank=True),
        clock("time", blank=True), text("detail"), flag("completed", example=False),
        text("reminderID", "written by the app", "example-reminder"),
        text("calendarEventID", "written by the app", "example-calendar-event"),
        flag("requiresClinicalConfirmation", example=False),
    ]),
    "HealthLog": ("One day's measurements.", [
        text("cycleID", example="example-cycle"), ident("example-log", "unique within `logs`"),
        day("date", required=True), day("cycleStartDate", blank=True),
        number("weightKg", "kg", 70, above=0), number("muscleKg", "kg", 30, above=0),
        number("bodyFatPercent", "percent", 20, low=0, high=100), whole("steps", example=8000, low=0),
        number("sleepHours", "hours", 7, low=0, high=24), number("systolicBP", "mmHg", 120, above=0),
        number("diastolicBP", "mmHg", 80, above=0), texts("completedHabitIDs", example=["example-habit"]),
        text("note"),
    ]),
    "HealthReferenceSection": ("One note.", [
        ident("example-health-note", "unique within its list"), text("title", example="Food"),
        text("body", example="Invented text"),
    ]),
    "HealthCycleArchive": ("One earlier run.", [
        text("cycleID", example="example-cycle"), ident("example-archive", "unique within `archivedCycles`"),
        day("startDate", required=True), whole("durationDays", example=100, required=True, low=1, high=3660),
        many("milestones", "HealthMilestone"),
    ]),
    "PropertyReviewData": ("Your own review of the property. Shown as written.", [
        text("status", example="Review pending"), text("asOf", example="2027-01-15"), text("scope"),
        text("summary"), text("officialProjectName", example="Sample Project"), text("officialPromoter"),
        text("individualAuthorityStatus"), number("approvedPlotSqM", example=92.9),
        number("marketedAreaSqFt", example=1000), text("marketedAreaBasis"),
        number("measuredBuildingAreaSqFt", example=900), text("measuredBuildingAreaBasis"),
        many("reportSections", "PropertyReviewSection"), many("comparables", "PropertyComparable"),
        one("valuationInputs", "PropertyValuationInputs"),
    ]),
    "PropertyReviewSection": ("One part of the review.", [
        ident("example-section", "unique within its list"), text("title", example="Title"), text("body"),
        text("status", example="To verify"), texts("sourceURLs", example=["https://example.com/record"]),
    ]),
    "PropertyComparable": ("Another property's price.", [
        ident("example-comparable", "unique within its list"), text("title", example="Nearby house"),
        number("askingPrice", "rupees", 5000000), number("soldPrice", "rupees", 4800000),
        number("areaSqFt", example=1000), text("areaBasis", example="Not confirmed"),
        text("sourceURL", example="https://example.com/listing"), text("checkedAt", example="2027-01-15"),
        text("caveats"),
    ]),
    "PropertyValuationInputs": ("The figures of a cost estimate.", [
        number("landAreaSqFt", example=1000), number("landRatePerSqFt", example=2000),
        number("buildingAreaSqFt", example=900), number("replacementRatePerSqFt", example=1800),
        number("depreciationPercent", example=5), number("furnitureResidual", example=10000), text("sourceNote"),
        text("asOf", example="2027-01-15"),
    ]),
    "HomeStatus": ("Where the purchase stands.", [
        day("asOf", "the day this was true", required=True),
        text("headline", "one line at the top of Home", "Loan sanctioned, registration next"),
        many("phases", "HomePhase", "the steps of the purchase, in order"),
        many("ownership", "HomeFact", "facts about who owns what"),
        many("documents", "HomeDocument"), one("loan", "HomeLoanStatus"), one("construction", "HomeConstruction"),
        many("questions", "HomeQuestion", "things still to settle"),
    ]),
    "HomePhase": ("One step.", [
        ident("example-phase", "unique within `phases`"), text("title", example="Loan sanction"),
        word("status", ("Done", "In progress", "Upcoming"), "\"Upcoming\" when absent"),
        day("date", "when it finished, or is due"), text("summary"),
    ]),
    "HomeFact": ("One stated fact.", [
        ident("example-fact", "unique within `ownership`"), text("label", example="Owner"),
        text("value", example="You"), text("source", example="Sale deed"), status(),
    ]),
    "HomeDocument": ("One paper of the purchase.", [
        ident("example-document", "unique within `documents`"), text("title", example="Sale agreement"),
        word("kind", ("deed", "mortgage", "loan", "agreement", "report", "receipt", "other"),
             "\"other\" when absent", "agreement"),
        text("reference", "its number", "REF-1"), day("date"),
        text("location", "where you keep it", "Filing cabinet"), status(), text("note"),
        text("bundledFile", "a copy in the profile's documents/ or media/", "Sample sale agreement.pdf",
             pattern=r"(?!\s)(?!\.)[^/\\]{1,120}(?<!\s)(?i:(?<=\.pdf)|(?<=\.mp4)|(?<=\.mov)|(?<=\.m4v))",
             says=FILE_SAYS.format(".pdf, .mp4, .mov or .m4v")),
    ]),
    "HomeLoanStatus": ("The home loan as sanctioned.", [
        text("lender", example="Sample Bank"), text("scheme", example="Home loan"), day("sanctionedOn", required=True),
        money("sanctionedAmount", example=3000000, required=True),
        percent("annualRate", "the sanction's rate, percent per year; later rates go in `rateChanges`", 9,
                required=True),
        text("rateBasis", "how the rate is set", "Floating"),
        whole("tenureMonths", "months", 180, required=True, low=1),
        flag("tenureWorkedOut", "written by the app", False),
        whole("moratoriumMonths", "months before the first EMI is due", 0, required=True, low=0),
        money("emi", "rupees a month", 30428, required=True), day("firstEMIDate", required=True),
        percent("apr"), day("sanctionValidUntil"), text("prepaymentNote"),
        many("draws", "HomeDraw", "when the bank releases the loan"),
        texts("drawRequirements", "what the bank wants before each release"),
        one("account", "HomeLoanAccount", "the loan account statement's figures"),
        many("rateChanges", "HomeLoanRateChange", "earliest first"),
        day("rateCheckedOn", "when you last checked the rate"),
        one("rateLink", "HomeLoanRateLink", "lets a hub server look the rate up"),
    ]),
    "HomeDraw": ("One release of the loan.", [
        ident("example-draw", "unique within `draws`"), day("plannedDate", required=True),
        money("amount", example=1000000, required=True),
        word("status", ("drawn", "planned", "unconfirmed"), "\"planned\" when absent", "planned"),
        day("drawnOn"), text("note"),
    ]),
    "HomeLoanAccount": ("The loan account on a statement's date.", [
        day("asOf", required=True), money("outstanding", example=1000000, required=True), text("source"),
        many("interest", "HomeLoanInterestEntry"), many("payments", "HomeLoanPayment"),
        text("accountLast4", example="1234"), day("statementTo"), money("charges", example=0),
    ]),
    "HomeLoanInterestEntry": ("One month's interest.", [
        ident("example-interest", "unique within `interest`"), day("appliedOn", required=True),
        money("amount", example=5000, required=True), day("paidOn", "not before `appliedOn`", "2027-01-20"),
        text("note"),
    ]),
    "HomeLoanPayment": ("One credit to the loan account.", [
        ident("example-loan-payment", "unique within `payments`"), day("paidOn", required=True),
        money("amount", example=5000, required=True), text("note"), money("charges", example=0),
    ]),
    "HomeLoanRateChange": ("A new rate from a day on.", [
        ident("example-rate-change", "unique within `rateChanges`"),
        day("effectiveFrom", "not before the sanction, later than the change before it", "2027-04-01", required=True),
        percent("annualRate", "percent per year", 8.75, required=True), text("note"),
    ]),
    "HomeLoanRateLink": ("How the rate follows India's repo rate.", [
        text("benchmark", "the lender's name for it, at most 60 characters", "Sample repo-linked rate",
             required=True, filled=True, longest=60),
        number("spreadOverRepo", "percentage points over the repo rate", 2.5, required=True, low=-5, high=15),
        F("sources", "list", "1 to 4 https pages, each at most 300 characters", ["https://example.com/rates"],
          of="url", required=True, count=(1, 4), longest=300),
    ]),
    "HomeConstruction": ("The building agreement.", [
        text("builder", example="Sample Builders"), day("agreementDate", required=True),
        money("contractAmount", example=2000000, required=True), text("durationNote", example="12 months"),
        day("targetDate"), flag("signedByAllParties", example=False),
        many("stages", "ConstructionStage"), texts("paymentIDs", "ids of `payments`", ["example-payment"]),
        text("lastProgress"), day("lastProgressDate"),
    ]),
    "ConstructionStage": ("One stage of payment.", [
        ident("example-stage", "unique within `stages`"), text("title", example="Plinth"),
        money("amount", example=500000, required=True), text("condition", "what must be true before paying"),
        word("status", ("notStarted", "inProgress", "complete"), "\"notStarted\" when absent"), text("note"),
    ]),
    "HomeQuestion": ("One thing to settle.", [
        ident("example-question", "unique within `questions`"), text("title", example="Ask about parking"),
        text("detail"), day("dueDate"), flag("resolved", example=False),
        text("drawID", "the `id` of the draw it is about", "example-draw"),
    ]),
    "HubConnections": ("Which Apple lists and calendars the app uses. The app writes it. The last four are yours to set, but a phone that has a plan keeps its own: an imported file only adds to `calendarsLeftAlone`, and an update changes none of them or the two identifiers, except that it may clear `eventCalendarID` where the plan has no `eventCalendarName` and no pick", [
        text("reminderListID", example="example-list"), text("eventCalendarID", example="example-calendar"),
        text("lastReminderSync"), text("lastCalendarSync"), text("syncNote"),
        one("sync", "AppleSync", "written by the app: what keeps linked reminders and events in step"),
        texts("calendarsLeftAlone", "names of calendars Hub never writes to, matched ignoring case and outer spaces; "
              "`[]` leaves none alone. Absent, as in a plan from an earlier Hub: `[\"Family\"]`", ["Example shared"]),
        text("eventCalendarName", "the iCloud calendar new events go to; `\"\"` for the calendar chosen in Connections, "
             "else the device's default. Absent, as in a plan from an earlier Hub: `\"Calendar\"`"),
        flag("reminderListByName", "with no list chosen: true looks for one list with Master Plan in its name, then "
             "Hub Health; false uses the default list. Absent, as in a plan from an earlier Hub: true", False),
        flag("eventsFollowPick", "written by the app when a calendar is picked in Connections: new events follow the pick"),
    ]),
    "AppleSync": ("Keeping linked reminders and events in step. The app writes it.", [
        flag("automatic", "false turns writing and taking in changes off; on when absent"),
        flag("agreed", "the one-time yes to writing without a preview, given on this phone; no file or update sets it"),
        keyed("items", "LinkedState", "one per linked reminder or event, keyed like \"reminder/checkpoint/example-milestone\""),
    ]),
    "LinkedState": ("What Hub and Apple's app last agreed on for one item. The app writes it.", [
        text("link", "the identifier it was seen under", "example-link"),
        text("base", "the sprint its date was counted from", "example-cycle|2027-01-01"),
        text("when", "the date, date and time, or time both last agreed on", "2027-01-15 09:30"),
        flag("done"), text("title", example="Checkup"),
        one("change", "LinkedChange", "the last date taken in from Apple's app"),
        one("retitle", "LinkedChange", "the last title taken in from Apple's app"),
        text("check", "why nothing is being changed"), day("removed", "the day it was found deleted"),
        text("held", "the plan's values after an Undo, which Hub then does not write on its own"),
        text("at", "the instant it stood at when agreed, to tell a move from a change of time zone", "2027-01-15T04:00:00Z"),
        text("place", "the identifier of the list or calendar it was last seen in", "example-list"),
        text("was", "a money line's status while last open, for an untick to put back", "planned"),
        one("tick", "LinkedChange", "a tick taken in from Reminders"),
        text("unsent", "why a date changed in Hub was not written by itself"),
        one("last", "LinkedWrite", "what Hub's last write replaced, until a read shows something newer"),
        whole("others", "how many other items its list or calendar returned when it was last seen", 3, low=0),
    ]),
    "LinkedWrite": ("What one reminder or event held before Hub wrote to it. The app writes it.", [
        text("at", "the instant Hub wrote", "2027-01-15T04:00:00Z"),
        text("when", "the date, date and time, or time it had", "2027-01-14 09:30"),
        flag("done"), text("title", example="Checkup"),
    ]),
    "LinkedChange": ("A date, title or tick taken from Reminders or Calendar, and what the plan held before. The app writes it.", [
        day("on", "the day it was taken in"), text("from", "the value before", "2027-01-15 09:30"),
        text("to", "the value taken in", "2027-01-17 09:30"), day("previousDate", "for Undo", blank=True),
        clock("previousTime", "for Undo", blank=True), flag("seen", "true once the notice is dismissed"),
    ]),
    "MoveInPlan": ("Shopping for the move.", [
        month("month", "the month of the move", required=True), text("city", example="Sampletown"),
        text("refreshPrompt", "what you ask for when prices are refreshed", "Look for mid-range options"),
        many("items", "MoveInItem"), one("walkthrough", "HouseWalkthrough", "a phone video of the house"),
    ]),
    "MoveInItem": ("One thing to buy.", [
        ident("example-item", "unique within `items`"), text("category", "your own word; items group by it", "Fridge"),
        text("title", example="Fridge"),
        word("status", ("toResearch", "shortlisted", "bought", "inHouse"), "\"toResearch\" when absent"),
        money("budgetINR", "rupees", 30000), money("priceINR", "what it costs, typed by hand; counts before a chosen option", 29000),
        text("chosenOptionID", "the `id` of one of `options`", "example-option"),
        text("note"), many("options", "MoveInOption"),
        text("needs", "what it must fit, at most 500 characters", "At most 70 cm wide", longest=500),
        one("research", "MoveInResearch", "written by the app"),
        whole("seenAt", "seconds into the walkthrough", 0, low=0),
        text("houseNote", "what the walkthrough shows, at most 400 characters", longest=400),
    ]),
    "MoveInOption": ("One place to buy it.", [
        ident("example-option", "unique within the item"), text("name", example="Sample model"),
        money("priceINR", "rupees", 28000), text("seller", example="Sample Store"),
        web("url", "https", blank=True), text("saleNote"), day("checkedOn"),
        flag("verified", "true only if the price was read on the seller's page", False),
        text("source", "written by the app: who found it", "hub", pattern=PROVIDER, says=PROVIDER_SAYS),
    ]),
    "MoveInResearch": ("How the research went; written by the app.", [
        word("state", ("pending", "researching", "suggested", "checked", "failed"), "\"pending\" when absent"),
        text("source", example="hub", pattern=PROVIDER, says=PROVIDER_SAYS), day("on"),
        text("note", longest=500), whole("failures", example=0, low=0),
    ]),
    "HouseWalkthrough": ("The video's chapters.", [
        text("file", "the video in media/", "walkthrough.mp4", required=True,
             pattern=r"(?!\s)(?!\.)[^/\\]{1,120}(?<!\s)(?i:(?<=\.mp4)|(?<=\.mov)|(?<=\.m4v))",
             says=FILE_SAYS.format(".mp4, .mov or .m4v")),
        day("recordedOn", required=True), text("note", "at most 600 characters", longest=600),
        many("rooms", "WalkthroughRoom", "in the order of the video, at most 40", count=(0, 40)),
    ]),
    "WalkthroughRoom": ("One room.", [
        ident("example-room", "unique within `rooms`"),
        text("name", "at most 120 characters", "Kitchen", required=True, filled=True, longest=120),
        whole("startSeconds", "not before the room above", 0, low=0),
        texts("present", "seen in the room", count=(0, 30), longest=160),
        texts("missing", "looked for and not seen", count=(0, 30), longest=160),
        texts("itemIDs", "ids of `items`", ["example-item"], count=(0, 30), longest=160),
    ]),
    "InsurancePlan": ("Insurance you hold or mean to buy. No policy number and no nominee is kept.", [
        many("covers", "InsuranceCover"), many("quotes", "InsuranceQuote", "offers being compared"),
        one("advisorCall", "AdvisorCall", "a call with an advisor"),
    ]),
    "InsuranceCover": ("One cover.", [
        ident("example-cover", "unique within `covers`"),
        word("kind", ("health", "term", "accident", "other"), "\"other\" when absent; `term` is listed under Home"),
        text("holder", "whose it is, in your words", "Self"),
        word("status", ("toBuy", "applied", "active"), "\"toBuy\" when absent"),
        text("insurer", example="Example Insurer"), text("planName", example="Sample plan"),
        money("coverAmount", "rupees", 1000000, high=1e12), money("yearlyPremium", "rupees", 12000, high=1e12),
        day("dueDate", "the day to buy it by, or once `active` its renewal day", blank=True),
        text("policyNote"),
        text("assignedTo", "the lender it is assigned to, or is to be", "Example Bank"),
        word("assignmentStatus", ("none", "planned", "done"), "\"none\" when absent"),
    ]),
    "InsuranceQuote": ("One offer for a cover. Leave out what the offer does not say.", [
        ident("example-quote", "unique within `quotes`"),
        text("coverID", "the `id` of one of `covers`; a quote without one is refused", "example-cover"),
        text("insurer", example="Example Insurer"), text("planName", example="Sample plan"),
        money("coverAmount", "rupees", 1000000, high=1e12), money("yearlyPremium", "rupees", 12000, high=1e12),
        text("roomRentLimit", "health: the policy's words, or \"No limit\"", "No limit"),
        percent("copayPercent", "health: your share of each claim", 0),
        whole("existingIllnessWaitMonths", "health", 36, low=0, high=1200),
        word("restoration", ("yes", "no", "unknown"), "health: is the cover restored after a claim", "unknown"),
        text("noClaimBonus", "health"), text("hospitalsNearby", "health"),
        percent("claimRatioPercent", "claim settlement ratio", 98),
        text("claimRatioYear", "the year the ratio is for", "2025-26"),
        whole("coverUntilAge", "term", 60, low=0, high=150),
        word("disabilityWaiver", ("yes", "no", "unknown"), "term: premium waived on disability", "unknown"),
        word("criticalIllnessRider", ("yes", "no", "unknown"), "term", "unknown"),
        text("source", "where the figures came from", "The insurer's brochure"),
        day("asOf", "the day of the figures", blank=True), text("note"),
        flag("chosen", "the one you picked; at most one for a cover", False),
    ]),
    "AdvisorCall": ("A call noted so it shows as a to-do until done.", [
        text("who", example="An advisor"), day("date", blank=True), clock("time", blank=True), text("note"),
        flag("done", example=False),
    ]),
    "PlanPatchGroup": ("One update group (also the whole of a plan/updates/ file).", [
        ident("example-update", "a phone applies an id once"), text("summary", "shown before applying", "Example"),
        many("ops", "PlanPatchOp", "every `test` must match, or nothing changes"),
    ]),
    "PlanPatchOp": ("One operation, as in JSON Patch (RFC 6902).", [
        word("op", ("test", "replace", "add", "remove"), required=True),
        text("path", "where in the plan, such as `/tasks/0/title`; `-` appends to a list", "/homeStatus/headline",
             required=True),
        F("value", "any", "needed by every operation but `remove`", "Registration is booked"),
    ]),
    "AppliedPatch": ("A group this phone has decided; written by the app.", [
        ident("example-applied"), word("result", ("applied", "skipped"), "\"skipped\" when absent"),
        text("date", example="2027-02-01"),
    ]),
}

# The keys the decoder cannot do without once the object holding them is there. The app writes every one of them,
# and reads a saved or imported file that lacks one by filling it in (PlanShape); the same Codable types refuse
# a row an update group adds without it. A version 2 plan is held to all of them. Core's PlanFormatTests asks
# the decoder, key by key, and fails when this table differs (27 Dec 2026: 389 keys).
DECODER: dict[str, str] = {
    "PlanData": "schemaVersion title asOf propertyName propertyAddress mapURL meetingDate "
                "advertisedPlotSqFt approvedPlotSqM inputs banks evidence holdings lots tasks snags "
                "furniture payments meetingNotes selectedBankID generalNotes",
    "PurchaseInputs": "price requestedLoan annualRate years registeredAgreement bankCash cardDues "
                      "confirmedAdditionalCash confirmedNetRedemptions monthlyNetIncome closingDate "
                      "offsetBalance offsetRate alternativeAfterTaxYield annualOffsetFees inputNotes",
    "BankOffer": "id name product quotedOn status servicing structure costs questions sourceURLs notes",
    "EvidenceItem": "id title summary status asOf source important",
    "HoldingSnapshot": "id name value asOf status source note",
    "TaxLot": "id instrument folio acquiredOn units unitCost taxClass exitLoadPercent exitLoadDays",
    "JourneyTask": "id stage title detail required complete dueDate notes",
    "TaskLink": "title url",
    "TaskLiveCheck": "kind reference",
    "TaskLiveCheckResult": "checkedAt status",
    "LandRecordQuery": "villageID surveys lookFor",
    "LandSurvey": "surveyNo",
    "SnagItem": "id room issue agreedFix responsible dueDate status notes photoNames",
    "FurnitureItem": "id name disposition condition confirmed",
    "PaymentMilestone": "id title date grossAmount tdsWithheld paid receipt note",
    "MeetingPreparation": "referenceBrief lenderRouteNotes liquidityTokenGuidance agreementAnnexureDraft outcome "
                          "nextAction recommendedSnags",
    "MeetingReference": "id title summary asOf status source",
    "DecisionWorkspace": "tokenOptions protections scenarios bankTerms meetingOutcome nextAction",
    "TokenOption": "id title refundTerms status",
    "DecisionProtection": "id kind confirmed evidence",
    "PurchaseScenario": "id title notes asOf inputs funding",
    "ScenarioFunding": "id title availability availableOn status note purchaseUsable",
    "BankDecisionTerms": "id bankID quoteStatus quotedOn conditions",
    "FinanceWorkspace": "asOf sourceNote cards repayment",
    "FinanceCard": "id name note",
    "FinanceReferenceSection": "id title body",
    "RepaymentInputs": "jobSwitchDelayMonths incrementAllocationPercent isSanctioned",
    "RoadmapAssumption": "id text status",
    "RoadmapEvent": "id date title",
    "HeldMoney": "id person accountLabel principal heldFrom taxRatePercent",
    "HeldMoneyRateTable": "effectiveFrom slabs",
    "HeldMoneySlab": "ratePercent",
    "HeldMoneyPayment": "id date amount",
    "HeldMoneyStatement": "importedOn periodFrom periodTo balances interestCredits",
    "HeldMoneyBalance": "date balance",
    "HeldMoneyCredit": "date amount",
    "BankAccount": "id bank balance asOf fromStatement",
    "TaxYearRecord": "year regime",
    "TaxSalary": "taxableIncome taxForYear taxCutToDate asOfMonth source",
    "TaxPayslip": "month netPay incomeTax source",
    "TaxIncomeLine": "id kind label entries source",
    "TaxDatedAmount": "date amount",
    "TaxPayment": "id kind date amount source",
    "TaxDocumentRecord": "id kind title importedOn",
    "TaxDebitNote": "date amount answer byOwner",
    "TaxSource": "kind importedOn",
    "JobLead": "id company role link",
    "JobFit": "score basis ratedOn resumeStamp",
    "JobSearchRun": "at added",
    "LedgerInboxItem": "id kind title",
    "LedgerRowNotice": "tab row reason",
    "HealthWorkspace": "startDate durationDays sourceTitle sourceDate sourceNotes habits milestones logs "
                       "referenceSections archivedCycles",
    "HealthHabit": "id title time detail category weekdays enabled requiresClinicalConfirmation",
    "HealthMilestone": "id title time detail completed requiresClinicalConfirmation",
    "HealthLog": "id date cycleStartDate completedHabitIDs note",
    "HealthReferenceSection": "id title body",
    "HealthCycleArchive": "id startDate durationDays milestones",
    "PropertyReviewData": "status asOf scope summary officialProjectName officialPromoter "
                          "individualAuthorityStatus marketedAreaBasis measuredBuildingAreaBasis reportSections "
                          "comparables valuationInputs",
    "PropertyReviewSection": "id title body status sourceURLs",
    "PropertyComparable": "id title areaBasis sourceURL checkedAt caveats",
    "PropertyValuationInputs": "sourceNote asOf",
    "HomeStatus": "asOf headline phases ownership documents questions",
    "HomePhase": "id title status summary",
    "HomeFact": "id label value source status",
    "HomeDocument": "id title kind location status",
    "HomeLoanStatus": "lender scheme sanctionedOn sanctionedAmount annualRate rateBasis tenureMonths "
                      "moratoriumMonths emi firstEMIDate draws drawRequirements",
    "HomeDraw": "id plannedDate amount status",
    "HomeLoanAccount": "asOf outstanding interest",
    "HomeLoanInterestEntry": "id appliedOn amount",
    "HomeLoanPayment": "id paidOn amount",
    "HomeLoanRateChange": "id effectiveFrom annualRate",
    "HomeLoanRateLink": "benchmark spreadOverRepo sources",
    "HomeConstruction": "builder agreementDate contractAmount durationNote signedByAllParties stages "
                        "paymentIDs",
    "ConstructionStage": "id title amount condition status",
    "HomeQuestion": "id title detail resolved",
    "MoveInItem": "id",
    "MoveInOption": "id",
    "WalkthroughRoom": "id",
    "InsuranceCover": "id",
    "InsuranceQuote": "id",
    "PlanPatchGroup": "id summary ops",
    "PlanPatchOp": "op path",
    "AppliedPatch": "id result date",
}


# Keys described in template/profile/README.md instead of a table above; check_rules checks their shape.
PENDING = {("RoadmapEvent", "covers")}


def fields(name: str) -> list[F]:
    return TYPES[name][1]


# ---------------------------------------------------------------- examples

def example(name: str) -> dict:
    """One row of a type with every key filled, the invented values of the tables above."""
    row: dict = {}
    for field in fields(name):
        if field.legacy:
            continue
        if field.kind == "object":
            row[field.name] = example(field.of)
        elif field.kind == "map" and field.of in TYPES:
            row[field.name] = {"example-link": example(field.of)}
        elif field.kind == "list" and field.of in TYPES:
            rows = []
            for change in field.items or [{}]:
                item = example(field.of)
                for key, value in change.items():
                    if value is None:
                        item.pop(key, None)
                    else:
                        item[key] = value
                rows.append(item)
            row[field.name] = rows
        else:
            row[field.name] = copy.deepcopy(field.example)
    return row


# ---------------------------------------------------------------- checking

def a_day(value: str) -> bool:
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value):
        return False
    try:
        return 1900 <= datetime.date.fromisoformat(value).year <= 2100
    except ValueError:
        return False


def a_month(value: str) -> bool:
    return bool(re.fullmatch(r"[0-9]{4}-[0-9]{2}", value)) and a_day(value + "-01")


def a_stamp(value: str) -> bool:
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:?[0-9]{2})",
                        value):
        return False
    return a_day(value[:10]) and int(value[11:13]) < 24 and int(value[14:16]) < 60 and int(value[17:19]) < 61


def a_link(value: str, schemes: tuple) -> bool:
    if any(c.isspace() for c in value):
        return False
    try:
        parts = urlsplit(value)
        return parts.scheme.lower() in schemes and bool(parts.hostname) and "@" not in parts.netloc
    except ValueError:
        return False


def plain(value: float) -> str:
    """A limit as a person writes it: 1000000000000, not 1e+12."""
    return str(int(value)) if value == int(value) else str(value)


def amount_words(field: F) -> str:
    if field.above is not None:
        limit = f"more than {plain(field.above)}"
        return limit if field.high is None else f"{limit} and at most {plain(field.high)}"
    if field.low is not None and field.high is not None:
        return f"from {plain(field.low)} to {plain(field.high)}"
    if field.low is not None:
        return f"{plain(field.low)} or more"
    return f"at most {plain(field.high)}" if field.high is not None else "a number"


def kind_words(field: F) -> str:
    """What a key takes, in the words the errors and the document use."""
    empty = " or empty" if field.blank else ""
    if field.kind == "number":
        if field.low is None and field.high is None and field.above is None:
            return "a number"
        return f"a number, {amount_words(field)}"
    if field.kind == "whole":
        if field.low is None and field.high is None:
            return "a whole number"
        return f"a whole number, {amount_words(field)}"
    if field.kind == "word":
        return "one of " + ", ".join(f'"{w}"' for w in field.words)
    return {"text": "text", "flag": "true or false", "day": "a date written YYYY-MM-DD" + empty,
            "month": "a month written YYYY-MM", "time": "a time written HH:mm" + empty,
            "stamp": "a date and time written like 2027-01-15T04:30:00Z",
            "url": "an https address" + empty, "joblink": "an http or https address",
            "taxyear": "a tax year written like 2026-27", "any": "any JSON value",
            "object": "an object", "list": "a list", "map": "an object"}[field.kind]


class Found:
    def __init__(self) -> None:
        self.errors: list[tuple[str, str]] = []
        self.notes: list[tuple[str, str]] = []
        # A version 2 file, which the app writes whole; an older one is filled in as it is read.
        self.current = False

    def error(self, path: str, why: str) -> None:
        self.errors.append((path, why))

    def note(self, path: str, why: str) -> None:
        self.notes.append((path, why))


def join(path: str, key: str) -> str:
    return f"{path}.{key}" if path else key


def check_scalar(value: object, field: F, kind: str, path: str, out: Found) -> None:
    # A row of a list is checked as its own kind, which the list's field does not describe.
    words = kind_words(field if kind == field.kind else F("", kind, blank=field.blank))
    must = f"must be {words}"
    if kind in ("number", "whole"):
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
            out.error(path, f"{must}; write it as a plain JSON number, without quotes, commas or signs such as %")
        elif kind == "whole" and value != int(value):
            out.error(path, must)
        elif ((field.low is not None and value < field.low) or (field.high is not None and value > field.high)
              or (field.above is not None and value <= field.above)):
            out.error(path, must)
        return
    if kind == "flag":
        if not isinstance(value, bool):
            out.error(path, "must be true or false, without quotes")
        return
    if not isinstance(value, str):
        out.error(path, f"{must}, in quotes")
        return
    if kind == "day" and not (field.blank and value == "") and not a_day(value):
        out.error(path, must)
    elif kind == "month" and not a_month(value):
        out.error(path, must)
    elif kind == "time" and not (field.blank and value == "") and not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", value):
        out.error(path, must)
    elif kind == "stamp" and not a_stamp(value):
        out.error(path, must)
    elif kind == "url" and not (field.blank and value == "") and not a_link(value, ("https",)):
        out.error(path, f"{must}; no spaces, no user name")
    elif kind == "joblink" and ("..." in value or "\u2026" in value or not a_link(value, ("http", "https"))
                                or "." not in (urlsplit(value).hostname or "")):
        out.error(path, f"{must}, written out in full")
    elif kind == "taxyear" and not (re.fullmatch(r"[0-9]{4}-[0-9]{2}", value) and 1900 <= int(value[:4]) <= 2200
                                    and int(value[5:]) == (int(value[:4]) + 1) % 100):
        out.error(path, must)
    elif kind == "word":
        if value in field.words or value in field.also:
            return
        allowed = "must be " + kind_words(field)
        if field.keeps_unknown:
            out.note(path, f"a word this Hub does not act on; it {allowed}")
        else:
            out.error(path, allowed)
    elif field.pattern and not re.fullmatch(field.pattern, value):
        out.error(path, f"must be {field.says}")
    elif field.filled and not value.strip():
        out.error(path, "must not be empty")
    elif field.longest is not None and len(value) > field.longest:
        out.error(path, f"must be at most {field.longest} characters")


def check_value(value: object, field: F, path: str, out: Found) -> None:
    if field.kind == "any":
        return
    if field.kind == "object":
        check_object(value, field.of, path, out)
    elif field.kind == "map":
        if not isinstance(value, dict):
            out.error(path, "must be an object")
            return
        if field.of in TYPES:
            # The keys hold the plan's own ids, so an error names the entry by its place.
            for index, entry in enumerate(value.values()):
                check_object(entry, field.of, f"{path}[{index}]", out)
            return
        for entry in value.values():
            words = entry if isinstance(entry, list) else [entry]
            if any(w not in field.words for w in words):
                out.error(path, "holds a value other than " + ", ".join(f'"{w}"' for w in field.words))
                return
    elif field.kind == "list":
        if not isinstance(value, list):
            out.error(path, "must be a list, in [ ]")
            return
        if field.count and not field.count[0] <= len(value) <= field.count[1]:
            out.error(path, f"must hold {field.count[0]} to {field.count[1]} entries")
        for index, item in enumerate(value):
            where = f"{path}[{index}]"
            if field.of in TYPES:
                check_object(item, field.of, where, out)
            else:
                check_scalar(item, field, field.of, where, out)
    else:
        check_scalar(value, field, field.kind, path, out)


def needs(name: str, field: F) -> bool:
    """Whether a plan written today must carry the key."""
    return field.required is True or field.name in DECODER.get(name, "").split()


def check_object(value: object, name: str, path: str, out: Found) -> None:
    if not isinstance(value, dict):
        out.error(path or "the file", "must be an object, in { }")
        return
    known = {f.name: f for f in fields(name)}
    for key, field in known.items():
        given = value.get(key)
        if given is None:
            if field.required is True or (out.current and needs(name, field)):
                out.error(join(path, key), f"is missing; it must be {kind_words(field)}")
            continue
        check_value(given, field, join(path, key), out)
    ignored = 0
    absent = [k for k in known if k not in value]
    for key in value:
        if key in known or key.startswith("_") or (name, key) in PENDING:
            continue
        # A misspelt key is named: it is close to a real one. Any other stays unnamed, as it is content.
        close = difflib.get_close_matches(key.lower(), [k.lower() for k in absent], n=1, cutoff=0.75)
        if close:
            meant = next(k for k in absent if k.lower() == close[0])
            out.error(join(path, key), f"Hub does not know this key and would ignore it; did you mean {meant}?")
        else:
            ignored += 1
    if ignored:
        out.note(path or "the file", f"{ignored} key(s) Hub ignores; docs/PLAN-FORMAT.md lists the ones it reads")


def rows(value: object, key: str) -> list[tuple[int, dict]]:
    found = value.get(key) if isinstance(value, dict) else None
    return [(i, r) for i, r in enumerate(found) if isinstance(r, dict)] if isinstance(found, list) else []


def part(value: object, *path: str) -> dict:
    for key in path:
        value = value.get(key) if isinstance(value, dict) else None
    return value if isinstance(value, dict) else {}


def unique(lists: list[tuple[str, dict]], out: Found, key: str = "id", scope: str = "") -> None:
    """Each row's `key` differs from every other's in all the lists given."""
    seen: dict[str, str] = {}
    for path, row in lists:
        value = row.get(key)
        if not isinstance(value, str) or not value.strip():
            continue
        if value in seen:
            out.error(f"{path}.{key}", f"the same {key} as {seen[value]}.{key}; {key}s must differ {scope}".rstrip())
        else:
            seen[value] = path


def listed(value: object, key: str, path: str) -> list[tuple[str, dict]]:
    return [(f"{join(path, key)}[{i}]", row) for i, row in rows(value, key)]


def within(value: object, path: str, out: Found, *keys: str) -> None:
    for key in keys:
        unique(listed(value, key, path), out, scope=f"within {key}")


def both(first: object, second: object, test) -> bool:
    """A comparison of two values, only when both are the kind it compares; other checks report the rest."""
    kinds = (int, float) if isinstance(first, (int, float)) else str
    return isinstance(first, kinds) and isinstance(second, kinds) and test(first, second)


def check_rules(plan: dict, out: Found) -> None:
    """What holds between keys."""
    shared = [r for key in ("banks", "evidence", "holdings", "lots", "tasks", "snags", "furniture", "payments")
              for r in listed(plan, key, "")]
    unique(shared, out, scope="across banks, evidence, holdings, lots, tasks, snags, furniture and payments")
    for path, lot in listed(plan, "lots", ""):
        if lot.get("taxClass") == TAX_CLASSES[0] and lot.get("sttPercent") is None:
            out.error(f"{path}.sttPercent", f'is missing; it is needed when taxClass is "{TAX_CLASSES[0]}"')
    for path, payment in listed(plan, "payments", ""):
        if both(payment.get("tdsWithheld"), payment.get("grossAmount"), lambda tds, gross: tds > gross):
            out.error(f"{path}.tdsWithheld", "must not be more than grossAmount")

    for path, task in listed(plan, "tasks", ""):
        check = part(task, "liveCheck")
        kind, reference = check.get("kind"), check.get("reference")
        if kind in ("mpRCMSApplicationStatus", "mpBhulekhOwnerRecord"):
            if not (isinstance(reference, str) and re.fullmatch(r"[A-Za-z0-9\-/._]{1,64}", reference)):
                out.error(f"{path}.liveCheck.reference", "must be at most 64 of letters, digits, - / . _")
            if kind == "mpBhulekhOwnerRecord" and not isinstance(check.get("landRecord"), dict):
                out.error(f"{path}.liveCheck.landRecord", f'is missing; it is needed when kind is "{kind}"')

    preparation = part(plan, "meetingPreparation")
    unique([r for key in ("referenceBrief", "lenderRouteNotes", "liquidityTokenGuidance", "agreementAnnexureDraft")
            for r in listed(preparation, key, "meetingPreparation")], out, scope="across the four note lists")
    within(preparation, "meetingPreparation", out, "recommendedSnags")

    decision, path = part(plan, "decisionWorkspace"), "decisionWorkspace"
    choices = []
    for key in ("tokenOptions", "protections", "scenarios", "bankTerms"):
        choices += listed(decision, key, path)
    for where, scenario in listed(decision, "scenarios", path):
        choices += listed(scenario, "funding", where)
    unique(choices, out, scope="across decisionWorkspace")
    unique(listed(decision, "protections", path), out, key="kind", scope="between protections")
    for where, row in listed(decision, "protections", path):
        if row.get("confirmed") is True and not str(row.get("evidence") or "").strip():
            out.error(f"{where}.evidence", "must say where it is written when confirmed is true")
    banks = {b.get("id") for _, b in rows(plan, "banks") if isinstance(b.get("id"), str)}
    unique(listed(decision, "bankTerms", path), out, key="bankID", scope="between bankTerms")
    for where, row in listed(decision, "bankTerms", path):
        if isinstance(row.get("bankID"), str) and row["bankID"] not in banks:
            out.error(f"{where}.bankID", "is not the id of any of banks")

    finance = part(plan, "financeWorkspace")
    within(finance, "financeWorkspace", out, "cards", "heldMoney", "accounts")
    within(part(finance, "roadmap"), "financeWorkspace.roadmap", out, "events", "assumptions")
    for where, event in listed(part(finance, "roadmap"), "events", "financeWorkspace.roadmap"):
        covers = event.get("covers")
        if covers is not None and not (isinstance(covers, list) and all(
                isinstance(c, dict) and all(isinstance(c.get(k) or "", str) for k in ("kind", "sourceID"))
                for c in covers)):
            out.error(f"{where}.covers", 'must be a list of objects, each {"kind": "...", "sourceID": "..."}')
    for where, held in listed(finance, "heldMoney", "financeWorkspace"):
        unique(listed(held, "payments", where), out, scope="within payments")
        earlier = ""
        for table_path, table in listed(held, "rateTables", where):
            start = table.get("effectiveFrom")
            if isinstance(start, str) and a_day(start):
                if start <= earlier:
                    out.error(f"{table_path}.effectiveFrom", "must be later than the table before it")
                earlier = start
            slabs = listed(table, "slabs", table_path)
            if not slabs or slabs[-1][1].get("upTo") is not None:
                out.error(f"{table_path}.slabs", "needs at least one slab, and the last one has no upTo")
            top = 0.0
            for slab_path, slab in slabs[:-1]:
                value = slab.get("upTo")
                if isinstance(value, (int, float)) and value > top:
                    top = value
                else:
                    out.error(f"{slab_path}.upTo", "must be more than the slab before it; only the last has none")
        statement = part(held, "statement")
        if both(statement.get("periodFrom"), statement.get("periodTo"), lambda start, end: start > end):
            out.error(f"{where}.statement.periodTo", "must not be before periodFrom")
        earlier = ""
        for row_path, balance in listed(statement, "balances", f"{where}.statement"):
            when = balance.get("date")
            if isinstance(when, str) and a_day(when):
                if when <= earlier:
                    out.error(f"{row_path}.date", "must be later than the balance before it")
                earlier = when
    tax = part(finance, "taxYear")
    unique(listed(tax, "payslips", "financeWorkspace.taxYear"), out, key="month", scope="between payslips")
    within(tax, "financeWorkspace.taxYear", out, "lines", "payments", "documents")
    within(part(finance, "jobSwitch"), "financeWorkspace.jobSwitch", out, "leads")

    health = part(plan, "healthWorkspace")
    within(health, "healthWorkspace", out, "habits", "milestones", "logs", "referenceSections", "archivedCycles")

    home = part(plan, "homeStatus")
    within(home, "homeStatus", out, "phases", "ownership", "documents", "questions")
    loan = part(home, "loan")
    within(loan, "homeStatus.loan", out, "draws", "rateChanges")
    within(part(loan, "account"), "homeStatus.loan.account", out, "interest", "payments")
    within(part(home, "construction"), "homeStatus.construction", out, "stages")
    earlier = None
    for where, change in listed(loan, "rateChanges", "homeStatus.loan"):
        start = change.get("effectiveFrom")
        if isinstance(start, str) and a_day(start):
            if both(start, loan.get("sanctionedOn"), lambda new, sanction: new < sanction):
                out.error(f"{where}.effectiveFrom", "must not be before sanctionedOn")
            if earlier and start <= earlier:
                out.error(f"{where}.effectiveFrom", "must be later than the change before it")
            earlier = start
    for where, entry in listed(part(loan, "account"), "interest", "homeStatus.loan.account"):
        if both(entry.get("paidOn"), entry.get("appliedOn"), lambda paid, applied: paid < applied):
            out.error(f"{where}.paidOn", "must not be before appliedOn")

    move = part(plan, "moveIn")
    within(move, "moveIn", out, "items")
    for where, item in listed(move, "items", "moveIn"):
        within(item, where, out, "options")
        chosen = item.get("chosenOptionID")
        if isinstance(chosen, str) and chosen not in [o.get("id") for _, o in rows(item, "options")]:
            out.error(f"{where}.chosenOptionID", "is not the id of any of this item's options")
    walkthrough = part(move, "walkthrough")
    within(walkthrough, "moveIn.walkthrough", out, "rooms")
    earlier = 0
    for where, room in listed(walkthrough, "rooms", "moveIn.walkthrough"):
        start = room.get("startSeconds")
        if isinstance(start, (int, float)):
            if start < earlier:
                out.error(f"{where}.startSeconds", "must not be before the room above")
            earlier = start

    insurance = part(plan, "insurance")
    within(insurance, "insurance", out, "covers", "quotes")
    covers = {c.get("id") for _, c in rows(insurance, "covers") if isinstance(c.get("id"), str)}
    chosen: set = set()
    for where, quote in listed(insurance, "quotes", "insurance"):
        cover = quote.get("coverID")
        if not (isinstance(cover, str) and cover in covers):
            out.error(f"{where}.coverID", "is not the id of any of the insurance covers")
        elif quote.get("chosen") is True:
            if cover in chosen:
                out.error(f"{where}.chosen", "is true for a second quote of the same cover")
            chosen.add(cover)

    # The app keeps these and shows nothing for them, so they are pointed out rather than refused.
    def dangling(value: object, ids: set, where: str, of: str) -> None:
        if isinstance(value, str) and value and value not in ids:
            out.note(where, f"is not the id of any of {of}")

    dangling(plan.get("selectedBankID"), banks, "selectedBankID", "banks")
    payments = {p.get("id") for _, p in rows(plan, "payments") if isinstance(p.get("id"), str)}
    for index, value in enumerate(part(home, "construction").get("paymentIDs") or []):
        dangling(value, payments, f"homeStatus.construction.paymentIDs[{index}]", "payments")
    draws = {d.get("id") for _, d in rows(loan, "draws") if isinstance(d.get("id"), str)}
    for where, question in listed(home, "questions", "homeStatus"):
        dangling(question.get("drawID"), draws, f"{where}.drawID", "the loan's draws")


def check_plan(plan: object) -> Found:
    """Everything wrong with a plan already parsed from JSON. No message quotes a value of the plan."""
    out = Found()
    if not isinstance(plan, dict):
        out.error("the file", "is not a plan: it must be an object, in { }")
        return out
    version = plan.get("schemaVersion")
    if version is None and "inputs" not in plan:
        out.error("schemaVersion", "is missing; write 2")
        return out
    if version is not None and (isinstance(version, bool) or version not in VERSIONS):
        out.error("schemaVersion", "is not a plan this Hub reads; write 2")
        return out
    out.current = version == 2
    check_object(plan, "PlanData", "", out)
    check_rules(plan, out)
    return out


def check_group(group: object, path: str, out: Found) -> None:
    check_object(group, "PlanPatchGroup", path, out)


# ---------------------------------------------------------------- update groups

def pointer(text: str) -> list[str] | None:
    if text == "":
        return []
    if not text.startswith("/"):
        return None
    return [t.replace("~1", "/").replace("~0", "~") for t in text[1:].split("/")]


def position(token: str, length: int, at_end: bool) -> int | None:
    if at_end and token == "-":
        return length
    if not re.fullmatch(r"0|[1-9][0-9]*", token):
        return None
    index = int(token)
    return index if index < length or (at_end and index == length) else None


def same(first: object, second: object) -> bool:
    """JSON equality: true is not 1, which Python's == would say it is."""
    if isinstance(first, bool) or isinstance(second, bool):
        return first is second
    if isinstance(first, dict) and isinstance(second, dict):
        return first.keys() == second.keys() and all(same(v, second[k]) for k, v in first.items())
    if isinstance(first, list) and isinstance(second, list):
        return len(first) == len(second) and all(map(same, first, second))
    return type(first) in (int, float, str, type(None)) and first == second


def apply(plan: object, ops: list) -> tuple[object, int | None]:
    """The plan after the operations (PlanPatch.swift), or the number of the first one that does not apply."""
    tree = copy.deepcopy(plan)
    for count, op in enumerate(ops, 1):
        path = pointer(op.get("path", "")) if isinstance(op, dict) else None
        if path is None:
            return plan, count
        kind, value = op.get("op"), copy.deepcopy(op.get("value"))
        if kind != "remove" and "value" not in op:
            return plan, count
        if not path:
            if kind == "test" and same(tree, value):
                continue
            if kind in ("add", "replace"):
                tree = value
                continue
            return plan, count
        parent = tree
        for token in path[:-1]:
            if isinstance(parent, dict) and token in parent:
                parent = parent[token]
            elif isinstance(parent, list) and position(token, len(parent), False) is not None:
                parent = parent[int(token)]
            else:
                return plan, count
        last = path[-1]
        if isinstance(parent, dict):
            if kind == "add":
                parent[last] = value
            elif last not in parent:
                return plan, count
            elif kind == "replace":
                parent[last] = value
            elif kind == "remove":
                del parent[last]
            elif kind != "test" or not same(parent[last], value):
                return plan, count
        elif isinstance(parent, list):
            index = position(last, len(parent), kind == "add")
            if index is None:
                return plan, count
            if kind == "add":
                parent.insert(index, value)
            elif kind == "replace":
                parent[index] = value
            elif kind == "remove":
                del parent[index]
            elif kind != "test" or not same(parent[index], value):
                return plan, count
        else:
            return plan, count
    return tree, None
