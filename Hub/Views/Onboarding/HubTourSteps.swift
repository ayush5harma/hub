import Foundation
import HubCore

/// The elements a tour step can ring. Each is placed with `.hubTourAnchor(_:)` on the view itself;
/// HubTourStepsTests checks that every step names one of these.
enum HubTourAnchorID {
    static let homeHero = "home.hero"
    static let homeHowThisWorks = "home.howThisWorks"
    static let financeCash = "finance.cash"
    static let financeHowThisWorks = "finance.howThisWorks"
    static let healthHero = "health.hero"
    static let healthToday = "health.today"
    static let healthHowThisWorks = "health.howThisWorks"
    static let todayHeadline = "today.headline"
    static let searchAddPaper = "search.addPaper"

    static let placed: Set<String> = [homeHero, homeHowThisWorks, financeCash, financeHowThisWorks,
                                      healthHero, healthToday, healthHowThisWorks, todayHeadline, searchAddPaper]

    /// The "How this works" row of an area page.
    static func howThisWorks(_ area: HubTheme.Area) -> String {
        switch area {
        case .home: homeHowThisWorks
        case .finance: financeHowThisWorks
        case .health: healthHowThisWorks
        }
    }
}

/// The tour's words (it runs on the reader's own plan and never
/// changes it). Plain sentences, at most two a step, and no figure, name or date from anyone's
/// plan: the pages behind the callout show those. Each step names the Guide topic that says more,
/// so the Guide and the tour share one description instead of keeping two.
enum HubTourSteps {
    static let all: [HubTourStep] = basics + home + finance + health

    static let basics: [HubTourStep] = [
        HubTourStep(id: "basics.tabs", part: .basics, title: "Today and your three areas",
                    text: "Today gathers what needs doing from every area. Home, Finance and Health each have a tab of their own.",
                    symbol: "checklist", place: .today, guideTopic: "tabs"),
        HubTourStep(id: "basics.todo", part: .basics, title: "What to do",
                    text: "Overdue comes first, then what is due soon. Tap a circle to mark it done, or the row to open it.",
                    symbol: "checkmark.circle", place: .today, anchor: HubTourAnchorID.todayHeadline, guideTopic: "today"),
        HubTourStep(id: "basics.search", part: .basics, title: "Search and Add a paper",
                    text: "Search finds any page, to-do or card. Add a paper takes a statement or a tax paper and says where it lands.",
                    symbol: "magnifyingglass", place: .search, anchor: HubTourAnchorID.searchAddPaper, guideTopic: "add-a-paper"),
        HubTourStep(id: "basics.askHub", part: .basics, title: "Ask Hub",
                    text: "The speech bubbles at the top right answer questions about the page you are on. Nothing changes until you tap Apply, and Skip leaves everything as it was.",
                    symbol: "bubble.left.and.text.bubble.right", place: .today, guideTopic: "ask-hub-apply"),
        HubTourStep(id: "basics.siri", part: .basics, title: "Siri",
                    text: "Say “Ask Hub”, “Open Finance in Hub” or “Mark a to-do done in Hub”. Each phrase is also an action in Shortcuts.",
                    symbol: "mic.fill", place: .today, guideTopic: "siri"),
        HubTourStep(id: "basics.settings", part: .basics, title: "Settings and privacy",
                    text: "The avatar opens Settings: Hub connection, what is sent to your hub, and this tour again under Help. Your plan stays on this \(HubDevice.name).",
                    symbol: "person.crop.circle.fill", place: .today, guideTopic: "privacy"),
    ]

    static let home: [HubTourStep] = [
        HubTourStep(id: "home.status", part: .home, title: "House status",
                    text: "The track shows each phase from purchase to repayment and which one is current. Tap it for key dates and open questions.",
                    symbol: "house.fill", place: .area(.home), anchor: HubTourAnchorID.homeHero, guideTopic: "home-overview"),
        HubTourStep(id: "home.todos", part: .home, title: "To-dos and Reminders",
                    text: "Tap a circle to tick a to-do done, or the row to change its date. A to-do linked to Reminders moves its reminder with it.",
                    symbol: "checklist", place: .category(.todos), guideTopic: "category-todos"),
        HubTourStep(id: "home.documents", part: .home, title: "Ownership & documents",
                    text: "Each paper shows its status and where the original is kept. One marked In Hub opens here.",
                    symbol: "doc.text.fill", place: .category(.ownership), guideTopic: "category-ownership"),
        HubTourStep(id: "home.moveIn", part: .home, title: "Move-in shopping",
                    text: "Tap Add item and Hub researches it at once. New prices and options wait until you approve them.",
                    symbol: "cart.fill", place: .category(.moveIn), guideTopic: "move-in-add"),
        HubTourStep(id: "home.again", part: .home, title: "See this again",
                    text: "How this works, at the end of the Home page, plays these steps again. Settings has every part under Help.",
                    symbol: "arrow.counterclockwise", place: .area(.home), anchor: HubTourAnchorID.homeHowThisWorks,
                    guideTopic: "tour"),
    ]

