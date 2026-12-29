import SwiftUI
import HubCore

/// The words of "How to use Hub" and of every page's "How to use this page", kept in one file so
/// the Guide and the pages can never describe the same screen two ways. Plain, short sentences;
/// no figure, name, place or date from anyone's plan: a page's own cards show those.
enum HubPageHelp {
    static let heading = "How to use this page"

    /// The help in each area overview's About.
    static func lines(for area: HubTheme.Area) -> [String] {
        switch area {
        case .home:
            ["The top card shows which step of the house is under way, the days to possession and the track of every step.",
             "To do lists what is past its day and the next step. Tap a circle to tick one, or the row to open it.",
             "Under Loan and construction, tap a card to open its page. Coming up lists dated house items, and the rows below open each part.",
             "Tap Ask Hub, the speech bubbles at the top right, to ask about the house."]
        case .finance:
            ["The top card shows what is in the bank and the lowest it gets ahead.",
             "Do next lists what is overdue or due today, then the next actions. Tap the circle to mark one done; Undo takes it back.",
             "Your money opens each part. Ask or update, top right, asks Hub, records a balance or takes a paper."]
        case .health:
            ["The top card shows the sprint day and how many days are left. Tap it for checkpoints.",
             "Today lists the next blocks from your week plan, the ones Calendar shows. Show All opens the whole day.",
             "Tracked in your apps opens Health, Fitness or Fitia for weight, sleep, steps, workouts, food and medicines.",
             "Tap Ask Hub, the speech bubbles at the top right, to ask about the sprint."]
        }
    }

    /// The help in each category page's About.
    static func lines(for category: HubCategory) -> [String] {
        switch category {
        case .status:
            ["Phases shows each step from purchase to repayment and which one is current. Key dates lists the dates that matter.",
             "Open questions lists what is still to settle. Tap Add to write one, a question to edit or delete it, and its circle once it is answered; Resolved shows the answered ones."]
        case .ownership:
            ["Ownership lists the property facts. Documents lists each paper with its status and where the original is kept.",
             "A document marked In Hub opens here: a PDF to read or a video to play. One marked Not in Hub is only listed, with where its original is kept.",
             "Mutation lists the to-dos checked on government portals, each Done or In progress. Tap one to see the last answer or check now.",
             "Status says what a fact rests on: Document verified, Reported or Pending."]
        case .loanDraws:
            ["Draws lists each release of the loan: drawn, planned or not confirmed. Drawn adds up only the draws you marked drawn.",
             "Tap Mark as Drawn once the bank's message or statement shows the release, and pick the day. Tap Edit to change a draw's status or day.",
             "Log each month's interest under Loan account: tap Add a month's interest when the statement shows it, and tap a month to mark it paid. Or tap Upload statement there: Hub reads the bank's .xlsx loan statement on this \(HubDevice.phone) and shows what it changes before you save.",
             "Monthly interest shows the bank's schedule figure first and Hub's estimate on the drawn amount under it. Bank's repayment schedule opens the bank's table month by month, and Payoff opens Home loan in Finance. Once a month tap Check the rate under Loan rate: a connected Hub looks it up, and Update rate records a change; Enter it yourself does it by hand. When a check is due, Today lists it under To do."]
        case .construction:
            ["Stages lists each construction stage with its amount, condition and status. Paid adds up payments marked paid.",
             "Tap a stage's status to change it as the site moves on. Tap a payment to edit it.",
             "Planned payments are drawn lighter and are not added to Paid."]
        case .todos:
            ["Open to-dos are listed by due date. Tap the circle to tick one done; open one to change its title, day or notes, or to delete it.",
             "Done to-dos are folded away. Tap Show done to-dos to see them again.",
             "A to-do with a website shows it under Website: a button opens the page, and Copy copies its note for the page's search box.",
             "A tick is your own record that something is done, not proof by itself."]
        case .handover:
            ["Handover holds the possession to-dos, repairs and furniture.",
             "Tap Add under Repairs to record one, with photos kept on this device. A repair stays open until you mark it reinspected and accepted.",
             "Tap a furniture item to set its condition or mark it confirmed with the seller. Touch and hold a repair or an item to delete it."]
        case .moveIn:
            ["Move-in shopping lists what to buy for the possession month, grouped by category, with the budget against what you chose.",
             "Tap Add item to add one. Hub researches it as soon as you save, and a line under the item says how far the research has got.",
             "Tap an item's circle to mark it bought. Tap the item for its options, the seller's page and Research Again.",
             "Refresh prices asks your hub to check sellers' prices for the whole list. Each change waits for your approval; without a hub, copy the prompt instead."]
        case .history:
            ["Purchase record is what was agreed and paid for the house: price, payments and tax withheld, the property and your notes. Nothing on it can be edited.",
             "Sources and documents opens the papers behind the figures. Before you bought keeps the banks, offers and meeting papers weighed at the time.",
             "Open it from Ownership & documents, or search for it."]
        case .roadmap:
            ["To do lists the actions. Tap the circle to tick one, or tap it for why it matters and how to do it.",
             "Cash flow shows the balance ahead month by month. Tap an item there to Mark done, Skip, or move it Back to planned.",
             "Add alerts to Reminders shows a preview first. Nothing is written to Reminders until you apply it."]
        case .homeLoan:
            ["The top shows the month the loan is paid off on your plan; tap the goal line to set or turn off the debt-free goal.",
             "Prepayments are items on your money roadmap. Add one here, and tick it when it is paid.",
             "Ways to pay it off compares your plan with the EMI alone, a job switch and any extra you try. Update, top right, reads a new loan statement."]
        case .cards:
            ["Cards are listed soonest due first. Open one for its payment date and amount.",
             "Import statement reads a card PDF on this \(HubDevice.phone), masks card numbers, PAN, e-mail addresses, long runs of digits and the words you list, and sends only that text to your hub. Check the rows before you save.",
             "Which card suggests the best card for each kind of spend. Card rules checks the issuers' published terms; nothing changes until you approve.",
             "Dates to Reminders previews due-date reminders before writing them."]
        case .holdings:
            ["Holdings are grouped by how soon each can become cash. A value is what its source said on its date, not what a sale would pay.",
             "Tap a holding to change its value or date, say which group it is in, or note what it is for.",
             "Update at the top right, then Type values or import files, adds a holding. Selling estimate appears when purchases are on record."]
        case .tax:
            ["Tax shows what is left to pay or due back for the tax year, and when to pay it.",
             "Every figure has its source and date. Add your tax papers to update them; nothing is saved until you apply it."]
        case .heldMoney:
            ["Held for others lists money of other people that sits in your accounts, and what you owe each of them today.",
             "Add a payment when you pay some back, or upload a bank statement to keep the record up to date."]
        case .jobSwitch:
            ["Job switch keeps your current pay, the roles you are chasing and where each one stands.",
             "Add a role by typing it, or paste a listing or search for jobs; then update it as you apply and interview.",
             "Your résumé is at the top: share it, or have your hub update it. Nothing is kept until you say.",
             "Tap the button that sends your résumé to see how well each open job fits, and why."]
        case .today:
            ["Today lists the day's blocks by time: training, walks, care sessions and the weigh-in.",
             "Your Watch and Apple's apps record what you did, so there is nothing to tick here.",
             "Clinical items carry a reminder to confirm them with your clinician."]
        case .termCover:
            ["Term cover lists life cover that could clear the home loan, whether it is assigned to the lender, and whether its amount covers the loan.",
             "Open Compare quotes to set offers side by side. Hub marks the lowest premium and the largest cover, and gives no score."]
        case .healthCover:
            ["Health cover lists health and accident covers. Compare quotes sets offers side by side and says what each one leaves out.",
             "Note a call with an advisor to see it with your to-dos until it is done. A renewal shows within 30 days of its date."]
        case .checkpoints:
            ["Checkpoints lists the sprint's milestones by group. Tick one when it is done.",
             "Tap Sprint start to begin a new cycle or to fix a mistyped date. Earlier cycles keeps what each one had ticked."]
        case .planApps:
            ["Open buttons go to Fitness, Health, your nutrition app and Reminders, when they are installed.",
             "Plan holds your notes on meals, training and care. Add a note there, or open one and tap Edit to change or delete it.",
             "Reminders & calendars opens Connections, where Hub previews what it makes or removes before it writes; linked items can also stay in step by themselves once you say yes."]
        }
    }
}

