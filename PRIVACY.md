# Privacy: what leaves your phone

Hub has no server of its own, no account, no advertising, no analytics and no
crash reporting, and it uses no third-party code. The people who publish it
receive nothing from the app.

Data can still leave your phone, in the ways below. Each needs something you
connect, tap or choose, and each can be left off. The one exception is the check
for a newer version, which is on until you switch it off.

## The check for updates

| Where it goes | What goes | When | How to keep it off |
| --- | --- | --- | --- |
| **GitHub** (api.github.com) | A request for the public list of Hub's releases. Nothing about you or your phone is added: it names itself "Hub" and nothing more. As with any request, GitHub sees your internet address | When Hub opens or comes to the front, once a day (again an hour after a failed try), and when you tap **Check for Updates** | **Settings > Updates**, switch off **Check for updates automatically** |

**Update** opens Eider or the release page only when you tap it.

## Services you connect

| Where it goes | What goes | When | How to keep it off |
| --- | --- | --- | --- |
| **Your own hub**, a server you run, and from it to **Anthropic**, whose Claude reads it | The app token, and what the next six rows list | Only once you enter a hub address and token | Do not set up a hub. **Settings > Hub connection** removes it |
| Hub: card statement import | The statement's text with card numbers and any other run of nine or more digits cut to their last four, PAN and e-mail addresses removed and the names and address lines you list replaced, and the card's issuer, its product (or your nickname for it) and its last four digits. The PDF and its password stay on the phone. One gap: a run of nine or more digits followed by a dot and two digits is read as an amount and is not masked. Anything else printed on the statement goes as printed | When you press Send, after the screen shows you the text | Do not import statements; type card figures by hand |
| Hub: Ask Hub | Your question, and a summary of that part of the app: dates, to-dos, the note text of linked Apple Reminders, money plan items with amounts, the loan's lender, sanctioned, drawn and outstanding amounts, rate and instalment, money held for others, card dues and which card to use, health plan and checkpoints, shopping list and walkthrough notes, and for a land record or case to-do its last answer, including the owner share the portal showed | When you ask | With no hub it is answered on the phone |
| Hub: "Update with AI" | The text you paste, your bank balance, holdings with their values, the loan's lender and the money plan items it could change | When you press Update | Do not use it; make the change by hand |
| Hub: research and checks | Shopping item names, budgets and notes with your city; your lender's name, benchmark and the pages to read; card issuers, products and their rules | When you tap. **Also by itself:** shopping items still waiting for research when the app comes forward, and the loan rate at most once a day when a check is due and you open the loan page | Disconnect the hub |
| Hub: job search | Job titles, skills, lowest pay wanted, work mode, cities, companies to leave out and links already kept. Never your current pay or employer in this request (the résumé row below is another matter). Text of a recruiter message you paste | When you tap. **Also by itself** when you open Job switch and the last answered search is over twelve hours old; a failed one can be sent again after ten minutes | Keep no job titles in the search profile, or disconnect the hub |
| Hub: résumé and job fit | Your whole résumé as LaTeX source: name, contact details, employers and everything else written in it. To rate jobs, also the job titles, lowest pay wanted, work mode and cities from your search profile, and for each job its company, role, pay, place, link and saved note, ten jobs to a request. To update it, your instruction, your facts list and the job it is for | **Only when you act:** a button that says **Send my résumé**, **Send** on the résumé update screen, **Rebuild PDF**, or bringing in a LaTeX file that has no PDF, which your hub then builds. Opening Job switch sends no résumé | Keep no résumé in Hub, or disconnect the hub |
| **Your own Google Sheet** (shared job ledger), through a script you deploy to your Google account | Job leads with their notes and status. Only if you turn each on: your to-dos and dates for the next 60 days, and their amounts. Under its own switch, **Share headline figures**, the figures Hub shows: bank and account balances and the lowest ahead, investments by name and value, tax, card bills, money held for others with those people's names, job-search counts and target pay, house, move-in, mutation and loan lines, the payoff months, and the health sprint's day, training and movement blocks (by kind, not by title) and the date of the next checkpoint. No documents, file names, account or card numbers, references, addresses, body measurements or medication names; four or more digits together in a typed name or title are masked | While a sheet is connected: whenever Hub opens or comes to the front (at most once a minute), after changes in Job switch, and on **Sync now** or pull to refresh | Do not connect a sheet. **Disconnect** removes it, and empties the figures' tab first or says that it could not. The sharing switches start off and are chosen on this phone alone: no imported or restored file, plan update, reset or undo turns one on. Whoever owns the script, and anyone or any assistant who can open the sheet, can read what is sent |
| **INDmoney** (mcp.indmoney.com) | A sign-in on INDmoney's own page, then a request for your holdings. Hub removes its access afterwards and keeps no token. The sign-in never goes to your hub, but saving the figures does: Hub puts them in "Update with AI", and tapping Send sends them to your hub, then Anthropic | Only when you tap the INDmoney refresh, which is offered only with a hub connected | Do not use it; enter holdings by hand or from a file |
| **Madhya Pradesh government portals** (webgis2.mpbhulekh.gov.in, rcms.mp.gov.in) | The district, village and survey numbers, or the case reference number, of a to-do that carries such a check. Hub reads the portal's captcha on the phone | When you press check, **and by itself** when you open that to-do with no answer yet, or one a day old | Keep no to-do with a land record or case check |

