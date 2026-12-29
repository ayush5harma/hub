<!-- Written by scripts/plan_format.py from scripts/plan_schema.py. Edit those, not this file. -->
# The plan format

`plan/PersonalPlan.json` in a [profile folder](../template/profile) is one JSON object, the same one **Share
Plan** writes. It holds the Home, Finance and Health areas. Every example value here is invented; a complete,
small plan is [template/profile/plan/PersonalPlan.json](../template/profile/plan/PersonalPlan.json).

- Write `"schemaVersion": 2`. Every section of the plan that is an object is optional. Inside an object or row
  that you do write, the keys marked **yes** under "Needed" must be there: give an empty text `""`, an empty list
  `[]`, `false` or `0` where you have nothing to say. Leave out every other key you do not know; Hub shows a
  missing figure as unknown.
- Amounts are plain JSON numbers in rupees, such as `100000`: no quotes, commas or signs.
- Dates are `"YYYY-MM-DD"`, months `"YYYY-MM"`, times `"HH:mm"`.
- An `id` is any text you choose, different within its list. Keep it once a phone has the plan.
- Keys are case sensitive. A key starting `_` is ignored, so it can carry your own comment.
- Check the file with `python3 scripts/hub_profile.py check <profile folder>`.

"Needed" says when a key must be there once the object holding it is. The app itself fills most of them in when it
reads an older or partial file, but it refuses an update group that adds a row without them, and
`hub_profile.py check` asks for them in a version 2 plan.

## Contents