/// One screen of the Guide.
enum HubGuideChapter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case gettingAround = "getting-around", askHub = "ask-hub", home, finance, health, iphoneApps = "iphone-apps", privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingAround: "Getting around"
        case .askHub: "Ask Hub and Siri"
        case .home: "Home"
        case .finance: "Finance"
        case .health: "Health"
        case .iphoneApps: "Hub and your \(HubDevice.name)'s apps"
        case .privacy: "Your hub and privacy"
        }
    }

    var subtitle: String {
        switch self {
        case .gettingAround: "Today, the tabs, search, adding papers and Settings"
        case .askHub: "Asking, changes you apply, who answers, Siri and Shortcuts"
        case .home: "The overview, the house pages and move-in shopping"
        case .finance: "Roadmap, loan, cards, investments, tax and more"
        case .health: "Sprint, today's blocks, checkpoints and linked apps"
        case .iphoneApps: "Calendar, Reminders, Health, Notes and updates"
        case .privacy: "Hub connection and what is sent"
        }
    }

    var symbol: String {
        switch self {
        case .gettingAround: "map.fill"
        case .askHub: "bubble.left.and.text.bubble.right"
        case .home: HubTheme.Area.home.filledSymbol
        case .finance: HubTheme.Area.finance.filledSymbol
        case .health: HubTheme.Area.health.filledSymbol
        case .iphoneApps: HubDevice.symbol
        case .privacy: "lock.fill"
        }
    }

    var area: HubTheme.Area? {
        switch self {
        case .home: .home
        case .finance: .finance
        case .health: .health
        case .gettingAround, .askHub, .iphoneApps, .privacy: nil
        }
    }

    var topics: [HubGuideTopic] { HubGuide.topics.filter { $0.chapter == self } }
}

/// One titled part of a Guide chapter, with a link to the page it describes when there is one.
struct HubGuideTopic: Identifiable, Hashable, Sendable {
    let id: String
    let chapter: HubGuideChapter
    let title: String
    let symbol: String
    let lines: [String]
    let keywords: [String]
    let opens: HubRoute?

    /// Title and keywords only: matching the chapter name or "help" would list a whole chapter
    /// for one word ("home"), burying the categories and tools above it.
    func matches(_ query: String) -> Bool {
        HubSearch.matches(query, in: [title] + keywords)
    }
}

enum HubGuide {
    static let title = "How to use Hub"

    /// Words that find the Guide itself in search.
    static let keywords = ["guide", "help", "how to", "tutorial", "learn", "tips", "what's new", "whats new", "new in \(HubWhatsNew.shown)"]

