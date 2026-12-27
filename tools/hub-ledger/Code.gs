/**
 * Hub ledger endpoint.
 *
 * The Hub app on the iPhone calls this web app to read and write the sheet it
 * is attached to. Assistants (Claude Duet, Muse, Dots or any other) do not use
 * this script: they edit the sheet directly through their own Google access.
 *
 * Why a script and not the Sheets API: the API needs a Google Cloud project and
 * a sign-in flow inside the app; a bound web app needs one deploy and no
 * Google sign-in on the phone.
 *
 * Why a claimed key: the deploy dialog only hands out a URL, so the app that
 * calls "claim" receives a random key, and every later call must present it.
 * The key never passes through a clipboard. The web app is open to anyone who
 * has the URL, so a claim is taken only for CLAIM_MINUTES after the owner
 * chooses "Hub ledger > Allow a phone to connect" (2026-12-27). "Reset
 * connection" forgets the key so a new phone can claim.
 */

var VERSION = 2;
var MAX_ROWS = 2000;
var MAX_SNAPSHOT_ROWS = 200;
var CLAIM_MINUTES = 10;
var WORK_MODES = ['remote', 'hybrid', 'office', 'unknown'];
var STATUSES = ['new', 'shortlisted', 'applied', 'interviewing', 'offer', 'rejected', 'skipped'];
var INBOX_KINDS = ['task', 'bill', 'date', 'note'];
var INBOX_ANSWERS = ['taken', 'declined'];

// Columns are found by header text, not position, so reordering columns in the
// sheet does not break the app. A missing header stops the call with
// layout_changed rather than reading the wrong column.
var TABS = {
  leads: {
    name: 'Leads',
    cols: [['company', 'Company'], ['role', 'Role'], ['pay', 'Pay'], ['workMode', 'Work mode'],
      ['location', 'Location'], ['link', 'Link'], ['source', 'Where found'], ['foundOn', 'Found on'],
      ['status', 'Status'], ['note', 'Note'], ['nextDate', 'Next date'], ['updatedOn', 'Updated on'],
      ['updatedBy', 'Updated by']]
  },
  agenda: {
    name: 'Agenda',
    cols: [['date', 'Date'], ['time', 'Time'], ['area', 'Area'], ['item', 'Item'], ['status', 'Status'],
      ['detail', 'Detail']]
  },
  inbox: {
    name: 'Inbox',
    cols: [['addedOn', 'Added on'], ['addedBy', 'Added by'], ['kind', 'Kind'], ['title', 'Title'],
      ['date', 'Date'], ['amount', 'Amount'], ['detail', 'Detail'], ['link', 'Link'], ['status', 'Status'],
      ['handledOn', 'Handled on']]
  },
  // Added by the script itself when a phone first sends figures, so a sheet set up
  // before the tab existed needs no editing.
  snapshot: {
    name: 'Snapshot',
    cols: [['area', 'Area'], ['section', 'Section'], ['item', 'Item'], ['value', 'Value'], ['asOf', 'As of'],
      ['note', 'Note']]
  }
};

function doGet() {
  // Says nothing about the sheet: anyone who has the URL can call this.
  return json_({ok: true, service: 'hub-ledger', version: VERSION});
}

function doPost(e) {
  var out;
  try {
    out = handle_(JSON.parse(e.postData.contents));
  } catch (err) {
    out = {ok: false, error: (err && err.code) || 'bad_request', message: String((err && err.message) || err)};
  }
  return json_(out);
}