## Apple and iOS

| Where it goes | What goes | When | How to keep it off |
| --- | --- | --- | --- |
| Apple Intelligence | Nothing leaves: the model on the phone answers. A build can be made to use Apple's Private Cloud Compute; the published one does not | When you ask with no hub | Turn off Apple Intelligence in iOS Settings |
| Siri and Shortcuts | What you say, handled as your Siri settings say | When you use them | Do not use Hub's shortcuts |
| Reminders and Calendar | The entries you preview and apply. A tick or untick of a to-do linked to a reminder that does not repeat, written at once with no preview. Also by itself, once you have said yes on this phone to the list of what is waiting and while **Keep in step automatically** is on: a date, time or tick you change on a linked item in Hub, and the title of a linked to-do or money plan line, written to its reminder or event, and an untick when you undo one Hub took in. What you ask Siri or Shortcuts to add, move or complete, and notes you have them add to a reminder. If that list or calendar is in iCloud, Google or another account, all of it syncs there | Only after you grant access, and then when you apply, tick or ask; the automatic writes when Hub opens or comes to the front, when Reminders or Calendar change while it is open, and after you change your plan, never in the background | Do not grant access, or pick a list kept on the phone. Say no, or turn the switch off, to stop the writes Hub makes by itself |
| iCloud or computer backup of the whole phone | Hub's files. Keychain items are tied to this device | As your iOS backup settings say | Turn off Hub under iCloud Backup in iOS Settings |
| Clipboard | A brief, message or price list you copy. Universal Clipboard can offer it to your other Apple devices | When you tap Copy | Do not copy |

**What Hub reads from Reminders and Calendar.** To find the items it made or
your plan links to, it reads, on the phone, every reminder list it can write to
and every such calendar except those you told Hub to leave alone (**Family** on
a plan made before this setting existed), in calendars only from
90 days before to 90 days after the dates of your plan's checkpoints and
routines. For a linked item it cannot find, it also looks by identifier, and
for a routine's series in every calendar it can see. Nothing about other items is
stored or sent. Once you have said yes on this phone, a date, tick or title you
change on a linked item is taken into your plan (the title only for to-dos and
money plan lines), so from then on it goes wherever that part of the plan goes:
a backup, Ask Hub, the shared sheet. Before the yes, and with the switch off,
nothing is saved into your plan; Hub still reads, to say what differs, and a
to-do you linked to a reminder yourself still shows that reminder's date and
tick, which can then reach Ask Hub, the widget and the shared sheet. The plan keeps, for
each linked item, what both sides last agreed on, what Hub's last write
replaced, the identifier of its list or calendar and how many other items that
list returned.

## Files and links you send yourself

- **Backups** hold everything. With a password the file is encrypted. Without one
  anyone who gets the file can read your data; saved tokens and passwords are
  then left out. Restoring moves no connection on its own: a new address is used
  only after you agree, and a connection the file does not hold stays.
- **A profile folder** you export holds your plan, cards, papers, photos, résumé,
  name, the areas switched off and the hub and sheet addresses as plain files,
  where you save it. It is not encrypted and holds no token, key, saved
  password or sharing switch.
- **Exports, reports, shared documents** go wherever you share them, and are not
  encrypted.
- **Links** (a map, a product, a source page, a job posting, claude.ai) open in
  your browser, and that site sees the visit.

## On the phone

Insurance (covers, quotes and the advisor call) is kept in your plan on the
phone and sent to no service: not to a hub, Ask Hub, "Update with AI", the
shared sheet (its to-do dates and headline figures leave insurance out), the
widget, Reminders or Calendar. It goes into the backups and profile folders you
make. A money plan line or to-do you word yourself about insurance travels like
any other. There is no field for a policy number or a nominee.

The widget, where a build has one, reads a short summary that can include
amounts, the next money plan item, a card bill's name and date, the next house
to-do and sprint progress, so it is visible on your Home Screen to whoever can see it. Hub does not read or write Apple Health. It asks
for Reminders or Calendar access only when you use those features, and sees a
photo or video only when you pick it.

Deleting the app deletes its files. iOS can keep Keychain items after an app is
deleted, so remove the hub connection and disconnect the sheet first if their
token and key should go too. Delete your hub's data, your Google Sheet and your
backups where they are.