    static func matches(_ query: String) -> Bool { HubSearch.matches(query, in: [title] + keywords) }

    static func topic(_ id: String) -> HubGuideTopic? { topics.first { $0.id == id } }

    static let topics: [HubGuideTopic] = gettingAround + askHub + areaTopics(.home) + homeExtras + areaTopics(.finance)
        + areaTopics(.health) + healthExtras + financeExtras + changes + iphoneApps + privacy

    private static func topic(_ id: String, _ chapter: HubGuideChapter, _ title: String, symbol: String,
                              keywords: [String] = [], opens: HubRoute? = nil, _ lines: [String]) -> HubGuideTopic {
        HubGuideTopic(id: id, chapter: chapter, title: title, symbol: symbol, lines: lines, keywords: keywords, opens: opens)
    }

    private static let gettingAround: [HubGuideTopic] = [
        topic("today", .gettingAround, "Today", symbol: "checklist", keywords: ["tab", "home screen", "start", "to-do", "overdue", "tick"],
              ["Today is the first tab. To do lists what is overdue, then what is due today and in the next week, from every area.",
               "Tap a circle to mark something done; Undo appears under the list. A draw asks for the day it was released. Tap a row to open it.",
               "Show all, beside To do, opens the whole list, grouped by area. Under Your areas, each row says how that area stands and opens its tab.",
               "Rows your assistants suggest wait under From your assistants until you accept or decline them."]),
        topic("tabs", .gettingAround, "The tabs", symbol: "rectangle.split.3x1", keywords: ["tab", "areas", "pages", "home", "finance", "health"],
              ["Home, Finance and Health each open their own overview, with every page of that area listed on it.",
               "Search is the round button beside the tabs."]),
        topic("search", .gettingAround, "Search", symbol: "magnifyingglass", keywords: ["find", "search"],
              ["Search finds pages, to-dos, money plan rows, cards, holdings and Guide topics, and says which area each is in.",
               "Type a page's name or a word you would use for it, such as EMI, statement or tax."]),
        topic("add-a-paper", .gettingAround, "Add a paper", symbol: "doc.badge.plus",
              keywords: ["upload", "import", "statement", "payslip", "tax", "loan", "bank", "pdf", "excel"],
              ["Add a paper is on Search, in the Update menu on Home and Health, and under Ask or update on Finance.",
               "It lists the papers Hub reads, what each file is and where its figures land. Nothing is saved until you confirm."]),
        topic("ipad", .gettingAround, "On iPad", symbol: "ipad.landscape",
              keywords: ["ipad", "landscape", "sidebar", "columns", "tablet"],
              ["On iPad, iPadOS can show the tabs as a bar or as a sidebar.",
               "Pages sit in one reading column, and in two when the page is wide enough. In a wide to-do list, the one you tap shows beside the list.",
               "Each iPad keeps its own copy of your plan."]),
        topic("colours", .gettingAround, "Colours", symbol: "paintpalette.fill", keywords: ["colour", "color", "category", "tint"],
              ["Each category has its own colour on its page and in search.",
               "Home is teal, Finance indigo and Health pink; each area's main category keeps that colour. Red marks what is overdue."]),
        topic("tour", .gettingAround, "The tour", symbol: "play.circle.fill",
              keywords: ["tour", "onboarding", "walkthrough", "how this works", "learn", "replay", "take the tour"],
              ["The tour walks through Hub on your own plan: Hub basics, then Home, Finance and Health. It only moves between pages and never changes anything.",
               "Start it from Settings, under Help: Take the Tour, the whole tour or one part. How this works, at the end of the Home, Finance and Health pages, plays that area's part, and each Guide chapter offers its part at the top.",
               "Next and Back move between steps; Skip Tour stops it at any step. More in the Guide opens the topic behind a step."]),
        topic("settings", .gettingAround, "Settings", symbol: "person.crop.circle.fill", keywords: ["avatar", "export", "import", "reset", "backup", "restore", "connections", "name"],
              ["Tap the round avatar at the top right of Today for Settings.",
               "There you set the name behind the avatar, open Connections and Hub connection, and back up or restore Hub. This Guide and the tour are under Help.",
               "Back up now saves one file with everything in Hub. Keep it in iCloud Drive: after \(HubDevice.aPhone) reset, choose Restore a backup or a profile on the first screen.",
               "Updates: Hub asks GitHub once a day whether a newer version is out and says so on Today; switch that off, or check by hand, here."]),
        topic("your-plan", .gettingAround, "Your plan is a file", symbol: "doc.text",
              keywords: ["profile", "folder", "export", "plan file", "private", "own data"],
              ["The published app holds nobody's own data. Yours is in the plan on this \(HubDevice.phone) and, if you keep one, in a profile folder outside the app.",
               "A profile folder holds your plan, cards, documents, videos and pictures, résumé, name and areas, and hub address. Bring it in under Settings, Backup & restore, Import a profile folder; nothing changes until you tap Import.",
               "Plan file and reset, on the same page, shares the plan alone as a file and imports one. Export profile folder, also there, writes your plan, cards, papers and résumé back out as a plain folder you can read, edit and import again. It holds no passwords, tokens or keys, and it is not encrypted. Back up now saves everything, tokens included when you set a password.",
               "An update to your plan that adds an item you deleted brings it back.",
               "Moving to another build of Hub, or to a new \(HubDevice.phone): back up with a password on the old one, then choose Restore a backup or a profile on the new one's first screen."]),
    ]