function handle_(req) {
  if (!req || typeof req !== 'object') throw fail_('bad_request', 'The request is not an object.');
  var props = PropertiesService.getScriptProperties();
  // One writer at a time: two syncs interleaving would append the same role twice.
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    if (req.op === 'claim') {
      if (props.getProperty('KEY')) throw fail_('already_claimed', 'This ledger is already connected to an app. Use Hub ledger > Reset connection in the sheet, then connect again.');
      if (!(Date.now() < Number(props.getProperty('CLAIM_UNTIL')))) throw fail_('not_open', 'In the sheet, choose Hub ledger > Allow a phone to connect, then connect again within ' + CLAIM_MINUTES + ' minutes.');
      var fresh = (Utilities.getUuid() + Utilities.getUuid()).replace(/-/g, '');
      props.setProperty('KEY', fresh);
      props.deleteProperty('CLAIM_UNTIL');
      return {ok: true, version: VERSION, key: fresh, sheet: sheetInfo_()};
    }
    var key = props.getProperty('KEY');
    if (!key || typeof req.key !== 'string' || req.key !== key) throw fail_('unauthorized', 'The key does not match this ledger.');
    if (req.op === 'ping') return {ok: true, version: VERSION, sheet: sheetInfo_()};
    if (req.op === 'sync') return sync_(req);
    throw fail_('bad_request', 'Unknown operation.');
  } finally {
    lock.releaseLock();
  }
}

function sync_(req) {
  var today = text_(req.today);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(today)) throw fail_('bad_request', 'today must be a date such as 2026-12-25.');
  var by = text_(req.by) || 'Hub';
  var wrote = {leadsUpdated: 0, leadsAdded: 0, agendaRows: null, inboxHandled: 0, snapshotRows: null};
  // Refused before anything is written, so a refused call changes nothing.
  if (Array.isArray(req.snapshot) && req.snapshot.length > MAX_SNAPSHOT_ROWS) {
    throw fail_('too_large', 'The snapshot has more than ' + MAX_SNAPSHOT_ROWS + ' rows.');
  }

  if (Array.isArray(req.leads) && req.leads.length) {
    var w = writeLeads_(open_(TABS.leads), req.leads, today, by);
    wrote.leadsUpdated = w.updated;
    wrote.leadsAdded = w.added;
  }
  // agenda absent means "leave the tab alone"; an empty list clears it.
  if (Array.isArray(req.agenda)) wrote.agendaRows = writeAgenda_(open_(TABS.agenda), req.agenda);
  if (Array.isArray(req.inboxHandled) && req.inboxHandled.length) {
    wrote.inboxHandled = markInbox_(open_(TABS.inbox), req.inboxHandled, today);
  }
  // The same rule for the snapshot. It comes last and never throws: a Snapshot tab someone has edited must
  // not stop the leads, the agenda or the inbox. What went wrong is said in the answer instead.
  var snapshotProblem;
  if (Array.isArray(req.snapshot)) {
    try {
      wrote.snapshotRows = writeSnapshot_(req.snapshot);
    } catch (err) {
      snapshotProblem = err.code ? err.message : 'The Snapshot tab could not be written.';
    }
  }
  SpreadsheetApp.flush();

  var leads = readLeads_(open_(TABS.leads));
  var inbox = readInbox_(open_(TABS.inbox));
  return {ok: true, version: VERSION, sheet: sheetInfo_(), wrote: wrote, leads: leads.rows, leadsSkipped: leads.skipped,
    inbox: inbox.rows, inboxSkipped: inbox.skipped, snapshotProblem: snapshotProblem};
}

// ---- reading -------------------------------------------------------------

// The app puts the sheet's address in the briefs it writes for assistants, so they know which file to open.
function sheetInfo_() {
  var book = SpreadsheetApp.getActiveSpreadsheet();
  return {name: book.getName(), url: book.getUrl()};
}

