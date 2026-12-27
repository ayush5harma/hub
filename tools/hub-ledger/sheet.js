// An in-memory stand-in for the sheet and the Apps Script services Code.gs uses; shared by test.js, samples.js and serve.js.
const fs = require('fs'), vm = require('vm'), crypto = require('crypto'), assert = require('assert');

class Range {
  constructor(sheet, r, c, nr, nc) { Object.assign(this, {sheet, r, c, nr, nc}); }
  setNumberFormat() { return this; }
  _cell(v) { v = String(v); return v.startsWith("'") ? v.slice(1) : v; } // Sheets strips the apostrophe
  setValue(v) { this.sheet._set(this.r, this.c, this._cell(v)); return this; }
  setValues(rows) {
    assert.strictEqual(rows.length, this.nr); rows.forEach(x => assert.strictEqual(x.length, this.nc));
    rows.forEach((row, i) => row.forEach((v, j) => this.sheet._set(this.r + i, this.c + j, this._cell(v)))); return this;
  }
  clearContent() { for (let i = 0; i < this.nr; i++) for (let j = 0; j < this.nc; j++) this.sheet._set(this.r + i, this.c + j, ''); return this; }
}
class Sheet {
  constructor(rows) { this.rows = rows.map(r => r.slice()); this.writes = 0; }
  _set(r, c, v) { while (this.rows.length < r) this.rows.push([]); const row = this.rows[r - 1]; while (row.length < c) row.push(''); row[c - 1] = v; this.writes++; }
  getLastRow() { let n = this.rows.length; while (n > 0 && this.rows[n - 1].join('') === '') n--; return n; }
  getDataRange() { const n = this.getLastRow(); const w = Math.max(...this.rows.slice(0, n).map(r => r.length)); const rows = this.rows.slice(0, n).map(r => { const x = r.slice(); while (x.length < w) x.push(''); return x; }); return {getDisplayValues: () => rows}; }
  getRange(r, c, nr = 1, nc = 1) { return new Range(this, r, c, nr, nc); }
}
const H = {
  Leads: ['Company', 'Role', 'Pay', 'Work mode', 'Location', 'Link', 'Where found', 'Found on', 'Status', 'Note', 'Next date', 'Updated on', 'Updated by'],
  Agenda: ['Date', 'Time', 'Area', 'Item', 'Status', 'Detail'],
  Inbox: ['Added on', 'Added by', 'Kind', 'Title', 'Date', 'Amount', 'Detail', 'Link', 'Status', 'Handled on'],
  // Not among the tabs a new world has: the script adds it when the phone first sends figures.
  Snapshot: ['Area', 'Section', 'Item', 'Value', 'As of', 'Note'],
};
function world(leads = [], inbox = [], headers = H, uuid = () => crypto.randomUUID()) {
  const sheets = {Leads: new Sheet([headers.Leads, ...leads]), Agenda: new Sheet([headers.Agenda]), Inbox: new Sheet([headers.Inbox, ...inbox])};
  // As just after "Allow a phone to connect" in the sheet menu.
  const props = {CLAIM_UNTIL: String(Date.now() + 600000)}; let locked = 0;
  const ctx = {
    SpreadsheetApp: {getActiveSpreadsheet: () => ({getSheetByName: n => sheets[n] || null,
      insertSheet: n => { assert.ok(!sheets[n], 'insertSheet of a tab that exists'); return (sheets[n] = new Sheet([])); }, getName: () => 'Hub ledger', getUrl: () => 'https://docs.google.com/spreadsheets/d/EXAMPLE/edit'}), flush() {}},
    PropertiesService: {getScriptProperties: () => ({getProperty: k => props[k] || null, setProperty: (k, v) => { props[k] = v; }, deleteProperty: k => { delete props[k]; }})},
    LockService: {getScriptLock: () => ({waitLock() { locked++; }, releaseLock() { locked--; }})},
    Utilities: {getUuid: uuid, DigestAlgorithm: {MD5: 'md5'}, Charset: {UTF_8: 'utf8'},
      computeDigest: (a, s) => Array.from(crypto.createHash('md5').update(s, 'utf8').digest()).map(b => b > 127 ? b - 256 : b)},
    ContentService: {MimeType: {JSON: 'json'}, createTextOutput: s => ({text: s, setMimeType() { return this; }})},
  };
  vm.createContext(ctx); vm.runInContext(fs.readFileSync(__dirname + '/Code.gs', 'utf8'), ctx);
  const post = body => JSON.parse(ctx.doPost({postData: {contents: typeof body === 'string' ? body : JSON.stringify(body)}}).text);
  return {sheets, props, ctx, post, locked: () => locked};
}

module.exports = {H, Sheet, world};