    /// Ask Hub and Siri. The answer badges are read from HubAIProvider, so the Guide names them as
    /// the sheet shows them.
    private static let askHub: [HubGuideTopic] = [
        topic("ask-hub", .askHub, "Asking a question", symbol: "bubble.left.and.text.bubble.right",
              keywords: ["ask hub", "question", "ai", "assistant", "sparkle", "dictate", "claude"],
              ["Tap Ask Hub, the speech bubbles at the top right of Today, the Home or Health overview, or Move-in shopping. On Finance it is under Ask or update. Ask Hub answers about that section.",
               "Tap a question under Try asking, or type your own in the field below it. To dictate, tap the microphone on the keyboard.",
               "Tap Send. The answer names who answered. Tap Close when you are done."]),
        topic("ask-hub-apply", .askHub, "Suggested changes and Apply", symbol: "checkmark.circle.fill",
              keywords: ["ask hub", "apply", "skip", "card", "suggested changes", "change"],
              ["When you ask for a change, such as moving a to-do to Friday, it appears under Suggested changes as a card: what it acts on, what it is now and what it will become.",
               "Nothing changes until you tap Apply. Tap Skip to leave everything as it is.",
               "Apply makes the change on this \(HubDevice.name), with the same actions Siri uses. A suggestion that fails Hub's checks is left out, with a short line under the answer."]),
        topic("ask-hub-changes", .askHub, "What Ask Hub can change", symbol: "list.bullet.rectangle",
              keywords: ["ask hub", "reminder", "event", "calendar", "to-do", "move", "interest", "move-in"],
              ["Reminders: create one, or move, complete or add a note to one Hub links to. Moving a reminder moves its alert too.",
               "Calendar: create an event, or move one Hub links to. New events go where Connections says, never to a calendar you told Hub to leave alone; a moved event stays in its own calendar.",
               "Hub's to-dos: add one, change its date or complete it. Move-in shopping: add an item. Loan: mark a month's interest paid, which records the payment and does not make one.",
               "Hub can move only the reminders and events it is linked to, through its to-dos and checkpoints. Each section offers only the changes that fit it.",
               "With your hub connected, Update with AI, on Finance pages, takes pasted text such as a bank message and proposes changes to your money records. You tick the ones to apply."]),
        topic("ask-hub-who", .askHub, "Who answers", symbol: "server.rack",
              keywords: ["ask hub", "claude", "apple intelligence", "provider", "offline", "no answer"],
              opens: .tool("hubConnection"),
              ["When your hub is connected and reachable, \(HubAIProvider.hub.label) answers.",
               "Otherwise Apple Intelligence answers, marked \(HubAIProvider.onDevice.label). It answers from Hub's plan only and cannot check prices or pages. Apple's cloud model is not used.",
               "If your hub was tried and could not answer, the answer says so. If nothing can answer, Ask Hub shows No answer and why, with Open Hub connection when the hub would help."]),
        topic("siri", .askHub, "Siri and Shortcuts", symbol: "mic.fill",
              keywords: ["siri", "shortcuts", "voice", "say", "phrase", "ask hub"],
              ["Say “Ask Hub” or “Ask Hub about Health”, and Siri reads the answer with who answered. By voice, Ask Hub only answers; it suggests no changes.",
               "Say “Add a reminder in Hub”, “Add a to-do in Hub”, “Add an event in Hub” or “Add an item to my move-in list in Hub”. Siri asks for what it needs.",
               "Say “Open Health in Hub” to open a section, or “Open Which card in Hub” to open a screen. “Update health reminders in Hub” prepares the checkpoint reminders and asks before it changes them.",
               "Say “Move a reminder in Hub” or “Complete a to-do in Hub”, and Siri asks which one by name. A move is confirmed with you first.",
               "Each phrase is also an action under Hub in the Shortcuts app."]),
    ]

    private static func areaTopics(_ area: HubTheme.Area) -> [HubGuideTopic] {
        let chapter: HubGuideChapter = switch area {
        case .home: .home
        case .finance: .finance
        case .health: .health
        }
        let overview = topic("\(area.rawValue)-overview", chapter, "The \(area.title) overview", symbol: area.filledSymbol,
                             keywords: ["overview", "area"], opens: .area(HubSection(area)), HubPageHelp.lines(for: area))
        return [overview] + HubCategory.categories(in: area).map { category in
            topic("category-\(category.rawValue)", chapter, category.title, symbol: category.symbol,
                  keywords: category.keywords, opens: .category(category), HubPageHelp.lines(for: category))
        }
    }