    static let finance: [HubTourStep] = [
        HubTourStep(id: "finance.overview", part: .finance, title: "Lowest balance ahead",
                    text: "The lowest your cash gets in the months ahead, from your money roadmap, and whether that is above the floor you keep. A figure Hub does not have reads Not set, never zero.",
                    symbol: "indianrupeesign.circle.fill", place: .area(.finance), anchor: HubTourAnchorID.financeCash,
                    guideTopic: "finance-overview"),
        HubTourStep(id: "finance.loan", part: .finance, title: "Home loan and the debt-free goal",
                    text: "The top says when the loan is paid off on your plan. Tap the goal line to set the debt-free month.",
                    symbol: "chart.line.downtrend.xyaxis", place: .category(.homeLoan), guideTopic: "category-home-loan"),
        HubTourStep(id: "finance.interest", part: .finance, title: "Interest each month",
                    text: "Loan & draws logs each month's interest under Loan account. Marking a month paid records the payment; it does not make one.",
                    symbol: "building.columns.fill", place: .category(.loanDraws), guideTopic: "category-loan-draws"),
        HubTourStep(id: "finance.loanRate", part: .finance, title: "Loan rate",
                    text: "Loan at a glance shows the rate in force. Tap it once a month to record No change or the lender's new rate.",
                    symbol: "percent", place: .category(.loanDraws), guideTopic: "category-loan-draws"),
        HubTourStep(id: "finance.cards", part: .finance, title: "Cards & rewards",
                    text: "Cards are listed soonest due first. Import statement reads a PDF on this \(HubDevice.name) and sends your hub only the text, with card and account numbers, PAN and e-mail addresses masked.",
                    symbol: "creditcard.fill", place: .category(.cards), guideTopic: "statement-import"),
        HubTourStep(id: "finance.roadmap", part: .finance, title: "Money roadmap",
                    text: "To do lists what you have to do, each with why and how. Cash flow shows the balance ahead.",
                    symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", place: .category(.roadmap),
                    guideTopic: "category-roadmap"),
        HubTourStep(id: "finance.again", part: .finance, title: "See this again",
                    text: "How this works, at the end of the Finance page, plays these steps again. Settings has every part under Help.",
                    symbol: "arrow.counterclockwise", place: .area(.finance), anchor: HubTourAnchorID.financeHowThisWorks,
                    guideTopic: "tour"),
    ]

    static let health: [HubTourStep] = [
        HubTourStep(id: "health.sprint", part: .health, title: "The sprint clock",
                    text: "The top card shows the sprint day and the days left. Tap it for the checkpoints.",
                    symbol: "figure.walk", place: .area(.health), anchor: HubTourAnchorID.healthHero, guideTopic: "health-overview"),
        HubTourStep(id: "health.week", part: .health, title: "The week plan in Calendar",
                    text: "Today lists the next blocks of your week plan, the same ones Calendar shows. Show All opens the whole day.",
                    symbol: "calendar", place: .area(.health), anchor: HubTourAnchorID.healthToday, guideTopic: "category-today"),
        HubTourStep(id: "health.checkpoints", part: .health, title: "Checkpoints and Reminders",
                    text: "Tick a checkpoint when it is done. Checkpoints linked to Reminders alert you there.",
                    symbol: "flag.checkered", place: .category(.checkpoints), guideTopic: "category-checkpoints"),
        HubTourStep(id: "health.apps", part: .health, title: "What lives in Apple's apps",
                    text: "Weight, sleep and steps live in Health and Fitness, and meals in your nutrition app. Plan & apps opens each one.",
                    symbol: "heart.text.square.fill", place: .category(.planApps), guideTopic: "health-apple-apps"),
        HubTourStep(id: "health.again", part: .health, title: "See this again",
                    text: "How this works, at the end of the Health page, plays these steps again. Settings has every part under Help.",
                    symbol: "arrow.counterclockwise", place: .area(.health), anchor: HubTourAnchorID.healthHowThisWorks,
                    guideTopic: "tour"),
    ]
}