function open_(tab) {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(tab.name);
  if (!sheet) throw fail_('layout_changed', 'The ' + tab.name + ' tab is missing.');
  // Display values: every cell is read as the text a person sees, so a date an
  // assistant typed is not turned into a serial number.
  var values = sheet.getDataRange().getDisplayValues();
  if (values.length > MAX_ROWS + 1) throw fail_('too_large', 'The ' + tab.name + ' tab has more than ' + MAX_ROWS + ' rows.');
  var header = (values[0] || []).map(function (h) { return String(h).trim().toLowerCase(); });
  var at = {};
  tab.cols.forEach(function (c) {
    var i = header.indexOf(c[1].toLowerCase());
    if (i < 0) throw fail_('layout_changed', 'The ' + tab.name + ' tab has no "' + c[1] + '" column.');
    at[c[0]] = i;
  });
  return {tab: tab, sheet: sheet, values: values, at: at, width: header.length};
}

function record_(t, row) {
  var rec = {};
  t.tab.cols.forEach(function (c) { rec[c[0]] = String(row[t.at[c[0]]] == null ? '' : row[t.at[c[0]]]).trim(); });
  return rec;
}

function readLeads_(t) {
  var rows = [], skipped = [], seen = {};
  for (var r = 1; r < t.values.length; r++) {
    if (t.values[r].join('').trim() === '') continue;
    var lead = record_(t, t.values[r]);
    var id = normalizeLink_(lead.link);
    var reason = '';
    if (!lead.company) reason = 'Company is empty.';
    else if (!lead.role) reason = 'Role is empty.';
    else if (!id) reason = 'Link is not a web address starting with http:// or https://.';
    else if (seen[id]) reason = 'Same link as row ' + seen[id] + '.';
    var mode = word_(lead.workMode, WORK_MODES);
    var status = word_(lead.status, STATUSES);
    if (!reason && lead.workMode && !mode) reason = 'Work mode is not one of: ' + WORK_MODES.join(', ') + '.';
    if (!reason && lead.status && !status) reason = 'Status is not one of: ' + STATUSES.join(', ') + '.';
    if (reason) { skipped.push({row: r + 1, reason: reason}); continue; }
    seen[id] = r + 1;
    lead.id = id;
    lead.workMode = mode || 'unknown';
    lead.status = status || 'new';
    lead.row = r + 1;
    rows.push(lead);
  }
  return {rows: rows, skipped: skipped};
}

function readInbox_(t) {
  var rows = [], skipped = [];
  for (var r = 1; r < t.values.length; r++) {
    if (t.values[r].join('').trim() === '') continue;
    var item = record_(t, t.values[r]);
    var status = item.status.toLowerCase();
    if (status && status !== 'new') continue;
    if (!item.title) { skipped.push({row: r + 1, reason: 'Title is empty.'}); continue; }
    item.id = inboxId_(item);
    // An unrecognised kind is shown as a note; the title and detail still say what it is.
    item.kind = word_(item.kind, INBOX_KINDS) || 'note';
    item.status = 'new';
    item.row = r + 1;
    rows.push(item);
  }
  return {rows: rows, skipped: skipped};
}

// ---- writing -------------------------------------------------------------

function writeLeads_(t, leads, today, by) {
  var rowOf = {};
  for (var r = 1; r < t.values.length; r++) {
    var id = normalizeLink_(t.values[r][t.at.link]);
    if (id && !rowOf[id]) rowOf[id] = r + 1;
  }
  var updated = 0, appended = [];
  leads.forEach(function (lead) {
    var id = normalizeLink_(lead && lead.link);
    if (!id) return;
    var row = rowOf[id];
    // -1 marks a role appended earlier in this same call: the second copy is dropped.
    if (row === -1) return;
    if (row) {
      // Only the cells the app owns are written, one at a time, so a formula or
      // a longer note an assistant put in another column is left as it is.
      var changed = false;
      ['status', 'note', 'nextDate'].forEach(function (k) {
        if (lead[k] === undefined || lead[k] === null) return;
        var value = text_(lead[k]);
        if (k === 'status' && !word_(value, STATUSES)) return;
        if (String(t.values[row - 1][t.at[k]]).trim() === value) return;
        put_(t, row, k, value);
        changed = true;
      });
      if (changed) {
        put_(t, row, 'updatedOn', today);
        put_(t, row, 'updatedBy', by);
        updated++;
      }
    } else {
      if (!text_(lead.company) || !text_(lead.role)) return;
      var line = [];
      for (var i = 0; i < t.width; i++) line.push('');
      t.tab.cols.forEach(function (c) { line[t.at[c[0]]] = safe_(text_(lead[c[0]])); });
      line[t.at.workMode] = word_(text_(lead.workMode), WORK_MODES) || 'unknown';
      line[t.at.status] = word_(text_(lead.status), STATUSES) || 'new';
      line[t.at.foundOn] = safe_(text_(lead.foundOn) || today);
      line[t.at.updatedOn] = today;
      line[t.at.updatedBy] = safe_(by);
      appended.push(line);
      rowOf[id] = -1;
    }
  });
  if (appended.length) {
    t.sheet.getRange(t.sheet.getLastRow() + 1, 1, appended.length, t.width).setNumberFormat('@').setValues(appended);
  }
  return {updated: updated, added: appended.length};
}