    /// Home tools that need more than a page's few lines.
    private static let homeExtras: [HubGuideTopic] = [
        topic("move-in-add", .home, "Adding a move-in item", symbol: "cart.badge.plus",
              keywords: ["shopping", "move-in", "add item", "budget", "category", "fit"], opens: .category(.moveIn),
              ["On Move-in shopping, tap Add item.",
               "Type a name, then pick a category or choose New category. Add a budget and what it must fit, such as size or room, if you know them.",
               "Tap Save. Research starts at once. You can also add an item from Ask Hub or with Siri."]),
        topic("move-in-research", .home, "How items are researched", symbol: "sparkle.magnifyingglass",
              keywords: ["research", "research again", "retry", "prices", "apple intelligence", "claude", "move-in"],
              ["With your hub connected, Claude via your Hub reads the pages of allowed shops and adds options with live prices.",
               "Without it, Apple Intelligence suggests options marked as having no live price. When your hub connects, those items are researched again automatically.",
               "A line under each added item says where its research stands: researching, waiting, suggested by Apple Intelligence, checked by your Hub with the day, or failed with Retry.",
               "To check an item again, open it and tap Research Again. If it has options other than Apple suggestions you have not chosen, your hub checks it and you approve each change, as with Refresh prices."]),
        topic("move-in-refresh", .home, "Refreshing move-in prices", symbol: "arrow.triangle.2.circlepath",
              keywords: ["shopping", "prices", "refresh", "sale", "approve", "prompt"], opens: .category(.moveIn),
              ["Refresh prices sends the list's categories, budgets and notes to your hub, which checks sellers' pages. Nothing changes until you approve each new price, sale note or option; approved ones are stamped with the day they were checked.",
               "Refresh Prices waits while an item is being researched. Without a hub connection, copy the prompt and ask an assistant yourself."]),
        topic("move-in-walkthrough", .home, "The house walkthrough", symbol: "video.fill",
              keywords: ["walkthrough", "video", "rooms", "already in the house", "not seen", "move-in"], opens: .category(.moveIn),
              ["The House walkthrough card at the top of Move-in shopping plays your video of the house, one room at a time. Tap a room to jump to it.",
               "Under each room, In the house lists what the video shows and Not seen lists what was looked for and is missing. Tap an item under a room to open it.",
               "An item can be marked Already in the house: it then leaves the totals and the list of what is left to buy. Open Watch at on an item to see the moment it is shown.",
               "To add or change the video, tap Add a walkthrough video, or the menu on the walkthrough page and Replace video. It stays on this \(HubDevice.phone)."]),
        topic("todo-website", .home, "To-dos with a website", symbol: "link",
              keywords: ["website", "link", "copy", "to-do", "search box", "status"], opens: .category(.todos),
              ["Some to-dos carry a website. Open the to-do and look under Website.",
               "Tap the button to open the page in Safari. If a note shows beside it, tap Copy, then paste the note into the page's search box."]),
        topic("todo-land-record", .home, "To-dos that check the land record", symbol: "map.fill",
              keywords: ["land record", "khasra", "survey", "bhulekh", "owner", "mutation", "code", "captcha", "live status"],
              opens: .category(.todos),
              ["This is a regional feature, for land in Madhya Pradesh, India.",
               "A to-do can ask the Madhya Pradesh land records portal who is recorded as owner of your survey number, and tell you whether your name is on it yet. Open the to-do and look under Live status.",
               "The portal asks for a typed code each time. Hub reads it by itself; only when it cannot, the code appears in Live status for you to type, with New code to fetch another.",
               "Other owners' names show under Owners listed now for that visit only. Hub saves your own share and a fingerprint of the record, so it can tell you when the record changes."]),
    ]

    /// What Health keeps now that Apple's apps track the rest (3.1).
    private static let healthExtras: [HubGuideTopic] = [
        topic("health-apple-apps", .health, "What Hub keeps, and what Apple's apps keep", symbol: "heart.text.square.fill",
              keywords: ["weight", "sleep", "steps", "blood pressure", "medicines", "habits", "quick log", "apple health", "fitness"],
              ["Hub keeps the sprint clock, the checkpoints linked to Reminders, the week plan and its Calendar blocks, the plan text, and links to Health, Fitness, Fitia and Notes.",
               "Weight, body measurements, steps, sleep and blood pressure are no longer logged in Hub, and there are no habits to tick. Record them in Health and Fitness; your Watch fills in much of it.",
               "Medicine, sleep and meal reminders come from Apple's apps and Fitia: Medications and the sleep schedule in Health, meals in Fitia."]),
    ]

    /// Card tools that need more than a page's few lines.
    private static let financeExtras: [HubGuideTopic] = [
        topic("tax-this-year", .finance, "Tax this year", symbol: "percent",
              keywords: ["tax", "advance tax", "salary", "refund", "interest", "dividend", "gains"], opens: .area(.finance),
              ["The Tax this year card on the Finance page shows what is left to pay or due back for the tax year, and when to pay it.",
               "Its page leads with what is left, then tax to-dos and the papers on file. Open How it is worked out for every figure with its source and date; tap one to change it, or add one no paper carries.",
               "A figure you change stays when you add papers. When a change moves your advance tax, Hub offers to update the reminder, and you see the change first.",
               "Tap Update at the top right and pick your payslips, tax statements, bank statements and broker reports. Hub reads them on this \(HubDevice.phone) and shows what would change, file by file. If a bank statement shows money paid to the tax department, it asks what the payment was for. Nothing is saved until you tap Apply.",
               "It is an estimate, not a tax return. Check with a tax professional before filing."]),
        topic("statement-import", .finance, "Importing a statement", symbol: "doc.text.magnifyingglass",
              keywords: ["statement", "pdf", "import", "password", "mask"], opens: .tool("cardImport"),
              ["Choose a PDF, unlock it if it has a password, and pick the card.",
               "Hub shows exactly what will be sent: card numbers and long runs of digits down to their last four, with PAN, e-mail addresses and the words you list masked. Then tap Send to the hub.",
               "Check the rows and their categories against the printed total, then Save or Discard."]),
        topic("which-card", .finance, "Which card", symbol: "creditcard.and.123", keywords: ["best card", "reward", "spend"],
              opens: .tool("whichCard"),
              ["Which card lists the best two cards for each kind of spend, worked out from the card rules."]),
        topic("card-rules", .finance, "Refreshing card rules", symbol: "arrow.triangle.2.circlepath", keywords: ["rules", "refresh", "approve", "issuer", "terms"],
              opens: .tool("cardRules"),
              ["Refresh rules asks your hub to read each issuer's published terms.",
               "Each proposed change waits for you: tap Approve or Reject. Undo sets a refreshed card back.",
               "Cards with no published source are listed as skipped."]),
    ]