[`PlanData`](#plandata) · [`PurchaseInputs`](#purchaseinputs) · [`BankOffer`](#bankoffer) · [`EvidenceItem`](#evidenceitem) · [`HoldingSnapshot`](#holdingsnapshot) · [`TaxLot`](#taxlot) · [`JourneyTask`](#journeytask) · [`TaskLink`](#tasklink) · [`TaskLiveCheck`](#tasklivecheck) · [`TaskLiveCheckResult`](#tasklivecheckresult) · [`LandRecordQuery`](#landrecordquery) · [`LandSurvey`](#landsurvey) · [`SnagItem`](#snagitem) · [`FurnitureItem`](#furnitureitem) · [`PaymentMilestone`](#paymentmilestone) · [`MeetingPreparation`](#meetingpreparation) · [`MeetingReference`](#meetingreference) · [`DecisionWorkspace`](#decisionworkspace) · [`TokenOption`](#tokenoption) · [`DecisionProtection`](#decisionprotection) · [`PurchaseScenario`](#purchasescenario) · [`ScenarioFunding`](#scenariofunding) · [`BankDecisionTerms`](#bankdecisionterms) · [`FinanceWorkspace`](#financeworkspace) · [`FinanceCard`](#financecard) · [`FinanceReferenceSection`](#financereferencesection) · [`RepaymentInputs`](#repaymentinputs) · [`FinanceRoadmap`](#financeroadmap) · [`RoadmapBalance`](#roadmapbalance) · [`RoadmapAssumption`](#roadmapassumption) · [`RoadmapEvent`](#roadmapevent) · [`RoadmapAction`](#roadmapaction) · [`HeldMoney`](#heldmoney) · [`HeldMoneyRateTable`](#heldmoneyratetable) · [`HeldMoneySlab`](#heldmoneyslab) · [`HeldMoneyPayment`](#heldmoneypayment) · [`HeldMoneyStatement`](#heldmoneystatement) · [`HeldMoneyBalance`](#heldmoneybalance) · [`HeldMoneyCredit`](#heldmoneycredit) · [`BankAccount`](#bankaccount) · [`TaxYearRecord`](#taxyearrecord) · [`TaxSalary`](#taxsalary) · [`TaxPayslip`](#taxpayslip) · [`TaxIncomeLine`](#taxincomeline) · [`TaxDatedAmount`](#taxdatedamount) · [`TaxPayment`](#taxpayment) · [`TaxDocumentRecord`](#taxdocumentrecord) · [`TaxDebitNote`](#taxdebitnote) · [`TaxSource`](#taxsource) · [`JobSwitchWorkspace`](#jobswitchworkspace) · [`JobSearchProfile`](#jobsearchprofile) · [`JobCurrentPackage`](#jobcurrentpackage) · [`JobLead`](#joblead) · [`JobFit`](#jobfit) · [`JobSearchRun`](#jobsearchrun) · [`LedgerState`](#ledgerstate) · [`LedgerInboxItem`](#ledgerinboxitem) · [`LedgerRowNotice`](#ledgerrownotice) · [`HealthWorkspace`](#healthworkspace) · [`HealthHabit`](#healthhabit) · [`HealthMilestone`](#healthmilestone) · [`HealthLog`](#healthlog) · [`HealthReferenceSection`](#healthreferencesection) · [`HealthCycleArchive`](#healthcyclearchive) · [`PropertyReviewData`](#propertyreviewdata) · [`PropertyReviewSection`](#propertyreviewsection) · [`PropertyComparable`](#propertycomparable) · [`PropertyValuationInputs`](#propertyvaluationinputs) · [`HomeStatus`](#homestatus) · [`HomePhase`](#homephase) · [`HomeFact`](#homefact) · [`HomeDocument`](#homedocument) · [`HomeLoanStatus`](#homeloanstatus) · [`HomeDraw`](#homedraw) · [`HomeLoanAccount`](#homeloanaccount) · [`HomeLoanInterestEntry`](#homeloaninterestentry) · [`HomeLoanPayment`](#homeloanpayment) · [`HomeLoanRateChange`](#homeloanratechange) · [`HomeLoanRateLink`](#homeloanratelink) · [`HomeConstruction`](#homeconstruction) · [`ConstructionStage`](#constructionstage) · [`HomeQuestion`](#homequestion) · [`HubConnections`](#hubconnections) · [`AppleSync`](#applesync) · [`LinkedState`](#linkedstate) · [`LinkedWrite`](#linkedwrite) · [`LinkedChange`](#linkedchange) · [`MoveInPlan`](#moveinplan) · [`MoveInItem`](#moveinitem) · [`MoveInOption`](#moveinoption) · [`MoveInResearch`](#moveinresearch) · [`HouseWalkthrough`](#housewalkthrough) · [`WalkthroughRoom`](#walkthroughroom) · [`InsurancePlan`](#insuranceplan) · [`InsuranceCover`](#insurancecover) · [`InsuranceQuote`](#insurancequote) · [`AdvisorCall`](#advisorcall) · [`PlanPatchGroup`](#planpatchgroup) · [`PlanPatchOp`](#planpatchop) · [`AppliedPatch`](#appliedpatch)

## PlanData

The whole plan: the top level of plan/PersonalPlan.json.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `schemaVersion` | a whole number | yes | 2 for a plan written today; 1 is still read and upgraded | `2` |
| `title` | text | yes | a name for the plan | `"Sample plan"` |
| `asOf` | a date written YYYY-MM-DD or empty | yes | the day the plan's figures were gathered | `"2027-01-15"` |
| `propertyName` | text | yes | what Home calls the property | `"Sample House"` |
| `propertyAddress` | text | yes |  | `"Plot 1, Sample Road, Sampletown"` |
| `mapURL` | an https address or empty | yes | where Home's map button goes | `"https://maps.apple.com/?q=Sampletown"` |
| `meetingDate` | a date written YYYY-MM-DD or empty | yes | a coming meeting with the seller or a lender | `"2027-01-15"` |
| `advertisedPlotSqFt` | a number, 0 or more | yes | square feet; 0 or absent is not entered | `1000` |
| `approvedPlotSqM` | a number, 0 or more | yes | square metres; 0 or absent is not entered | `92.9` |
| `inputs` | object: [`PurchaseInputs`](#purchaseinputs) | yes | the purchase figures |  |
| `banks` | list of [`BankOffer`](#bankoffer) | yes | loan offers being compared |  |
| `evidence` | list of [`EvidenceItem`](#evidenceitem) | yes | papers and claims about the property |  |
| `holdings` | list of [`HoldingSnapshot`](#holdingsnapshot) | yes | savings and investments, as a list of values |  |
| `lots` | list of [`TaxLot`](#taxlot) | yes | purchases of investments, for the tax on selling |  |
| `tasks` | list of [`JourneyTask`](#journeytask) | yes | the to-dos of the purchase |  |
| `snags` | list of [`SnagItem`](#snagitem) | yes | repairs to ask the builder for |  |
| `furniture` | list of [`FurnitureItem`](#furnitureitem) | yes | what comes with the house |  |
| `payments` | list of [`PaymentMilestone`](#paymentmilestone) | yes | payments made or due on the purchase |  |
| `decisionWorkspace` | object: [`DecisionWorkspace`](#decisionworkspace) |  | token terms, protections and scenarios |  |
| `financeWorkspace` | object: [`FinanceWorkspace`](#financeworkspace) |  | the Finance area |  |
| `ledger` | object: [`LedgerState`](#ledgerstate) |  | written by the app when a shared sheet is connected; leave it out |  |
| `healthWorkspace` | object: [`HealthWorkspace`](#healthworkspace) |  | the Health area |  |
| `propertyReview` | object: [`PropertyReviewData`](#propertyreviewdata) |  | what is known about the property's value and papers |  |
| `homeStatus` | object: [`HomeStatus`](#homestatus) |  | where the purchase stands: phases, documents, loan, construction |  |
| `hubConnections` | object: [`HubConnections`](#hubconnections) |  | which Reminders list and calendars the app uses |  |
| `meetingPreparation` | object: [`MeetingPreparation`](#meetingpreparation) |  | notes for a meeting |  |
| `moveIn` | object: [`MoveInPlan`](#moveinplan) |  | shopping for the move and the house walkthrough |  |
| `insurance` | object: [`InsurancePlan`](#insuranceplan) |  | covers, quotes being compared and an advisor call |  |
| `pendingPatches` | list of [`PlanPatchGroup`](#planpatchgroup) |  | update groups a phone with a saved plan applies once, on its next launch |  |
| `appliedPatches` | list of [`AppliedPatch`](#appliedpatch) |  | written by the app; leave it out |  |
| `meetingNotes` | text | yes |  | `""` |
| `negotiationTarget` | a number, 0 or more |  | rupees: the price to aim for | `1000` |
| `maximumOffer` | a number, 0 or more |  | rupees: the most to offer | `1000` |
| `selectedBankID` | text | yes | the `id` of one of `banks` | `"example-bank"` |
| `generalNotes` | text | yes |  | `""` |

## PurchaseInputs

The figures the purchase sums are worked from. Absent means not entered.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `price` | a number, 0 or more | yes | rupees; 0 is not entered | `5000000` |
| `requestedLoan` | a number, 0 or more | yes | rupees | `3000000` |
| `annualRate` | a number, from 0 to 100 | yes | percent per year | `9` |
| `years` | a whole number, from 1 to 100 | yes | the loan's term; 20 when absent | `15` |
| `bankAcceptedCost` | a number, 0 or more |  | rupees: the cost the bank lends against | `1000` |
| `bankValuation` | a number, 0 or more |  | rupees | `1000` |
| `sanctionedLoan` | a number, 0 or more |  | rupees | `1000` |
| `stampValue` | a number, 0 or more |  | rupees: the value duty is charged on | `1000` |
| `stampDuty` | a number, 0 or more |  | rupees | `1000` |
| `registrationFee` | a number, 0 or more |  | rupees | `1000` |
| `gst` | a number, 0 or more |  | rupees | `1000` |
| `otherFees` | a number, 0 or more |  | rupees | `1000` |
| `mortgageCharges` | a number, 0 or more |  | rupees | `1000` |
| `renovationBudget` | a number, 0 or more |  | rupees | `1000` |
| `renovationLoan` | a number, 0 or more |  | rupees | `1000` |
| `renovationRate` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `renovationYears` | a whole number, from 1 to 100 |  |  | `5` |
| `alreadyPaid` | a number, 0 or more |  | rupees | `1000` |
| `tokenRequested` | a number, 0 or more |  | rupees | `1000` |
| `sellerResident` | true or false |  | whether the seller is resident in India | `true` |
| `registeredAgreement` | true or false | yes | whether a sale agreement is registered | `false` |
| `isPromoterSale` | true or false |  | whether a builder or promoter is selling | `false` |
| `bankCash` | a number, 0 or more | yes | rupees; `financeWorkspace.bankCash` replaces it once entered | `1000` |
| `emergencyReserve` | a number, 0 or more |  | rupees kept back and never spent on the house | `1000` |
| `operatingReserve` | a number, 0 or more |  | rupees | `1000` |
| `cardDues` | a number, 0 or more | yes | rupees | `1000` |
| `taxReserve` | a number, 0 or more |  | rupees | `1000` |
| `otherCommitted` | a number, 0 or more |  | rupees | `1000` |
| `confirmedAdditionalCash` | a number, 0 or more | yes | rupees | `1000` |
| `confirmedNetRedemptions` | a number, 0 or more | yes | rupees | `1000` |
| `monthlyNetIncome` | a number, 0 or more | yes | rupees a month, after tax | `1000` |
| `monthlySpending` | a number, 0 or more |  | rupees | `1000` |
| `otherMonthlyEMIs` | a number, 0 or more |  | rupees | `1000` |
| `monthlySIPs` | a number, 0 or more |  | rupees | `1000` |
| `expectedMonthlySurplus` | a number |  | rupees a month; may be negative | `1000` |
| `closingDate` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `offsetBalance` | a number, 0 or more | yes | rupees | `1000` |
| `offsetRate` | a number, from 0 to 100 | yes | percent per year | `8.5` |
| `alternativeAfterTaxYield` | a number, from 0 to 100 | yes | percent per year the offset money would earn elsewhere | `5` |
| `annualOffsetFees` | a number, 0 or more | yes | rupees a year | `1000` |
| `inputNotes` | text | yes |  | `""` |

## BankOffer

One lender's offer.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-bank"` |
| `name` | text | yes |  | `"Sample Bank"` |
| `product` | text | yes |  | `"Home loan"` |
| `rate` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `offsetRate` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `quotedOn` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `servicing` | text | yes |  | `""` |
| `structure` | text | yes |  | `""` |
| `costs` | text | yes |  | `""` |
| `questions` | list; each is text | yes |  | `["Example"]` |
| `sourceURLs` | list; each is an https address or empty | yes | https pages | `["https://example.com/rates"]` |
| `notes` | text | yes |  | `""` |

## EvidenceItem

One paper or claim.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-evidence"` |
| `title` | text | yes |  | `"Sample deed"` |
| `summary` | text | yes |  | `""` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `asOf` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `source` | text | yes |  | `""` |
| `url` | an https address or empty |  |  | `"https://example.com/page"` |
| `important` | true or false | yes |  | `true` |

## HoldingSnapshot

What one holding was worth on a day.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-holding"` |
| `name` | text | yes |  | `"Sample fund"` |
| `value` | a number, 0 or more | yes | rupees | `1000` |
| `invested` | a number, 0 or more |  | rupees | `1000` |
| `asOf` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `source` | text | yes |  | `""` |
| `note` | text | yes |  | `""` |
| `access` | one of "anytime", "locked" |  | whether it can be sold today | `"anytime"` |
| `availableOn` | a date written YYYY-MM-DD or empty |  | when a locked holding unlocks | `"2027-01-15"` |
| `plannedUse` | text |  |  | `""` |

## TaxLot

One purchase of an investment.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-lot"` |
| `instrument` | text, not empty | yes |  | `"Sample index fund"` |
| `folio` | text | yes | account or folio label | `"1234"` |
| `acquiredOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `units` | a number, more than 0 | yes |  | `10` |
| `unitCost` | a number, 0 or more | yes | rupees a unit | `100` |
| `taxClass` | one of "Equity / equity-oriented fund", "Slab-rate instrument", "Classification pending" | yes | "Classification pending" when absent | `"Equity / equity-oriented fund"` |
| `exitLoadPercent` | a number, from 0 to 100 | yes | percent | `1` |
| `exitLoadDays` | a whole number, 0 or more | yes | days the exit load applies for | `365` |
| `sttPercent` | a number, from 0 to 100 | when `taxClass` is "Equity / equity-oriented fund" | securities transaction tax, percent | `0.001` |

## JourneyTask

One to-do of the purchase.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-task"` |
| `stage` | one of "meeting", "Title & inspection", "Sale agreement", "Loan sanction", "Funds & payments", "Registration", "Possession & repairs", "After purchase" | yes | which part of the purchase; "After purchase" when absent | `"Title & inspection"` |
| `title` | text | yes |  | `"Check the title"` |
| `detail` | text | yes |  | `""` |
| `required` | true or false | yes | counted in the progress; true when absent | `true` |
| `complete` | true or false | yes |  | `false` |
| `dueDate` | a date written YYYY-MM-DD or empty | yes | empty when there is none | `"2027-01-15"` |
| `notes` | text | yes |  | `""` |
| `retired` | true or false |  | no longer relevant; kept on record | `false` |
| `reminderID` | text |  | written by the app when the to-do is linked to an Apple Reminder | `"example-reminder"` |
| `tickedInHub` | true or false |  | written by the app: ticked in Hub while its reminder repeated, so the reminder was not | `false` |
| `link` | object: [`TaskLink`](#tasklink) |  | a web page the to-do is done on |  |
| `liveCheck` | object: [`TaskLiveCheck`](#tasklivecheck) |  | a status page Hub reads by itself |  |

## TaskLink

A to-do's web page.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `title` | text, not empty | yes |  | `"Status page"` |
| `url` | an https address | yes | https only | `"https://example.com/page"` |
| `note` | text |  | what to paste into the page | `"ABC/123"` |

## TaskLiveCheck

A check of an outside office's status page. Only two Madhya Pradesh portals are known.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `kind` | one of "mpRCMSApplicationStatus", "mpBhulekhOwnerRecord" | yes | which page; another word is kept and never checked | `"mpBhulekhOwnerRecord"` |
| `reference` | text | yes | what the page is searched by: letters, digits, `-`, `/`, `.`, `_`, at most 64 | `"12_1"` |
| `lastResult` | object: [`TaskLiveCheckResult`](#tasklivecheckresult) |  | written by the app |  |
| `changedAt` | a date and time written like 2027-01-15T04:30:00Z |  | when the answer last changed; written by the app | `"2027-01-15T04:30:00Z"` |
| `landRecord` | object: [`LandRecordQuery`](#landrecordquery) | when `kind` is "mpBhulekhOwnerRecord" | what a land-record check looks up |  |

## TaskLiveCheckResult

One answer from a status page; written by the app.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `checkedAt` | a date and time written like 2027-01-15T04:30:00Z | yes |  | `"2027-01-15T04:30:00Z"` |
| `status` | text, at most 300 characters, not empty | yes | the portal's own words, at most 300 characters | `"InProcess"` |
| `stage` | text, at most 300 characters |  |  | `"Submitted"` |
| `caseNumber` | text, at most 300 characters |  |  | `"1/2027"` |
| `court` | text, at most 300 characters |  |  | `"Sample court"` |
| `filedOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `orderDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `patwariReport` | text, at most 300 characters |  |  | `"Received"` |
| `patwariReportDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `noticeServed` | text, at most 300 characters |  |  | `"Yes"` |
| `noticeDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `detailUnread` | true or false |  |  | `false` |
| `ownerListed` | true or false |  |  | `false` |
| `ownerShare` | text, at most 300 characters |  |  | `"12/1: 1/2"` |
| `ownerCount` | a whole number, from 0 to 100000 |  |  | `2` |
| `area` | text, at most 300 characters |  |  | `"0.01 ha"` |
| `landUse` | text, at most 300 characters |  |  | `"Residential"` |
| `recordDigest` | 16 characters, 0-9 and a-f |  | 16 lowercase hex characters | `"0123456789abcdef"` |

## LandRecordQuery

What a land-record check asks the portal.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `villageID` | a whole number, 1 or more | yes | the portal's own id of the village | `1` |
| `place` | text, at most 120 characters |  | shown only, at most 120 characters | `"Sample village, Sample tehsil"` |
| `surveys` | list of [`LandSurvey`](#landsurvey), 1 to 4 of them | yes | 1 to 4 survey numbers |  |
| `lookFor` | list; each is text, 1 to 6 of them | yes | 1 to 6 spellings of your name, 4 to 80 characters each | `["Sample Person"]` |

## LandSurvey

One survey number.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `surveyNo` | at most 14 of letters, digits, - / . _ | yes | at most 14 of letters, digits, `-`, `/`, `.`, `_` | `"12/1"` |
| `parcelID` | at most 64 of letters, digits, - _ . : |  | the portal's id for it, once known | `"P-1"` |

## SnagItem

One repair.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | made up by the app when absent | `"example-snag"` |
| `room` | text | yes |  | `"Kitchen"` |
| `issue` | text | yes |  | `"Tap drips"` |
| `agreedFix` | text | yes |  | `""` |
| `responsible` | text | yes |  | `""` |
| `dueDate` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `status` | one of "Open", "Builder agreed", "Repair claimed", "Reinspected & accepted" | yes |  | `"Open"` |
| `notes` | text | yes |  | `""` |
| `photoNames` | list; each is text | yes | written by the app | `["example.jpg"]` |

## FurnitureItem

One thing that comes with the house.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-furniture"` |
| `name` | text | yes |  | `"Wardrobe"` |
| `disposition` | text | yes | for example whether it stays | `"To confirm"` |
| `condition` | text | yes |  | `"Inspect"` |
| `agreedValue` | a number, 0 or more |  | rupees | `1000` |
| `confirmed` | true or false | yes |  | `false` |
| `notes` | text |  |  | `""` |

## PaymentMilestone

One payment on the purchase.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | made up by the app when absent | `"example-payment"` |
| `title` | text | yes |  | `"Booking amount"` |
| `date` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `grossAmount` | a number, 0 or more | yes | rupees, tax included | `100000` |
| `tdsWithheld` | a number, 0 or more | yes | tax deducted from it; never more than `grossAmount` | `1000` |
| `paid` | true or false | yes |  | `false` |
| `receipt` | text | yes |  | `""` |
| `note` | text | yes |  | `""` |

## MeetingPreparation

Notes for a meeting.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `referenceBrief` | list of [`MeetingReference`](#meetingreference) | yes |  |  |
| `lenderRouteNotes` | list of [`MeetingReference`](#meetingreference) | yes |  |  |
| `liquidityTokenGuidance` | list of [`MeetingReference`](#meetingreference) | yes |  |  |
| `agreementAnnexureDraft` | list of [`MeetingReference`](#meetingreference) | yes |  |  |
| `outcome` | text | yes |  | `""` |
| `nextAction` | text | yes |  | `""` |
| `recommendedSnags` | list of [`SnagItem`](#snagitem) | yes | added to `snags` when this section first reaches a saved plan |  |

## MeetingReference

One dated note.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique across the four lists | `"example-reference"` |
| `title` | text | yes |  | `"Sample note"` |
| `summary` | text | yes |  | `""` |
| `asOf` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `source` | text | yes |  | `""` |
| `url` | an https address or empty |  |  | `"https://example.com/page"` |

## DecisionWorkspace

Choices still open before paying.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `tokenOptions` | list of [`TokenOption`](#tokenoption) | yes |  |  |
| `protections` | list of [`DecisionProtection`](#decisionprotection) | yes |  |  |
| `scenarios` | list of [`PurchaseScenario`](#purchasescenario) | yes |  |  |
| `bankTerms` | list of [`BankDecisionTerms`](#bankdecisionterms) | yes |  |  |
| `meetingOutcome` | text | yes |  | `""` |
| `nextAction` | text | yes |  | `""` |

## TokenOption

One token amount the seller may ask for.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-token"` |
| `title` | text | yes |  | `"Booking token"` |
| `amount` | a number, 0 or more |  | rupees | `1000` |
| `refundable` | true or false |  |  | `true` |
| `refundTerms` | text | yes |  | `""` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |

## DecisionProtection

One protection to have in writing.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-protection"` |
| `kind` | one of "writtenPrice", "paymentRecipient", "refundClause", "titleReview", "loanFailureClause", "paymentSchedule", "inventory", "possessionTerms" | yes | each at most once; a row with another word is left out | `"writtenPrice"` |
| `confirmed` | true or false | yes |  | `false` |
| `evidence` | text | yes | where it is written | `""` |

## PurchaseScenario

One way the purchase could be funded.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-scenario"` |
| `title` | text | yes |  | `"With the bank's offer"` |
| `notes` | text | yes |  | `""` |
| `asOf` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `inputs` | object: [`PurchaseInputs`](#purchaseinputs) | yes |  |  |
| `funding` | list of [`ScenarioFunding`](#scenariofunding) | yes |  |  |

## ScenarioFunding

One source of money in a scenario.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-funding"` |
| `title` | text | yes |  | `"Savings"` |
| `amount` | a number, 0 or more |  | rupees | `1000` |
| `availability` | one of "available", "expected", "conditional", "marketValue" | yes | "expected" when absent | `"available"` |
| `availableOn` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `note` | text | yes |  | `""` |
| `purchaseUsable` | true or false | yes | whether it can pay for the house; true when absent | `true` |

## BankDecisionTerms

One bank's terms beside its offer.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-terms"` |
| `bankID` | text | yes | the `id` of one of `banks`; each bank at most once | `"example-bank"` |
| `processingFee` | a number, 0 or more |  | rupees | `1000` |
| `otherUpfrontFees` | a number, 0 or more |  | rupees | `1000` |
| `annualFees` | a number, 0 or more |  | rupees | `1000` |
| `offsetAvailable` | true or false |  |  | `true` |
| `confirmedOffsetRate` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `expectedAverageOffset` | a number, 0 or more |  | rupees | `1000` |
| `quoteStatus` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `quotedOn` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `conditions` | text | yes |  | `""` |

## FinanceWorkspace

The Finance area.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `bankCash` | a number, from -1000000000000 to 1000000000000 |  | rupees in all accounts on `asOf`; negative when overdrawn | `400000` |
| `cardDues` | a number, from 0 to 1000000000000 |  | rupees owed on cards | `5000` |
| `asOf` | a date written YYYY-MM-DD or empty | yes | the day `bankCash` was read | `"2027-01-15"` |
| `cardDuesAsOf` | a date written YYYY-MM-DD or empty |  | the day `cardDues` was read, when it is not `asOf` | `"2027-01-15"` |
| `balanceSource` | text |  | where the balance came from | `"Typed in from the bank app"` |
| `sourceNote` | text | yes |  | `""` |
| `cards` | list of [`FinanceCard`](#financecard) | yes | card balances; the Cards screen keeps its own list |  |
| `referenceSections` | list of [`FinanceReferenceSection`](#financereferencesection) |  | notes shown in Finance |  |
| `repayment` | object: [`RepaymentInputs`](#repaymentinputs) | yes | the loan payoff's own settings |  |
| `roadmap` | object: [`FinanceRoadmap`](#financeroadmap) |  | money in and out, month by month |  |
| `heldMoney` | list of [`HeldMoney`](#heldmoney) |  | money you keep for someone else |  |
| `taxYear` | object: [`TaxYearRecord`](#taxyearrecord) |  | what "Tax this year" is worked from |  |
| `accounts` | list of [`BankAccount`](#bankaccount) |  | each bank account's balance |  |
| `jobSwitch` | object: [`JobSwitchWorkspace`](#jobswitchworkspace) |  | the search for a new job |  |

## FinanceCard

One card's balance.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-card"` |
| `name` | text | yes |  | `"Sample card"` |
| `outstanding` | a number, 0 or more |  | rupees | `1000` |
| `dueDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `note` | text | yes |  | `""` |

## FinanceReferenceSection

One note.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-finance-note"` |
| `title` | text | yes |  | `"Notes"` |
| `body` | text | yes |  | `"Invented text"` |

## RepaymentInputs

Settings of the loan payoff. The app reads `debtFreeGoal`, `incrementAllocationPercent`, `jobSwitchMonth` and `addsInterestBeforeEMI`; the rest are kept for older plans.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `principal` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `annualRate` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `termMonths` | a whole number, from 1 to 1200 |  |  | `180` |
| `contractualEMI` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `firstPaymentDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `monthlyExtra` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `oneOffAmount` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `oneOffDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `baselineNetIncome` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `targetNetIncome` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `jobSwitchDelayMonths` | a whole number, from 0 to 1200 | yes |  | `0` |
| `incrementAllocationPercent` | a number, from 0 to 100 | yes | percent of a pay rise that goes to the loan; 100 when absent | `100` |
| `livingCosts` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `monthlySIPs` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `otherMonthlyObligations` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `isSanctioned` | true or false | yes |  | `false` |
| `debtFreeGoal` | a month written YYYY-MM |  | the month to be debt-free by | `"2035-03"` |
| `jobSwitchMonth` | a month written YYYY-MM |  | the month a new job is assumed to start paying | `"2027-06"` |
| `addsInterestBeforeEMI` | true or false |  | true when interest before the first EMI joins the loan | `false` |

## FinanceRoadmap

Money expected in and out.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `asOf` | text |  | YYYY-MM-DD, shown as written | `"2027-01-04"` |
| `title` | text |  |  | `"Money plan"` |
| `openingBalance` | object: [`RoadmapBalance`](#roadmapbalance) |  | Read from older plans only. old plans only: write `financeWorkspace.bankCash` and `asOf` instead |  |
| `reserveFloor` | a number, 0 or more |  | rupees the balance should not fall below | `100000` |
| `reserveNote` | text |  |  | `""` |
| `assumptions` | list of [`RoadmapAssumption`](#roadmapassumption) |  |  |  |
| `events` | list of [`RoadmapEvent`](#roadmapevent) |  |  |  |
| `deletedEventIDs` | list; each is text |  | written by the app: lines deleted here, so their reminders can be completed | `["example-deleted-line"]` |

## RoadmapBalance

The starting balance as plans saved it before `financeWorkspace.bankCash`.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `amount` | a number, from -1000000000000 to 1000000000000 | yes | rupees | `400000` |
| `asOf` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `source` | text |  |  | `""` |

## RoadmapAssumption

One thing the forecast takes as given.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-assumption"` |
| `text` | text | yes | the assumption | `"Salary arrives on the 1st"` |
| `status` | one of "confirmed", "toConfirm" | yes | "toConfirm" when absent | `"confirmed"` |
| `source` | text |  |  | `""` |
| `title` | text |  | a few words for the list | `""` |

## RoadmapEvent

One line of money in or out, or a dated thing to do.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | at most 80 of letters, digits, . _ - and not only dots | yes | letters, digits, `.`, `_`, `-`, at most 80 | `"example-event"` |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `time` | a time written HH:mm |  |  | `"09:30"` |
| `title` | text | yes |  | `"Salary"` |
| `kind` | one of "salary", "emi", "construction", "tax", "insurance", "investment", "bill", "transfer", "milestone", "deadline", "review", "prepayment", "other" |  | "other" when absent | `"salary"` |
| `direction` | one of "inflow", "outflow", "neutral" |  | "neutral" when absent, which moves no money; a prepayment with none is "outflow" | `"inflow"` |
| `amount` | a number, from 0 to 1000000000000 |  | rupees, never negative: `direction` says which way | `50000` |
| `status` | one of "planned", "toConfirm", "done", "skipped" |  | "toConfirm" when absent | `"planned"` |
| `source` | text |  |  | `""` |
| `note` | text |  |  | `""` |
| `remind` | true or false |  | whether to add a reminder | `false` |
| `action` | object: [`RoadmapAction`](#roadmapaction) |  | what you have to do; without it the event is only a money line |  |

A line may also name the to-dos it stands for, in `covers`: see [the profile guide](../template/profile/README.md#a-money-plan-line-that-stands-for-a-to-do).

## RoadmapAction

What to do for an event.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `why` | text |  | what it saves or protects | `""` |
| `steps` | list; each is text |  | how, in order | `["Example"]` |
| `link` | text |  | an https page or a hub:// screen; anything else stays text | `"https://example.com/pay"` |

## HeldMoney

Money of someone else's in one of your savings accounts.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-held"` |
| `person` | text, not empty | yes |  | `"A friend"` |
| `accountLabel` | text | yes |  | `"Sample Bank savings"` |
| `accountLast4` | four digits |  | last four digits | `"1234"` |
| `principal` | a number, more than 0 and at most 1000000000000 | yes | rupees they put in | `10000` |
| `heldFrom` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `taxRatePercent` | a number, from 0 to 100 | yes | your tax rate on interest, percent | `30` |
| `rateTables` | list of [`HeldMoneyRateTable`](#heldmoneyratetable) |  | the bank's interest slabs, earliest first |  |
| `payments` | list of [`HeldMoneyPayment`](#heldmoneypayment) |  | what you have given back |  |
| `statement` | object: [`HeldMoneyStatement`](#heldmoneystatement) |  | written by the app from a bank statement |  |
| `note` | text |  |  | `""` |
| `returnBy` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |

## HeldMoneyRateTable

The slabs from a day on.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `effectiveFrom` | a date written YYYY-MM-DD | yes | later than the table before it | `"2027-01-15"` |
| `slabs` | list of [`HeldMoneySlab`](#heldmoneyslab) | yes | lowest first; the last has no `upTo` |  |

## HeldMoneySlab

One slab.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `upTo` | a number, more than 0 |  | the top of the slab in rupees; leave it out on the last one | `100000` |
| `ratePercent` | a number, from 0 to 100 | yes | percent per year | `3` |

## HeldMoneyPayment

One amount given back.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-held-payment"` |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, more than 0 | yes | rupees | `1000` |
| `note` | text |  |  | `""` |

## HeldMoneyStatement

The part of a bank statement the sums need.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `importedOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `periodFrom` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `periodTo` | a date written YYYY-MM-DD | yes | not before `periodFrom` | `"2027-01-31"` |
| `accountLast4` | four digits |  |  | `"1234"` |
| `balances` | list of [`HeldMoneyBalance`](#heldmoneybalance) | yes | one per day, earliest first |  |
| `interestCredits` | list of [`HeldMoneyCredit`](#heldmoneycredit) | yes |  |  |

## HeldMoneyBalance

The closing balance on a day.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `balance` | a number | yes | rupees | `20000` |

## HeldMoneyCredit

One interest credit.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, 0 or more | yes | rupees | `50` |

## BankAccount

One bank account's balance.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-account"` |
| `bank` | text | yes |  | `"Sample Bank"` |
| `last4` | text |  |  | `"1234"` |
| `balance` | a number, from 0 to 1000000000000 | yes | rupees | `20000` |
| `asOf` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `fromStatement` | true or false | yes | false when typed by hand | `false` |

## TaxYearRecord

India's tax year 1 April to 31 March.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `year` | a tax year written like 2026-27 | yes | written "2026-27" | `"2026-27"` |
| `regime` | one of "new", "old" | yes | only "new" is estimated; "new" when absent | `"new"` |
| `salary` | object: [`TaxSalary`](#taxsalary) |  |  |  |
| `payslips` | list of [`TaxPayslip`](#taxpayslip) |  | one per month |  |
| `lines` | list of [`TaxIncomeLine`](#taxincomeline) |  | income other than salary |  |
| `payments` | list of [`TaxPayment`](#taxpayment) |  | tax paid outside payroll |  |
| `documents` | list of [`TaxDocumentRecord`](#taxdocumentrecord) |  | written by the app: the files read |  |
| `debitNotes` | list of [`TaxDebitNote`](#taxdebitnote) |  | written by the app: what a payment to the tax department was for |  |

## TaxSalary

What payroll says about the year.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `taxableIncome` | a number, from 0 to 1000000000000 | yes | rupees, after the standard deduction | `1000000` |
| `taxForYear` | a number, from 0 to 1000000000000 | yes | rupees payroll will deduct by March | `50000` |
| `taxCutToDate` | a number, from 0 to 1000000000000 | yes | rupees | `30000` |
| `asOfMonth` | a month written YYYY-MM | yes |  | `"2027-01"` |
| `source` | object: [`TaxSource`](#taxsource) | yes |  |  |

## TaxPayslip

One month's payslip.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `month` | a month written YYYY-MM | yes |  | `"2027-01"` |
| `netPay` | a number, from -1000000000000 to 1000000000000 | yes | rupees | `80000` |
| `incomeTax` | a number, from -1000000000000 to 1000000000000 | yes | rupees | `5000` |
| `source` | object: [`TaxSource`](#taxsource) | yes |  |  |

## TaxIncomeLine

One source of other income.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-income"` |
| `kind` | one of "savingsInterest", "depositInterest", "otherInterest", "dividend", "foreignDividend", "equityShortTerm", "equityLongTerm", "otherGains", "otherLongTerm", "other" | yes | "other" when absent | `"savingsInterest"` |
| `label` | text | yes |  | `"Sample Bank interest"` |
| `entries` | list of [`TaxDatedAmount`](#taxdatedamount) | yes |  |  |
| `through` | a date written YYYY-MM-DD |  | the day the source runs to | `"2027-01-15"` |
| `expectedMore` | a number, from -1000000000000 to 1000000000000 |  | rupees still expected this year | `100` |
| `source` | object: [`TaxSource`](#taxsource) | yes |  |  |
| `note` | text |  |  | `""` |

## TaxDatedAmount

One dated amount.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, from -1000000000000 to 1000000000000 | yes | rupees; negative for a loss | `100` |

## TaxPayment

One payment of tax.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-tax-payment"` |
| `kind` | one of "advanceTax", "selfAssessment", "taxDeductedElsewhere", "foreignTax" | yes | a row with another word is left out | `"advanceTax"` |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, from 0 to 1000000000000 | yes | rupees | `1000` |
| `source` | object: [`TaxSource`](#taxsource) | yes |  |  |
| `note` | text |  |  | `""` |

## TaxDocumentRecord

One file the figures were read from.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-tax-document"` |
| `kind` | one of "payrollStatement", "payslip", "annualInformationStatement", "bankStatement", "brokerGains", "consolidatedTaxReport" | yes | a row with another word is left out | `"payrollStatement"` |
| `title` | text | yes |  | `"Sample payslip"` |
| `periodTo` | text |  |  | `"2027-01-31"` |
| `importedOn` | text | yes |  | `"2027-02-01"` |

## TaxDebitNote

What one payment to the tax department was for.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, from -1000000000000 to 1000000000000 | yes | rupees | `1000` |
| `answer` | one of "advanceTax", "lastYearsReturn", "propertyPurchase", "somethingElse" | yes | "somethingElse" when absent | `"advanceTax"` |
| `byOwner` | true or false | yes | true when you chose the answer | `false` |
| `debit` | text |  | which bank debit it is about | `"example-debit"` |

## TaxSource

Where a tax figure came from.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `kind` | one of "manual", "document:payrollStatement", "document:payslip", "document:annualInformationStatement", "document:bankStatement", "document:brokerGains", "document:consolidatedTaxReport" | yes | "manual" when absent | `"manual"` |
| `importedOn` | text | yes | YYYY-MM-DD | `"2027-02-01"` |

## JobSwitchWorkspace

The search for a new job.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `profile` | object: [`JobSearchProfile`](#jobsearchprofile) |  |  |  |
| `current` | object: [`JobCurrentPackage`](#jobcurrentpackage) |  |  |  |
| `leads` | list of [`JobLead`](#joblead) |  |  |  |
| `updatedOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `lastSearch` | object: [`JobSearchRun`](#jobsearchrun) |  | written by the app |  |
| `removedLinks` | list; each is text |  | written by the app: postings deleted here, so a sync or search does not bring them back | `["https://example.com/jobs/9"]` |

## JobSearchProfile

What to look for. Pay is fixed cash, rupees a year.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `roles` | list; each is text |  |  | `["Sample role"]` |
| `skills` | list; each is text |  |  | `["Example"]` |
| `minFixedAnnual` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `targetFixedAnnual` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `remotePreferred` | true or false |  |  | `true` |
| `officeCities` | list; each is text |  | cities where an office job is acceptable | `["Sampletown"]` |
| `officeExtraAnnual` | a number, from 0 to 1000000000000 |  | what an office job must pay over a remote one | `1000` |
| `exclude` | list; each is text |  | companies or kinds of role to leave out | `["Example"]` |
| `notes` | text |  |  | `""` |

## JobCurrentPackage

What you are paid now and what leaving costs.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `fixedAnnual` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `bonusAnnual` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `monthlyInHand` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `joinedOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `noticeDays` | a whole number, 0 or more |  |  | `60` |
| `paybackAmount` | a number, from 0 to 1000000000000 |  | rupees | `1000` |
| `paybackUntil` | a date written YYYY-MM-DD |  | leaving on or before it means `paybackAmount` is owed | `"2027-01-15"` |
| `source` | text |  |  | `""` |

## JobLead

One opening.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-lead"` |
| `company` | text, not empty | yes |  | `"Sample Company"` |
| `role` | text, not empty | yes |  | `"Sample role"` |
| `payText` | text |  | as the listing wrote it | `""` |
| `workMode` | one of "remote", "hybrid", "office", "unknown" |  | "unknown" when absent | `"remote"` |
| `location` | text |  |  | `"Sampletown"` |
| `link` | an http or https address | yes | the listing, http or https | `"https://example.com/jobs/1"` |
| `source` | text |  |  | `""` |
| `foundOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `status` | one of "new", "shortlisted", "applied", "interviewing", "offer", "rejected", "skipped" |  | "new" when absent | `"new"` |
| `note` | text |  |  | `""` |
| `nextDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `fit` | object: [`JobFit`](#jobfit) |  | written by the app; dropped if any required key is missing |  |
| `ownFields` | list; each is text |  | written by the app: which of company, role and pay were changed here and a sync keeps | `["pay"]` |

## JobFit

How well an opening fits the résumé; written by the app.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `score` | a whole number, from 0 to 100 | yes | 0 to 100 | `70` |
| `level` | one of "strong", "good", "stretch", "weak" |  | worked out from `score`; ignored on reading | `"good"` |
| `basis` | one of "listing", "pasted", "title" | yes |  | `"listing"` |
| `matches` | list; each is text |  |  | `["Example"]` |
| `gaps` | list; each is text |  |  | `["Example"]` |
| `summary` | text |  |  | `""` |
| `ratedOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `resumeStamp` | text | yes | which résumé was rated | `"example"` |

## JobSearchRun

The last search; written by the app.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `at` | text | yes | ISO 8601 date and time | `"2027-01-15T04:30:00Z"` |
| `added` | a whole number, 0 or more | yes |  | `1` |
| `remarks` | list; each is text |  |  | `["Example"]` |

## LedgerState

What the phone keeps about the shared sheet. The app writes all of it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `changes` | object; any keys |  | lead id to the fields changed on the phone | `{"example-lead": ["status"]}` |
| `known` | list; each is text |  |  | `["Example"]` |
| `inbox` | list of [`LedgerInboxItem`](#ledgerinboxitem) |  |  |  |
| `decisions` | object; any keys |  | inbox id to "taken" or "declined" | `{"example-inbox": "taken"}` |
| `notices` | list of [`LedgerRowNotice`](#ledgerrownotice) |  |  |  |
| `sheetName` | text |  |  | `"Sample sheet"` |
| `sheetURL` | text |  |  | `"https://docs.google.com/spreadsheets/d/EXAMPLE"` |
| `lastSyncedAt` | text |  |  | `"2027-01-15T04:30:00Z"` |
| `shareAgenda` | true or false |  |  | `false` |
| `includeAmounts` | true or false |  |  | `false` |
| `agendaNeedsClearing` | true or false |  |  | `false` |
| `shareSnapshot` | true or false |  |  | `false` |
| `snapshotNeedsClearing` | true or false |  |  | `false` |

## LedgerInboxItem

One suggestion from the sheet.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-inbox"` |
| `kind` | text | yes | task, bill, date or note | `"task"` |
| `title` | text | yes |  | `"Call"` |
| `date` | text |  |  | `"2027-01-15"` |
| `dateText` | text |  |  | `""` |
| `amount` | text |  |  | `"100"` |
| `detail` | text |  |  | `""` |
| `link` | text |  |  | `"https://example.com"` |
| `addedBy` | text |  |  | `""` |

## LedgerRowNotice

A sheet row the phone could not use.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `tab` | one of "Leads", "Inbox" | yes |  | `"Leads"` |
| `row` | a whole number | yes | row number | `2` |
| `reason` | text | yes |  | `"no link"` |

## HealthWorkspace

The Health area: a plan of a number of days.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `cycleID` | text |  | written by the app | `"example-cycle"` |
| `startDate` | a date written YYYY-MM-DD or empty | yes | day 1; empty before the start | `"2027-01-15"` |
| `durationDays` | a whole number, from 1 to 3660 | yes | 100 when absent | `100` |
| `sourceTitle` | text | yes |  | `""` |
| `sourceDate` | text | yes |  | `"2027-01-01"` |
| `sourceNotes` | text | yes |  | `""` |
| `habits` | list of [`HealthHabit`](#healthhabit) | yes | the daily and weekly routine |  |
| `milestones` | list of [`HealthMilestone`](#healthmilestone) | yes |  |  |
| `logs` | list of [`HealthLog`](#healthlog) | yes | measurements saved by builds before 3.1 |  |
| `referenceSections` | list of [`HealthReferenceSection`](#healthreferencesection) | yes |  |  |
| `archivedCycles` | list of [`HealthCycleArchive`](#healthcyclearchive) | yes | earlier runs, written by the app |  |
| `removedCheckpointIDs` | list; each is text |  | checkpoints removed by hand, written by the app | `["example-checkpoint"]` |
| `retiredCycleIDs` | list; each is text |  | cycles taken back with Undo, written by the app | `["example-cycle"]` |

## HealthHabit

One routine block.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `habits` | `"example-habit"` |
| `title` | text | yes |  | `"Walk"` |
| `time` | a time written HH:mm or empty | yes | empty for no set time | `"06:30"` |
| `detail` | text | yes |  | `""` |
| `category` | text | yes | "Routine" when absent | `"Movement"` |
| `weekdays` | list; each is a whole number | yes | 1 is Sunday, 7 is Saturday; empty means every day | `[2, 4]` |
| `enabled` | true or false | yes | true when absent | `true` |
| `requiresClinicalConfirmation` | true or false | yes |  | `false` |
| `durationMinutes` | a whole number, from 5 to 600 |  | 5 to 600 | `30` |

## HealthMilestone

One dated step.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `milestones` | `"example-milestone"` |
| `title` | text | yes |  | `"Checkup"` |
| `dayOffset` | a whole number, from 0 to 36599 |  | 0 is day 1 | `6` |
| `fixedDate` | a date written YYYY-MM-DD or empty |  | a date that does not move with the start; wins over `dayOffset` | `"2027-01-15"` |
| `movedDate` | a date written YYYY-MM-DD or empty |  | written by the app: the day it was moved to in Reminders or Calendar; wins over `dayOffset` | `"2027-01-15"` |
| `time` | a time written HH:mm or empty | yes |  | `"09:30"` |
| `detail` | text | yes |  | `""` |
| `completed` | true or false | yes |  | `false` |
| `reminderID` | text |  | written by the app | `"example-reminder"` |
| `calendarEventID` | text |  | written by the app | `"example-calendar-event"` |
| `requiresClinicalConfirmation` | true or false | yes |  | `false` |

## HealthLog

One day's measurements.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `cycleID` | text |  |  | `"example-cycle"` |
| `id` | text, not empty | yes | unique within `logs` | `"example-log"` |
| `date` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `cycleStartDate` | a date written YYYY-MM-DD or empty | yes |  | `"2027-01-15"` |
| `weightKg` | a number, more than 0 |  | kg | `70` |
| `muscleKg` | a number, more than 0 |  | kg | `30` |
| `bodyFatPercent` | a number, from 0 to 100 |  | percent | `20` |
| `steps` | a whole number, 0 or more |  |  | `8000` |
| `sleepHours` | a number, from 0 to 24 |  | hours | `7` |
| `systolicBP` | a number, more than 0 |  | mmHg | `120` |
| `diastolicBP` | a number, more than 0 |  | mmHg | `80` |
| `completedHabitIDs` | list; each is text | yes |  | `["example-habit"]` |
| `note` | text | yes |  | `""` |

## HealthReferenceSection

One note.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within its list | `"example-health-note"` |
| `title` | text | yes |  | `"Food"` |
| `body` | text | yes |  | `"Invented text"` |

## HealthCycleArchive

One earlier run.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `cycleID` | text |  |  | `"example-cycle"` |
| `id` | text, not empty | yes | unique within `archivedCycles` | `"example-archive"` |
| `startDate` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `durationDays` | a whole number, from 1 to 3660 | yes |  | `100` |
| `milestones` | list of [`HealthMilestone`](#healthmilestone) | yes |  |  |

## PropertyReviewData

Your own review of the property. Shown as written.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `status` | text | yes |  | `"Review pending"` |
| `asOf` | text | yes |  | `"2027-01-15"` |
| `scope` | text | yes |  | `""` |
| `summary` | text | yes |  | `""` |
| `officialProjectName` | text | yes |  | `"Sample Project"` |
| `officialPromoter` | text | yes |  | `""` |
| `individualAuthorityStatus` | text | yes |  | `""` |
| `approvedPlotSqM` | a number |  |  | `92.9` |
| `marketedAreaSqFt` | a number |  |  | `1000` |
| `marketedAreaBasis` | text | yes |  | `""` |
| `measuredBuildingAreaSqFt` | a number |  |  | `900` |
| `measuredBuildingAreaBasis` | text | yes |  | `""` |
| `reportSections` | list of [`PropertyReviewSection`](#propertyreviewsection) | yes |  |  |
| `comparables` | list of [`PropertyComparable`](#propertycomparable) | yes |  |  |
| `valuationInputs` | object: [`PropertyValuationInputs`](#propertyvaluationinputs) | yes |  |  |

## PropertyReviewSection

One part of the review.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within its list | `"example-section"` |
| `title` | text | yes |  | `"Title"` |
| `body` | text | yes |  | `""` |
| `status` | text | yes |  | `"To verify"` |
| `sourceURLs` | list; each is text | yes |  | `["https://example.com/record"]` |

## PropertyComparable

Another property's price.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within its list | `"example-comparable"` |
| `title` | text | yes |  | `"Nearby house"` |
| `askingPrice` | a number |  | rupees | `5000000` |
| `soldPrice` | a number |  | rupees | `4800000` |
| `areaSqFt` | a number |  |  | `1000` |
| `areaBasis` | text | yes |  | `"Not confirmed"` |
| `sourceURL` | text | yes |  | `"https://example.com/listing"` |
| `checkedAt` | text | yes |  | `"2027-01-15"` |
| `caveats` | text | yes |  | `""` |

## PropertyValuationInputs

The figures of a cost estimate.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `landAreaSqFt` | a number |  |  | `1000` |
| `landRatePerSqFt` | a number |  |  | `2000` |
| `buildingAreaSqFt` | a number |  |  | `900` |
| `replacementRatePerSqFt` | a number |  |  | `1800` |
| `depreciationPercent` | a number |  |  | `5` |
| `furnitureResidual` | a number |  |  | `10000` |
| `sourceNote` | text | yes |  | `""` |
| `asOf` | text | yes |  | `"2027-01-15"` |

## HomeStatus

Where the purchase stands.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `asOf` | a date written YYYY-MM-DD | yes | the day this was true | `"2027-01-15"` |
| `headline` | text | yes | one line at the top of Home | `"Loan sanctioned, registration next"` |
| `phases` | list of [`HomePhase`](#homephase) | yes | the steps of the purchase, in order |  |
| `ownership` | list of [`HomeFact`](#homefact) | yes | facts about who owns what |  |
| `documents` | list of [`HomeDocument`](#homedocument) | yes |  |  |
| `loan` | object: [`HomeLoanStatus`](#homeloanstatus) |  |  |  |
| `construction` | object: [`HomeConstruction`](#homeconstruction) |  |  |  |
| `questions` | list of [`HomeQuestion`](#homequestion) | yes | things still to settle |  |

## HomePhase

One step.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `phases` | `"example-phase"` |
| `title` | text | yes |  | `"Loan sanction"` |
| `status` | one of "Done", "In progress", "Upcoming" | yes | "Upcoming" when absent | `"Done"` |
| `date` | a date written YYYY-MM-DD |  | when it finished, or is due | `"2027-01-15"` |
| `summary` | text | yes |  | `""` |

## HomeFact

One stated fact.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `ownership` | `"example-fact"` |
| `label` | text | yes |  | `"Owner"` |
| `value` | text | yes |  | `"You"` |
| `source` | text | yes |  | `"Sale deed"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |

## HomeDocument

One paper of the purchase.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `documents` | `"example-document"` |
| `title` | text | yes |  | `"Sale agreement"` |
| `kind` | one of "deed", "mortgage", "loan", "agreement", "report", "receipt", "other" | yes | "other" when absent | `"agreement"` |
| `reference` | text |  | its number | `"REF-1"` |
| `date` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `location` | text | yes | where you keep it | `"Filing cabinet"` |
| `status` | one of "Document verified", "Provider snapshot", "Reported", "Scenario", "Pending" | yes | how sure the figure is | `"Reported"` |
| `note` | text |  |  | `""` |
| `bundledFile` | a plain file name ending .pdf, .mp4, .mov or .m4v, at most 120 characters, with no folder and no leading dot |  | a copy in the profile's documents/ or media/ | `"Sample sale agreement.pdf"` |

## HomeLoanStatus

The home loan as sanctioned.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `lender` | text | yes |  | `"Sample Bank"` |
| `scheme` | text | yes |  | `"Home loan"` |
| `sanctionedOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `sanctionedAmount` | a number, 0 or more | yes | rupees | `3000000` |
| `annualRate` | a number, from 0 to 100 | yes | the sanction's rate, percent per year; later rates go in `rateChanges` | `9` |
| `rateBasis` | text | yes | how the rate is set | `"Floating"` |
| `tenureMonths` | a whole number, 1 or more | yes | months | `180` |
| `tenureWorkedOut` | true or false |  | written by the app | `false` |
| `moratoriumMonths` | a whole number, 0 or more | yes | months before the first EMI is due | `0` |
| `emi` | a number, 0 or more | yes | rupees a month | `30428` |
| `firstEMIDate` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `apr` | a number, from 0 to 100 |  | percent per year | `8.5` |
| `sanctionValidUntil` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `prepaymentNote` | text |  |  | `""` |
| `draws` | list of [`HomeDraw`](#homedraw) | yes | when the bank releases the loan |  |
| `drawRequirements` | list; each is text | yes | what the bank wants before each release | `["Example"]` |
| `account` | object: [`HomeLoanAccount`](#homeloanaccount) |  | the loan account statement's figures |  |
| `rateChanges` | list of [`HomeLoanRateChange`](#homeloanratechange) |  | earliest first |  |
| `rateCheckedOn` | a date written YYYY-MM-DD |  | when you last checked the rate | `"2027-01-15"` |
| `rateLink` | object: [`HomeLoanRateLink`](#homeloanratelink) |  | lets a hub server look the rate up |  |

## HomeDraw

One release of the loan.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `draws` | `"example-draw"` |
| `plannedDate` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, 0 or more | yes | rupees | `1000000` |
| `status` | one of "drawn", "planned", "unconfirmed" | yes | "planned" when absent | `"planned"` |
| `drawnOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `note` | text |  |  | `""` |

## HomeLoanAccount

The loan account on a statement's date.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `asOf` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `outstanding` | a number, 0 or more | yes | rupees | `1000000` |
| `source` | text |  |  | `""` |
| `interest` | list of [`HomeLoanInterestEntry`](#homeloaninterestentry) | yes |  |  |
| `payments` | list of [`HomeLoanPayment`](#homeloanpayment) |  |  |  |
| `accountLast4` | text |  |  | `"1234"` |
| `statementTo` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `charges` | a number, 0 or more |  | rupees | `0` |

## HomeLoanInterestEntry

One month's interest.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `interest` | `"example-interest"` |
| `appliedOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, 0 or more | yes | rupees | `5000` |
| `paidOn` | a date written YYYY-MM-DD |  | not before `appliedOn` | `"2027-01-20"` |
| `note` | text |  |  | `""` |

## HomeLoanPayment

One credit to the loan account.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `payments` | `"example-loan-payment"` |
| `paidOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `amount` | a number, 0 or more | yes | rupees | `5000` |
| `note` | text |  |  | `""` |
| `charges` | a number, 0 or more |  | rupees | `0` |

## HomeLoanRateChange

A new rate from a day on.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `rateChanges` | `"example-rate-change"` |
| `effectiveFrom` | a date written YYYY-MM-DD | yes | not before the sanction, later than the change before it | `"2027-04-01"` |
| `annualRate` | a number, from 0 to 100 | yes | percent per year | `8.75` |
| `note` | text |  |  | `""` |

## HomeLoanRateLink

How the rate follows India's repo rate.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `benchmark` | text, at most 60 characters, not empty | yes | the lender's name for it, at most 60 characters | `"Sample repo-linked rate"` |
| `spreadOverRepo` | a number, from -5 to 15 | yes | percentage points over the repo rate | `2.5` |
| `sources` | list; each is an https address, 1 to 4 of them, at most 300 characters | yes | 1 to 4 https pages, each at most 300 characters | `["https://example.com/rates"]` |

## HomeConstruction

The building agreement.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `builder` | text | yes |  | `"Sample Builders"` |
| `agreementDate` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `contractAmount` | a number, 0 or more | yes | rupees | `2000000` |
| `durationNote` | text | yes |  | `"12 months"` |
| `targetDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `signedByAllParties` | true or false | yes |  | `false` |
| `stages` | list of [`ConstructionStage`](#constructionstage) | yes |  |  |
| `paymentIDs` | list; each is text | yes | ids of `payments` | `["example-payment"]` |
| `lastProgress` | text |  |  | `""` |
| `lastProgressDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |

## ConstructionStage

One stage of payment.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `stages` | `"example-stage"` |
| `title` | text | yes |  | `"Plinth"` |
| `amount` | a number, 0 or more | yes | rupees | `500000` |
| `condition` | text | yes | what must be true before paying | `""` |
| `status` | one of "notStarted", "inProgress", "complete" | yes | "notStarted" when absent | `"notStarted"` |
| `note` | text |  |  | `""` |

## HomeQuestion

One thing to settle.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `questions` | `"example-question"` |
| `title` | text | yes |  | `"Ask about parking"` |
| `detail` | text | yes |  | `""` |
| `dueDate` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `resolved` | true or false | yes |  | `false` |
| `drawID` | text |  | the `id` of the draw it is about | `"example-draw"` |

## HubConnections

Which Apple lists and calendars the app uses. The app writes it. The last four are yours to set, but a phone that has a plan keeps its own: an imported file only adds to `calendarsLeftAlone`, and an update changes none of them or the two identifiers, except that it may clear `eventCalendarID` where the plan has no `eventCalendarName` and no pick

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `reminderListID` | text |  |  | `"example-list"` |
| `eventCalendarID` | text |  |  | `"example-calendar"` |
| `lastReminderSync` | text |  |  | `""` |
| `lastCalendarSync` | text |  |  | `""` |
| `syncNote` | text |  |  | `""` |
| `sync` | object: [`AppleSync`](#applesync) |  | written by the app: what keeps linked reminders and events in step |  |
| `calendarsLeftAlone` | list; each is text |  | names of calendars Hub never writes to, matched ignoring case and outer spaces; `[]` leaves none alone. Absent, as in a plan from an earlier Hub: `["Family"]` | `["Example shared"]` |
| `eventCalendarName` | text |  | the iCloud calendar new events go to; `""` for the calendar chosen in Connections, else the device's default. Absent, as in a plan from an earlier Hub: `"Calendar"` | `""` |
| `reminderListByName` | true or false |  | with no list chosen: true looks for one list with Master Plan in its name, then Hub Health; false uses the default list. Absent, as in a plan from an earlier Hub: true | `false` |
| `eventsFollowPick` | true or false |  | written by the app when a calendar is picked in Connections: new events follow the pick | `true` |

## AppleSync

Keeping linked reminders and events in step. The app writes it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `automatic` | true or false |  | false turns writing and taking in changes off; on when absent | `true` |
| `agreed` | true or false |  | the one-time yes to writing without a preview, given on this phone; no file or update sets it | `true` |
| `items` | object; each value is [`LinkedState`](#linkedstate) |  | one per linked reminder or event, keyed like "reminder/checkpoint/example-milestone" |  |

## LinkedState

What Hub and Apple's app last agreed on for one item. The app writes it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `link` | text |  | the identifier it was seen under | `"example-link"` |
| `base` | text |  | the sprint its date was counted from | `"example-cycle\|2027-01-01"` |
| `when` | text |  | the date, date and time, or time both last agreed on | `"2027-01-15 09:30"` |
| `done` | true or false |  |  | `true` |
| `title` | text |  |  | `"Checkup"` |
| `change` | object: [`LinkedChange`](#linkedchange) |  | the last date taken in from Apple's app |  |
| `retitle` | object: [`LinkedChange`](#linkedchange) |  | the last title taken in from Apple's app |  |
| `check` | text |  | why nothing is being changed | `""` |
| `removed` | a date written YYYY-MM-DD |  | the day it was found deleted | `"2027-01-15"` |
| `held` | text |  | the plan's values after an Undo, which Hub then does not write on its own | `""` |
| `at` | text |  | the instant it stood at when agreed, to tell a move from a change of time zone | `"2027-01-15T04:00:00Z"` |
| `place` | text |  | the identifier of the list or calendar it was last seen in | `"example-list"` |
| `was` | text |  | a money line's status while last open, for an untick to put back | `"planned"` |
| `tick` | object: [`LinkedChange`](#linkedchange) |  | a tick taken in from Reminders |  |
| `unsent` | text |  | why a date changed in Hub was not written by itself | `""` |
| `last` | object: [`LinkedWrite`](#linkedwrite) |  | what Hub's last write replaced, until a read shows something newer |  |
| `others` | a whole number, 0 or more |  | how many other items its list or calendar returned when it was last seen | `3` |

## LinkedWrite

What one reminder or event held before Hub wrote to it. The app writes it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `at` | text |  | the instant Hub wrote | `"2027-01-15T04:00:00Z"` |
| `when` | text |  | the date, date and time, or time it had | `"2027-01-14 09:30"` |
| `done` | true or false |  |  | `true` |
| `title` | text |  |  | `"Checkup"` |

## LinkedChange

A date, title or tick taken from Reminders or Calendar, and what the plan held before. The app writes it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `on` | a date written YYYY-MM-DD |  | the day it was taken in | `"2027-01-15"` |
| `from` | text |  | the value before | `"2027-01-15 09:30"` |
| `to` | text |  | the value taken in | `"2027-01-17 09:30"` |
| `previousDate` | a date written YYYY-MM-DD or empty |  | for Undo | `"2027-01-15"` |
| `previousTime` | a time written HH:mm or empty |  | for Undo | `"09:30"` |
| `seen` | true or false |  | true once the notice is dismissed | `true` |

## MoveInPlan

Shopping for the move.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `month` | a month written YYYY-MM | yes | the month of the move | `"2027-06"` |
| `city` | text |  |  | `"Sampletown"` |
| `refreshPrompt` | text |  | what you ask for when prices are refreshed | `"Look for mid-range options"` |
| `items` | list of [`MoveInItem`](#moveinitem) |  |  |  |
| `walkthrough` | object: [`HouseWalkthrough`](#housewalkthrough) |  | a phone video of the house |  |

## MoveInItem

One thing to buy.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `items` | `"example-item"` |
| `category` | text |  | your own word; items group by it | `"Fridge"` |
| `title` | text |  |  | `"Fridge"` |
| `status` | one of "toResearch", "shortlisted", "bought", "inHouse" |  | "toResearch" when absent | `"toResearch"` |
| `budgetINR` | a number, 0 or more |  | rupees | `30000` |
| `priceINR` | a number, 0 or more |  | what it costs, typed by hand; counts before a chosen option | `29000` |
| `chosenOptionID` | text |  | the `id` of one of `options` | `"example-option"` |
| `note` | text |  |  | `""` |
| `options` | list of [`MoveInOption`](#moveinoption) |  |  |  |
| `needs` | text, at most 500 characters |  | what it must fit, at most 500 characters | `"At most 70 cm wide"` |
| `research` | object: [`MoveInResearch`](#moveinresearch) |  | written by the app |  |
| `seenAt` | a whole number, 0 or more |  | seconds into the walkthrough | `0` |
| `houseNote` | text, at most 400 characters |  | what the walkthrough shows, at most 400 characters | `""` |

## MoveInOption

One place to buy it.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within the item | `"example-option"` |
| `name` | text |  |  | `"Sample model"` |
| `priceINR` | a number, 0 or more |  | rupees | `28000` |
| `seller` | text |  |  | `"Sample Store"` |
| `url` | an https address or empty |  | https | `"https://example.com/page"` |
| `saleNote` | text |  |  | `""` |
| `checkedOn` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `verified` | true or false |  | true only if the price was read on the seller's page | `false` |
| `source` | 1 to 40 letters or digits |  | written by the app: who found it | `"hub"` |

## MoveInResearch

How the research went; written by the app.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `state` | one of "pending", "researching", "suggested", "checked", "failed" |  | "pending" when absent | `"pending"` |
| `source` | 1 to 40 letters or digits |  |  | `"hub"` |
| `on` | a date written YYYY-MM-DD |  |  | `"2027-01-15"` |
| `note` | text, at most 500 characters |  |  | `""` |
| `failures` | a whole number, 0 or more |  |  | `0` |

## HouseWalkthrough

The video's chapters.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `file` | a plain file name ending .mp4, .mov or .m4v, at most 120 characters, with no folder and no leading dot | yes | the video in media/ | `"walkthrough.mp4"` |
| `recordedOn` | a date written YYYY-MM-DD | yes |  | `"2027-01-15"` |
| `note` | text, at most 600 characters |  | at most 600 characters | `""` |
| `rooms` | list of [`WalkthroughRoom`](#walkthroughroom), 0 to 40 of them |  | in the order of the video, at most 40 |  |

## WalkthroughRoom

One room.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `rooms` | `"example-room"` |
| `name` | text, at most 120 characters, not empty | yes | at most 120 characters | `"Kitchen"` |
| `startSeconds` | a whole number, 0 or more |  | not before the room above | `0` |
| `present` | list; each is text, 0 to 30 of them, at most 160 characters |  | seen in the room | `["Example"]` |
| `missing` | list; each is text, 0 to 30 of them, at most 160 characters |  | looked for and not seen | `["Example"]` |
| `itemIDs` | list; each is text, 0 to 30 of them, at most 160 characters |  | ids of `items` | `["example-item"]` |

## InsurancePlan

Insurance you hold or mean to buy. No policy number and no nominee is kept.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `covers` | list of [`InsuranceCover`](#insurancecover) |  |  |  |
| `quotes` | list of [`InsuranceQuote`](#insurancequote) |  | offers being compared |  |
| `advisorCall` | object: [`AdvisorCall`](#advisorcall) |  | a call with an advisor |  |

## InsuranceCover

One cover.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `covers` | `"example-cover"` |
| `kind` | one of "health", "term", "accident", "other" |  | "other" when absent; `term` is listed under Home | `"health"` |
| `holder` | text |  | whose it is, in your words | `"Self"` |
| `status` | one of "toBuy", "applied", "active" |  | "toBuy" when absent | `"toBuy"` |
| `insurer` | text |  |  | `"Example Insurer"` |
| `planName` | text |  |  | `"Sample plan"` |
| `coverAmount` | a number, from 0 to 1000000000000 |  | rupees | `1000000` |
| `yearlyPremium` | a number, from 0 to 1000000000000 |  | rupees | `12000` |
| `dueDate` | a date written YYYY-MM-DD or empty |  | the day to buy it by, or once `active` its renewal day | `"2027-01-15"` |
| `policyNote` | text |  |  | `""` |
| `assignedTo` | text |  | the lender it is assigned to, or is to be | `"Example Bank"` |
| `assignmentStatus` | one of "none", "planned", "done" |  | "none" when absent | `"none"` |

## InsuranceQuote

One offer for a cover. Leave out what the offer does not say.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | unique within `quotes` | `"example-quote"` |
| `coverID` | text |  | the `id` of one of `covers`; a quote without one is refused | `"example-cover"` |
| `insurer` | text |  |  | `"Example Insurer"` |
| `planName` | text |  |  | `"Sample plan"` |
| `coverAmount` | a number, from 0 to 1000000000000 |  | rupees | `1000000` |
| `yearlyPremium` | a number, from 0 to 1000000000000 |  | rupees | `12000` |
| `roomRentLimit` | text |  | health: the policy's words, or "No limit" | `"No limit"` |
| `copayPercent` | a number, from 0 to 100 |  | health: your share of each claim | `0` |
| `existingIllnessWaitMonths` | a whole number, from 0 to 1200 |  | health | `36` |
| `restoration` | one of "yes", "no", "unknown" |  | health: is the cover restored after a claim | `"unknown"` |
| `noClaimBonus` | text |  | health | `""` |
| `hospitalsNearby` | text |  | health | `""` |
| `claimRatioPercent` | a number, from 0 to 100 |  | claim settlement ratio | `98` |
| `claimRatioYear` | text |  | the year the ratio is for | `"2025-26"` |
| `coverUntilAge` | a whole number, from 0 to 150 |  | term | `60` |
| `disabilityWaiver` | one of "yes", "no", "unknown" |  | term: premium waived on disability | `"unknown"` |
| `criticalIllnessRider` | one of "yes", "no", "unknown" |  | term | `"unknown"` |
| `source` | text |  | where the figures came from | `"The insurer's brochure"` |
| `asOf` | a date written YYYY-MM-DD or empty |  | the day of the figures | `"2027-01-15"` |
| `note` | text |  |  | `""` |
| `chosen` | true or false |  | the one you picked; at most one for a cover | `false` |

## AdvisorCall

A call noted so it shows as a to-do until done.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `who` | text |  |  | `"An advisor"` |
| `date` | a date written YYYY-MM-DD or empty |  |  | `"2027-01-15"` |
| `time` | a time written HH:mm or empty |  |  | `"09:30"` |
| `note` | text |  |  | `""` |
| `done` | true or false |  |  | `false` |

## PlanPatchGroup

One update group (also the whole of a plan/updates/ file).

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | a phone applies an id once | `"example-update"` |
| `summary` | text | yes | shown before applying | `"Example"` |
| `ops` | list of [`PlanPatchOp`](#planpatchop) | yes | every `test` must match, or nothing changes |  |

## PlanPatchOp

One operation, as in JSON Patch (RFC 6902).

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `op` | one of "test", "replace", "add", "remove" | yes |  | `"test"` |
| `path` | text | yes | where in the plan, such as `/tasks/0/title`; `-` appends to a list | `"/homeStatus/headline"` |
| `value` | any JSON value |  | needed by every operation but `remove` | `"Registration is booked"` |

## AppliedPatch

A group this phone has decided; written by the app.

| Field | Takes | Needed | What it is | Example |
| --- | --- | --- | --- | --- |
| `id` | text, not empty | yes | yours to choose; keep it the same once a phone has the plan | `"example-applied"` |
| `result` | one of "applied", "skipped" | yes | "skipped" when absent | `"applied"` |
| `date` | text | yes |  | `"2027-02-01"` |