function writeAgenda_(t, items) {
  if (items.length > MAX_ROWS) throw fail_('too_large', 'The agenda has more than ' + MAX_ROWS + ' rows.');
  return replace_(t, items);
}

function writeSnapshot_(items) {
  var book = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = book.getSheetByName(TABS.snapshot.name);
  if (!items.length) return clearSnapshot_(sheet);
  if (!sheet) sheet = book.insertSheet(TABS.snapshot.name);
  if (!sheet.getLastRow()) {
    var header = TABS.snapshot.cols.map(function (c) { return c[1]; });
    sheet.getRange(1, 1, 1, header.length).setNumberFormat('@').setValues([header]);
  }
  return replace_(open_(TABS.snapshot), items);
}

// Emptying has to work on a tab someone has edited, or figures stay that the owner switched off: most of
// the header is enough to know it as Hub's. A tab that is not Hub's is left as it is.
function clearSnapshot_(sheet) {
  if (!sheet || !sheet.getLastRow()) return 0;
  var values = sheet.getDataRange().getDisplayValues();
  var header = values[0].map(function (h) { return String(h).trim().toLowerCase(); });
  var known = TABS.snapshot.cols.filter(function (c) { return header.indexOf(c[1].toLowerCase()) >= 0; }).length;
  if (known < 4) throw fail_('layout_changed', 'The Snapshot tab is not laid out as Hub writes it, so it was left as it is.');
  if (values.length > 1) sheet.getRange(2, 1, values.length - 1, header.length).clearContent();
  return 0;
}

// Every row under the header is replaced by the items.
function replace_(t, items) {
  var last = t.sheet.getLastRow();
  if (last > 1) t.sheet.getRange(2, 1, last - 1, t.width).clearContent();
  if (!items.length) return 0;
  var lines = items.map(function (item) {
    var line = [];
    for (var i = 0; i < t.width; i++) line.push('');
    t.tab.cols.forEach(function (c) { line[t.at[c[0]]] = safe_(text_(item && item[c[0]])); });
    return line;
  });
  t.sheet.getRange(2, 1, lines.length, t.width).setNumberFormat('@').setValues(lines);
  return lines.length;
}

function markInbox_(t, handled, today) {
  var answer = {};
  handled.forEach(function (h) {
    var a = word_(text_(h && h.status), INBOX_ANSWERS);
    if (a && h.id) answer[String(h.id)] = a;
  });
  var count = 0;
  for (var r = 1; r < t.values.length; r++) {
    var item = record_(t, t.values[r]);
    var status = item.status.toLowerCase();
    if (!item.title || (status && status !== 'new')) continue;
    var a = answer[inboxId_(item)];
    if (!a) continue;
    put_(t, r + 1, 'status', a);
    put_(t, r + 1, 'handledOn', today);
    count++;
  }
  return count;
}