    /// Every basic change to a plan is made in the app: where each one is.
    private static let changes: [HubGuideTopic] = [
        topic("home-change", .home, "Change things yourself", symbol: "pencil",
              keywords: ["edit", "delete", "add", "remove", "to-do", "phase", "stage", "draw", "document", "furniture", "question", "payment"],
              opens: .area(.home),
              ["To add a to-do, open To-dos from All of Home and tap Add to-do. Open a to-do to change its title, details, day or notes, to mark it No longer applies, or to delete it.",
               "In House status, Change under Phases sets where you are, the dates you know and the headline. Open questions can be added, edited and deleted.",
               "Construction & payments holds the agreement, its stages and your payments; Loan & draws holds the loan, its draws and each month's interest. Add them there, and open or edit one to change or delete it.",
               "In Ownership & documents, Add under Documents keeps a paper with a PDF or a photo; Edit deletes it. In Handover, add furniture and repairs, and touch and hold one to delete it.",
               "In Move-in shopping, add, edit or delete items, give one a price and a note, add an option you found yourself, and change the month and city."]),
        topic("finance-change", .finance, "Change things yourself", symbol: "pencil",
              keywords: ["edit", "delete", "add", "remove", "roadmap", "floor", "prepayment", "assumption", "card", "holding", "role", "held"],
              opens: .area(.finance),
              ["In Money roadmap, Add something to do adds a line, once or repeated monthly. Open a line to change or delete it; for a monthly one, choose Only this one or This and later ones.",
               "Update in Money roadmap sets the starting balance and the amount to keep in the bank. Assumptions can be added, edited and deleted.",
               "In Home loan, add a prepayment, which is saved as money out, or delete a planned one. In Cards & rewards, tap Add a card; open a card and tap Edit to change or remove it.",
               "In Investments, Update, then Type values or import files, adds a holding. Tap one to change its value, name, invested amount or source, or to remove it.",
               "In Job switch, add a role by hand, edit its company, role, pay or link, or delete it. A deleted one does not return from a search or the shared sheet.",
               "In Held for others, Record beside Payments opens them: add one, tap one to change it, or swipe to delete it."]),
        topic("health-start", .health, "Moving the sprint start", symbol: "calendar.badge.clock",
              keywords: ["sprint start", "restart", "start date", "new cycle", "fix the date", "undo", "reminders", "calendar"],
              opens: .category(.checkpoints),
              ["Tap Sprint start under Checkpoints, or the first day's row under Edit sprint.",
               "Start a new cycle unticks the sprint checkpoints and keeps the old cycle under Earlier cycles. Fix the date is for a day entered wrongly: dates move and ticks stay.",
               "After saving, if Hub had made reminders or calendar blocks for this sprint, it lists the changes: new dates, and entries that no longer belong. Nothing from that list is written until you tap Apply these changes.",
               "Hub knows an entry is its own by the link it wrote in it, or by the identifier it saved when it linked it, never by title or notes. So a linked entry with no link in it can be rewritten.",
               "A row marked Check changes nothing. A row marked Remove or Remove future is deleted when you tap Apply these changes, even one that warns another device may run this sprint, so check there first.",
               "Undo the new cycle takes a restart back, once, until Hub is closed."]),
        topic("health-change", .health, "Change things yourself", symbol: "pencil",
              keywords: ["edit", "delete", "add", "remove", "sprint", "block", "category", "checkpoint", "length", "notes", "plan reference"],
              opens: .category(.planApps),
              ["Edit sprint, on the Health page, changes the length and adds, edits and removes blocks and checkpoints. A block has a name, time, length, category, days and notes.",
               "In Plan & apps, tap Add a note, or open a note and tap Edit to change or delete it.",
               "For a removed checkpoint, Reminders & calendars offers to delete the reminder and upcoming block Hub made. A ticked off or repeating one, or one without Hub's link, stays."]),
    ]

    private static let iphoneApps: [HubGuideTopic] = [
        topic("calendar-reminders", .iphoneApps, "Calendar and Reminders", symbol: "calendar.badge.plus",
              keywords: ["calendar", "reminders", "preview", "apply", "alarm", "alert", "linked", "family"], opens: .tool("connections"),
              ["On a new plan, Health blocks and new events from Ask Hub and Siri go to the calendar you choose in Connections, else this \(HubDevice.name)'s default calendar; one you move stays in its own calendar. Hub never writes to a calendar under Calendars to leave alone, which a new plan has none in.",
               "Checkpoints, card due dates and money alerts go to the reminder list you choose in Connections. Left on automatic, that is your default list.",
               "A plan from an earlier Hub keeps what it did: the iCloud calendar named Calendar until you choose one in Connections, Family left alone until you turn it off, and on automatic your one list with Master Plan in its name (with several, Hub asks you to choose), or else a list named Hub Health.",
               "A backup, a profile folder or a reset does not change these on a \(HubDevice.phone) that has a plan. It can only add calendars to leave alone.",
               "Hub creates, removes and replaces reminders and events only when you tap Apply, and an Ask Hub card changes something only when you tap Apply.",
               "Items Hub has linked can stay in step while Hub is open. Change a date or time in Reminders or Calendar and Hub takes it in; tick one there and Hub marks it done, which records no payment on a money line. Titles follow only for to-dos and money plan lines.",
               "That needs your yes, once, on this \(HubDevice.phone): Hub first lists what is waiting each way. Until then nothing moves either way without Apply, and what differs says Check. A to-do you linked to a reminder yourself always shows that reminder's date and tick, and a tick in Hub goes to the reminder at once unless it repeats.",
               "Today names what Hub took in, with Undo. Undoing a tick also unticks the reminder where Hub may write it, and Hub says so if it could not. Dates and names are undone in Hub only, so they then wait in the preview.",
               "Delete a linked one in Reminders or Calendar and Hub marks it Removed once two looks half a minute apart agree, and does not make it again until you tap Add it again. While its list, calendar or account cannot be seen, or has not loaded, it says Cannot be checked right now; if you deleted that list or calendar, the item's page offers to make a new one and names where.",
               "Check means Hub changes neither side: both were changed, the item repeats, or the plan cannot hold the change, as with a card date you moved. A new sprint start and a routine's new time in Hub wait for Apply.",
               "Hub never moves a reminder or event into another time zone by itself. A date is read as the item's own clock time. If this \(HubDevice.phone) is in another zone than the item, or the item has none, a date you change in Hub says Check and waits for a preview; ticks and names still go.",
               "Turn off Keep in step automatically and Hub neither writes nor takes in changes by itself: what differs says Check on the item's page, and a preview offers to write Hub's, as it did before. A tick of a to-do linked to a reminder still changes Apple Reminders at once; one that repeats is marked done in Hub only, and Hub says it left the reminder as it is. Nothing happens while Hub is closed, and reminders you make yourself are not brought in as to-dos.",
               "A known limit: two devices with their own copy of a plan and the same reminders each take in what the other writes, so a date moved on one arrives in the other's plan, and Undo there does not move it back on the first. Hub does not keep the two plans in step.",
               "Siri and Shortcuts add a reminder or event as soon as you ask, and ask you first before they move or complete something or add a note. Changes run on this \(HubDevice.name).",
               "Some to-dos and checkpoints are linked to a reminder or an event. Hub moves those, and moving a reminder moves its alert too. When a sprint changes, Apply can also delete a reminder or block Hub made that no longer belongs; the preview names each one first.",
               "Allow access when iOS asks. Connections, in Settings, is where the Health previews live."]),
        topic("health-fitness", .iphoneApps, "Apple Health and Fitness", symbol: "heart.fill",
              keywords: ["apple health", "fitness", "rings", "workouts", "medicines", "healthkit", "weight", "sleep", "steps", "blood pressure"],
              ["Weight, body measurements, sleep, blood pressure and medicines live in Apple Health; rings, steps and workouts in Fitness.",
               "Hub keeps no measurements or habit ticks of its own. Tracked in your apps, on the Health page, opens the right app in one tap."]),
        topic("nutrition", .iphoneApps, "Meals", symbol: "fork.knife", keywords: ["meals", "food", "nutrition", "diet"],
              ["Log meals in your nutrition app; it also reminds you about them. Plan & apps opens it, and keeps the meal plan for reference."]),
        topic("notes", .iphoneApps, "Notes", symbol: "note.text", keywords: ["notes", "workout plan", "gym log"],
              ["Keep workout plans and gym logs in Notes. Hub does not read or change Notes."]),
        topic("updates", .iphoneApps, "Where updates come from", symbol: "arrow.down.app.fill", keywords: ["update", "version", "data update"],
              ["New versions of Hub arrive as app updates.",
               "An update can carry a one-time data update for your plan. It runs once, the first time the new version opens."]),
    ]

    /// What leaves the phone, kept in step with PRIVACY.md (read against the code on 29 Dec 2026).
    private static let privacy: [HubGuideTopic] = [
        topic("hub-connection", .privacy, "Connecting your hub", symbol: "network",
              keywords: ["hub connection", "connect", "server", "address", "token", "keychain", "test connection", "claude"],
              opens: .tool("hubConnection"),
              ["Your hub is a small server of your own that runs Claude for Ask Hub, move-in research, card statements and card rules.",
               "Open Hub connection from Settings, under Connections, from Cards & rewards, or by searching.",
               "Paste your hub's address and its app token, tap Save, then tap Test connection.",
               "The address and token are kept in this \(HubDevice.name)'s keychain. The token opens only the hub's routes for this app."]),
        topic("privacy", .privacy, "What stays on this \(HubDevice.phone)", symbol: "lock.fill",
              keywords: ["privacy", "private", "data", "network", "hub", "sent", "mask", "claude", "apple intelligence"],
              ["Your plan and its photos stay on this \(HubDevice.phone) unless you send or export something. Changes to Reminders and Calendar always run on this \(HubDevice.name). To find its own items, Hub reads your reminder lists here, and your calendars except those left alone (on a plan from an earlier Hub, Family); a linked item it cannot find is also looked for in those. It keeps and sends nothing about the rest.",
               "With your hub connected, Hub sends text to it, and from it to Claude, for the features below.",
               "Card statements: the statement's text after masking, with the card's name and last four digits. Card numbers and any run of nine or more digits keep only their last four, PAN and e-mail addresses are masked, the words you list become [MASKED], and the PDF never leaves the \(HubDevice.phone). One gap: such a run followed by a dot and two digits is read as an amount and is not masked.",
               "Card rules: which cards to check, the rules Hub has for them and their issuers' published terms pages, which your hub reads.",
               "Move-in research and price refreshes: item names, categories, budgets, what they must fit and their notes, with the list's city, month and research prompt. Items still waiting for research are sent when Hub comes forward.",
               "Ask Hub: your question and a short text summary of that section, in which account and card numbers keep only their last four digits. When Apple Intelligence answers on this \(HubDevice.name), the question and summary stay on the \(HubDevice.phone).",
               "Update with AI: what you paste, your bank balance, holdings, the loan's lender and the money plan items it could change.",
               "Loan rate check: your lender's name, the benchmark and the pages to read. It also runs by itself, at most once a day, when a check is due and you open the loan page.",
               "Job switch: job titles, skills, lowest pay, work mode, cities, companies to leave out, the links of jobs you already keep, and any recruiter message you paste. A search also runs by itself when you open Job switch and the last answered one is over twelve hours old; a failed one can be sent again after ten minutes.",
               "Résumé and job fit: your whole résumé, when you tap a button that sends it, and when you bring in a .tex file with no PDF, which your hub then builds. Job fit also sends your job titles, lowest pay, work mode and cities, and each job's company, role, pay, place, link and saved note.",
               "Apart from your hub: a Google Sheet you connect gets job leads, and to-dos, dates or headline figures only if you turn each on. The INDmoney refresh and land record or court case checks reach those services, and the update check asks GitHub for Hub's list of releases. A land record or case check also runs by itself when you open its to-do with no answer yet, or one a day old.",
               "A backup, plan export or profile folder holds personal information; share it only with people you mean to.",
               "The app switcher shows Hub's last screen, as it does for Apple's apps, so figures on that screen can show there."]),
    ]
}