function put_(t, row, key, value) {
  t.sheet.getRange(row, t.at[key] + 1).setNumberFormat('@').setValue(safe_(value));
}

// ---- small helpers ---------------------------------------------------------

/**
 * The identity of a role. Two links are the same role when they agree after:
 * trimming; treating http as https; lower-casing the host and dropping a
 * leading "www."; dropping trailing slashes from the path; dropping the
 * fragment; dropping the tracking parameters utm_*, gclid and fbclid; and
 * sorting what is left of the query. Other query parameters are kept because
 * job boards carry the job id there. Gmail is the exception for the fragment:
 * it names the thread there, and a recruiter's email with no posting is linked
 * by its thread. The app uses the same rule.
 */
function normalizeLink_(link) {
  var m = /^https?:\/\/([^\/?#\s]+)([^?#\s]*)(\?[^#\s]*)?(#\S*)?$/i.exec(String(link == null ? '' : link).trim());
  if (!m) return '';
  var host = m[1].toLowerCase().replace(/^www\./, '');
  if (!host) return '';
  var path = m[2].replace(/\/+$/, '');
  var query = (m[3] || '').slice(1).split('&').filter(function (p) {
    return p && !/^(utm_[^=]*|gclid|fbclid)(=|$)/i.test(p);
  }).sort().join('&');
  var thread = host === 'mail.google.com' && m[4] && m[4].length > 1 ? m[4] : '';
  return 'https://' + host + path + (query ? '?' + query : '') + thread;
}

function inboxId_(item) {
  var joined = [item.addedOn, item.addedBy, item.kind, item.title, item.date, item.amount, item.detail, item.link].join('\u241f');
  var bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, joined, Utilities.Charset.UTF_8);
  return bytes.map(function (b) { return ('0' + ((b + 256) % 256).toString(16)).slice(-2); }).join('');
}

function word_(value, allowed) {
  var v = String(value == null ? '' : value).trim().toLowerCase();
  return allowed.indexOf(v) >= 0 ? v : '';
}

function text_(value) {
  if (value === undefined || value === null) return '';
  return String(value).replace(/[\r\n\t]+/g, ' ').trim().slice(0, 2000);
}

// A cell that starts with = + - or @ would be run as a formula by Sheets; the
// leading apostrophe makes it plain text, as typing it in the sheet does.
function safe_(value) {
  return /^[=+\-@]/.test(value) ? "'" + value : value;
}

function fail_(code, message) {
  var err = new Error(message);
  err.code = code;
  return err;
}

function json_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

// ---- sheet menu ------------------------------------------------------------

function onOpen() {
  SpreadsheetApp.getUi().createMenu('Hub ledger')
    .addItem('Connection status', 'hubLedgerStatus')
    .addItem('Allow a phone to connect', 'hubLedgerAllow')
    .addItem('Reset connection', 'hubLedgerReset')
    .addToUi();
}

function hubLedgerStatus() {
  var has = !!PropertiesService.getScriptProperties().getProperty('KEY');
  SpreadsheetApp.getUi().alert(has ? 'An app is connected to this ledger.' : 'No app is connected yet. Paste the web app address into Hub to connect.');
}

function hubLedgerAllow() {
  PropertiesService.getScriptProperties().setProperty('CLAIM_UNTIL', String(Date.now() + CLAIM_MINUTES * 60000));
  SpreadsheetApp.getUi().alert('For ' + CLAIM_MINUTES + ' minutes an app with the web app address can connect. Connect from Hub now.');
}

function hubLedgerReset() {
  var ui = SpreadsheetApp.getUi();
  var answer = ui.alert('Reset connection', 'The connected app will stop syncing until it is connected again. Continue?', ui.ButtonSet.OK_CANCEL);
  if (answer !== ui.Button.OK) return;
  PropertiesService.getScriptProperties().deleteProperty('KEY');
  ui.alert('Done. Choose Allow a phone to connect, then connect again from Hub.');
}