/// What's new in this version: shown once after the update and kept in the Guide. The root's
/// onboarding hook (HubTourHost) shows the sheet while the stored `seenKey` differs from `version`,
/// then stores `version`, so moving `version` on (3.1 to 3.2) shows the new list once to everyone
/// who saw the old one. For 3.2 the sheet is also the tour's welcome card (HubOnboarding).
enum HubWhatsNew {
    static let version = "3.2"
    /// What the sheet was last shown for. It moves with a build whose list changed, while `version` (the name on
    /// screen, and what the tour is tied to) stays: build 45 rewrote the list for the new tabs and Update with AI,
    /// build 46 added the résumé and job fit.
    static let edition = "3.11-56"
    /// The version the list is named after on screen: the edition's own. `version` stopped being a name anyone
    /// should read once releases moved on without the tour (28 Dec 2026: 3.6 opened on "What's New in Hub 3.2").
    static var shown: String { String(edition.prefix { $0 != "-" }) }
    static let seenKey = "hub.whatsNew.seenVersion"

    struct Item: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    static let items: [Item] = [
        Item(symbol: "arrow.triangle.2.circlepath", title: "Reminders and Calendar, both ways",
             detail: "Move or tick one of Hub's linked reminders or calendar blocks in Apple's apps and Hub follows; change its date or tick in Hub and Apple's apps follow. It starts only after you say yes once on this device, and Today names what came in with an Undo. Repeating reminders and time zones are never changed for you, and a routine's new time still waits for Apply."),
        Item(symbol: "cross.case.fill", title: "Insurance, side by side",
             detail: "Health keeps your health covers and Home keeps the term cover for the loan. Type in the quotes you were given and compare them fact by fact, with what is not known shown as not known. The term cover says whether it is assigned to the lender and whether it reaches what the loan could come to."),
        Item(symbol: "square.and.pencil", title: "Change it yourself",
             detail: "Rename or delete a to-do, delete a Money roadmap line or repeat it monthly, and edit payments, open questions, holdings, job leads and move-in items on the pages that list them."),
        Item(symbol: "figure.walk", title: "Move the sprint, and what goes with it",
             detail: "Sprint start can now fix a wrong date without losing your ticks. After a new start it lists the reminders and calendar blocks to move, and changes nothing until you tap Apply."),
        Item(symbol: "folder.fill", title: "Take your data with you",
             detail: "Backup & restore > Export profile folder writes your plan, cards, papers and résumé as plain files Hub can import again. Passwords, tokens, keys, sharing switches and other app settings stay out; the files are not encrypted, so the password backup is the protected copy."),
        Item(symbol: "ipad.landscape", title: "Made for iPad",
             detail: "Every page sits on one grid on iPad and uses a second column on a wide screen. The full to-do list now shows the chosen to-do beside it, so you can work down the list without going back."),
        Item(symbol: "square.and.arrow.up.on.square.fill", title: "Share figures with assistants",
             detail: "A new switch under Job switch > Shared sheet writes your balances, investments, tax, loan, house and sprint figures to a Snapshot tab in your own sheet, so an assistant with your Google access can read them. It is off until you turn it on, and turning it off clears the tab."),
        Item(symbol: "calendar.badge.checkmark", title: "Your plan wins",
             detail: "A payment you have already planned on the Money roadmap, such as advance tax or loan interest, now stands in for Hub's own reminder of it, so it is listed once, on the day you chose."),
        Item(symbol: "arrow.down.circle.fill", title: "Update check",
             detail: "When you open Hub it asks GitHub, at most once a day, whether a newer version is out, and shows a banner on Today if one is. Switch it off in Settings."),
    ]

    /// Under UI tests the sheet would cover the screens they drive, so a DEBUG launch can skip it
    /// (`-HubSkipWhatsNew`) or force it however often it was seen (`-HubShowWhatsNew`).
    static func shouldShow(seenVersion: String, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
        if arguments.contains("-HubShowWhatsNew") { return true }
        if arguments.contains("-HubSkipWhatsNew") || arguments.contains("-HubDesignGallery") { return false }
        #endif
        return seenVersion != edition
    }
}
