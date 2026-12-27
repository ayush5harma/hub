// Runs Code.gs against an in-memory sheet. node test.js
const assert = require('assert');
const {H, world} = require('./sheet');

let n = 0; const t = (name, fn) => { fn(); n++; console.log('ok  ' + name); };
const L = (o = {}) => ['Example Systems', 'Staff Engineer', 'Rs 80 lakh', 'remote', 'India', 'https://example.com/jobs/1', 'Careers page', '2026-12-25', 'new', '', '', '2026-12-25', 'Duet'].map((v, i) => o[i] !== undefined ? o[i] : v);

t('GET says nothing about the sheet', () => { const w = world([L()]); assert.deepStrictEqual(JSON.parse(w.ctx.doGet().text), {ok: true, service: 'hub-ledger', version: 2}); });
t('claim gives a key once, then refuses', () => {
  const w = world(); const a = w.post({op: 'claim'}); assert.ok(a.ok && /^[0-9a-f]{64}$/.test(a.key));
  const b = w.post({op: 'claim'}); assert.strictEqual(b.error, 'already_claimed'); assert.ok(!b.key); assert.strictEqual(w.locked(), 0);
});
t('every other call needs the key', () => {
  const w = world([L()]);
  assert.strictEqual(w.post({op: 'sync', today: '2026-12-25'}).error, 'unauthorized');   // nothing claimed yet
  const {key} = w.post({op: 'claim'});
  for (const k of [undefined, '', 'x', key + 'x', null, 0, {}]) { const r = w.post({op: 'sync', key: k, today: '2026-12-25'}); assert.strictEqual(r.error, 'unauthorized'); assert.ok(!r.leads); }
  assert.deepStrictEqual(w.post({op: 'ping', key}), {ok: true, version: 2, sheet: {name: 'Hub ledger', url: 'https://docs.google.com/spreadsheets/d/EXAMPLE/edit'}}); assert.strictEqual(w.post({op: 'nope', key}).error, 'bad_request');
  assert.strictEqual(w.post('not json').error, 'bad_request'); assert.strictEqual(w.post('null').error, 'bad_request'); assert.strictEqual(w.locked(), 0);
});
t('reset lets a new phone claim', () => { const w = world(); const a = w.post({op: 'claim'}); delete w.props.KEY; w.props.CLAIM_UNTIL = String(Date.now() + 60000); const b = w.post({op: 'claim'}); assert.ok(b.ok && b.key !== a.key); assert.strictEqual(w.post({op: 'ping', key: a.key}).error, 'unauthorized'); });
t('a claim works only just after the sheet menu allows it', () => {
  const w = world(); delete w.props.CLAIM_UNTIL;
  assert.strictEqual(w.post({op: 'claim'}).error, 'not_open'); assert.ok(!w.props.KEY);
  w.props.CLAIM_UNTIL = String(Date.now() - 1);
  assert.strictEqual(w.post({op: 'claim'}).error, 'not_open');
  w.ctx.SpreadsheetApp.getUi = () => ({alert() {}});
  const before = Date.now(); w.ctx.hubLedgerAllow();
  const open = Number(w.props.CLAIM_UNTIL) - before; assert.ok(open > 9 * 60000 && open <= 11 * 60000);
  assert.ok(w.post({op: 'claim'}).ok); assert.ok(!w.props.CLAIM_UNTIL, 'one claim closes it');
});
t('a new row writes no formula in found-on or updated-by', () => {
  const w = world(); const {key} = w.post({op: 'claim'}); const raw = [];
  const range = w.sheets.Leads.getRange.bind(w.sheets.Leads);
  w.sheets.Leads.getRange = (...a) => { const r = range(...a); const set = r.setValues.bind(r); r.setValues = rows => { raw.push(...rows); return set(rows); }; return r; };
  w.post({op: 'sync', key, today: '2026-12-25', by: '=x', leads: [{company: 'Northwind', role: 'Engineer', link: 'https://northwind.example/1', foundOn: '+y'}]});
  assert.strictEqual(raw[0][7], "'+y"); assert.strictEqual(raw[0][12], "'=x");
});
t('pull reads leads and reports rows it cannot read', () => {
  const w = world([L(), L({0: ''}), L({5: 'example.com/x'}), L({5: 'HTTP://www.Example.com/jobs/1/?utm_source=a#top'}), L({5: 'https://example.com/jobs/2', 3: 'Remote', 8: ''}), [], L({5: 'https://example.com/jobs/3', 8: 'phone screen'}), L({5: 'https://example.com/jobs/4', 3: 'wfh'})]);
  const {key} = w.post({op: 'claim'}); const r = w.post({op: 'sync', key, today: '2026-12-25'});
  assert.ok(r.ok); assert.deepStrictEqual(r.leads.map(x => x.id), ['https://example.com/jobs/1', 'https://example.com/jobs/2']);
  assert.strictEqual(r.leads[1].workMode, 'remote'); assert.strictEqual(r.leads[1].status, 'new'); assert.strictEqual(r.leads[1].row, 6);
  assert.deepStrictEqual(r.leadsSkipped.map(s => s.row), [3, 4, 5, 8, 9]);
  assert.match(r.leadsSkipped[2].reason, /Same link as row 2/); assert.match(r.leadsSkipped[3].reason, /Status is not one of/); assert.match(r.leadsSkipped[4].reason, /Work mode is not one of/);
  assert.strictEqual(w.sheets.Leads.writes, 0, 'a pull writes nothing');
});
t('push updates only status, note and next date, and stamps the row', () => {
  const w = world([L({9: 'assistant note'})]); const {key} = w.post({op: 'claim'});
  const r = w.post({op: 'sync', key, today: '2026-12-26', by: 'Hub', leads: [{link: 'http://example.com/jobs/1/', status: 'applied', nextDate: '2027-01-12', company: 'CHANGED', pay: 'CHANGED'}]});
  assert.deepStrictEqual(r.wrote, {leadsUpdated: 1, leadsAdded: 0, agendaRows: null, inboxHandled: 0, snapshotRows: null});
  assert.deepStrictEqual(w.sheets.Leads.rows[1], ['Example Systems', 'Staff Engineer', 'Rs 80 lakh', 'remote', 'India', 'https://example.com/jobs/1', 'Careers page', '2026-12-25', 'applied', 'assistant note', '2027-01-12', '2026-12-26', 'Hub']);
  assert.strictEqual(r.leads[0].status, 'applied');
  const before = w.sheets.Leads.writes; const again = w.post({op: 'sync', key, today: '2026-12-27', leads: [{link: 'https://example.com/jobs/1', status: 'applied', nextDate: '2027-01-12'}]});
  assert.strictEqual(again.wrote.leadsUpdated, 0); assert.strictEqual(w.sheets.Leads.writes, before, 'an unchanged lead is not rewritten'); assert.strictEqual(w.sheets.Leads.rows[1][11], '2026-12-26');
  w.post({op: 'sync', key, today: '2026-12-27', leads: [{link: 'https://example.com/jobs/1', status: 'made up'}]}); assert.strictEqual(w.sheets.Leads.rows[1][8], 'applied', 'an unknown status is not written');
  w.post({op: 'sync', key, today: '2026-12-27', leads: [{link: 'https://example.com/jobs/1', note: ''}]}); assert.strictEqual(w.sheets.Leads.rows[1][9], '', 'an empty note clears the cell');
});
t('push appends a role the sheet does not have, once', () => {
  const w = world([L()]); const {key} = w.post({op: 'claim'});
  const lead = {company: 'Northwind', role: 'Principal Engineer', pay: '=1+1', workMode: 'Hybrid', location: 'Bengaluru', link: 'https://northwind.example/careers?id=7&utm_medium=x', source: 'Email', status: 'shortlisted', note: '+ referral\nfrom a friend'};
  const r = w.post({op: 'sync', key, today: '2026-12-26', leads: [lead, lead, {company: '', role: 'x', link: 'https://a.example/1'}, {company: 'x', role: 'y', link: 'ftp://a.example/1'}, null]});
  assert.strictEqual(r.wrote.leadsAdded, 1); assert.strictEqual(w.sheets.Leads.rows.length, 3);
  assert.deepStrictEqual(w.sheets.Leads.rows[2], ['Northwind', 'Principal Engineer', '=1+1', 'hybrid', 'Bengaluru', 'https://northwind.example/careers?id=7&utm_medium=x', 'Email', '2026-12-26', 'shortlisted', '+ referral from a friend', '', '2026-12-26', 'Hub']);
  assert.strictEqual(r.leads[1].id, 'https://northwind.example/careers?id=7');
  assert.strictEqual(w.post({op: 'sync', key, today: '2026-12-26', leads: [lead]}).wrote.leadsAdded, 0);
});
t('formula-looking text is written with a leading apostrophe', () => { const w = world(); assert.strictEqual(w.ctx.safe_('=IMPORTDATA("x")'), '\'=IMPORTDATA("x")'); assert.strictEqual(w.ctx.safe_('@x'), "'@x"); assert.strictEqual(w.ctx.safe_('Rs 5'), 'Rs 5'); });
t('columns are found by header, in any order; a missing one stops the call', () => {
  const order = [5, 0, 1, 8, 2, 3, 4, 6, 7, 9, 10, 11, 12]; const hdr = order.map(i => H.Leads[i]); const row = order.map(i => L()[i]);
  const w = world([row], [], {...H, Leads: hdr}); const {key} = w.post({op: 'claim'});
  const r = w.post({op: 'sync', key, today: '2026-12-26', leads: [{link: 'https://example.com/jobs/1', status: 'offer'}]}); assert.strictEqual(r.leads[0].company, 'Example Systems'); assert.strictEqual(w.sheets.Leads.rows[1][3], 'offer');
  const w2 = world([L()], [], {...H, Leads: H.Leads.filter(h => h !== 'Status')}); const k2 = w2.post({op: 'claim'}).key; const r2 = w2.post({op: 'sync', key: k2, today: '2026-12-26', leads: [{link: 'https://example.com/jobs/1', note: 'x'}]});
  assert.strictEqual(r2.error, 'layout_changed'); assert.match(r2.message, /"Status"/); assert.strictEqual(w2.sheets.Leads.writes, 0); assert.strictEqual(w2.locked(), 0);
});
t('agenda: absent leaves it, a list replaces it, an empty list clears it', () => {
  const w = world(); const {key} = w.post({op: 'claim'}); const A = w.sheets.Agenda;
  w.post({op: 'sync', key, today: '2026-12-26', agenda: [{date: '2026-12-28', time: '11:00', area: 'Finance', item: 'Pause SIPs', status: 'planned', detail: ''}, {date: '2027-01-08', item: 'FD matures'}, {date: '2027-01-12', item: 'Interview'}]});
  assert.strictEqual(A.getLastRow(), 4); assert.deepStrictEqual(A.rows[2], ['2027-01-08', '', '', 'FD matures', '', '']);
  w.post({op: 'sync', key, today: '2026-12-26'}); assert.strictEqual(A.getLastRow(), 4);
  const r = w.post({op: 'sync', key, today: '2026-12-26', agenda: [{date: '2027-02-01', item: 'One'}]}); assert.strictEqual(r.wrote.agendaRows, 1); assert.strictEqual(A.getLastRow(), 2); assert.deepStrictEqual(A.rows[0], H.Agenda);
  w.post({op: 'sync', key, today: '2026-12-26', agenda: []}); assert.strictEqual(A.getLastRow(), 1);
});
t('inbox: new rows come back with a stable id; handled rows are stamped and not offered again', () => {
  const I = (o = {}) => ['2026-12-26', 'Duet', 'bill', 'Electricity bill', '2027-01-05', 'Rs 2,340', 'From the board email', 'https://example.com/bill', 'new', ''].map((v, i) => o[i] !== undefined ? o[i] : v);
  const w = world([], [I(), I({3: 'Renew insurance', 2: 'reminder', 8: ''}), I({3: ''}), I({3: 'Old', 8: 'taken'})]); const {key} = w.post({op: 'claim'});
  const r = w.post({op: 'sync', key, today: '2026-12-26'}); assert.deepStrictEqual(r.inbox.map(x => [x.title, x.kind, x.row]), [['Electricity bill', 'bill', 2], ['Renew insurance', 'note', 3]]);
  assert.deepStrictEqual(r.inboxSkipped, [{row: 4, reason: 'Title is empty.'}]); assert.match(r.inbox[0].id, /^[0-9a-f]{32}$/); assert.notStrictEqual(r.inbox[0].id, r.inbox[1].id);
  const r2 = w.post({op: 'sync', key, today: '2026-12-27', inboxHandled: [{id: r.inbox[0].id, status: 'taken'}, {id: 'nope', status: 'taken'}, {id: r.inbox[1].id, status: 'deleted'}]});
  assert.strictEqual(r2.wrote.inboxHandled, 1); assert.deepStrictEqual(w.sheets.Inbox.rows[1].slice(8), ['taken', '2026-12-27']); assert.deepStrictEqual(r2.inbox.map(x => x.title), ['Renew insurance']); assert.strictEqual(r2.inbox[0].id, r.inbox[1].id);
});
t('link identity', () => {
  const f = world().ctx.normalizeLink_;
  for (const [a, b] of [['https://example.com/jobs/1', 'https://example.com/jobs/1'], [' HTTP://WWW.Example.com/Jobs/1/ ', 'https://example.com/Jobs/1'], ['https://example.com/j?b=2&a=1&utm_source=x&gclid=1&fbclid=2#frag', 'https://example.com/j?a=1&b=2'], ['https://example.com', 'https://example.com'], ['https://example.com/?', 'https://example.com'], ['https://boards.example.io/acme?gh_jid=123', 'https://boards.example.io/acme?gh_jid=123'], ['example.com/jobs', ''], ['ftp://example.com/x', ''], ['javascript:alert(1)', ''], ['https://exa mple.com/x', ''], ['', ''], [null, ''], ['https://example.com/a?utm=1', 'https://example.com/a?utm=1'], ['https://mail.google.com/mail/u/0/#inbox/AbC123', 'https://mail.google.com/mail/u/0#inbox/AbC123'], ['https://mail.google.com/mail/u/0/#', 'https://mail.google.com/mail/u/0']]) assert.strictEqual(f(a), b, String(a));
});
t('bad input: today must be a date; oversized tabs are refused', () => {
  const w = world(); const {key} = w.post({op: 'claim'}); assert.strictEqual(w.post({op: 'sync', key}).error, 'bad_request'); assert.strictEqual(w.post({op: 'sync', key, today: '26/12/2026'}).error, 'bad_request');
  const big = world(Array.from({length: 2001}, (_, i) => L({5: 'https://example.com/jobs/' + i}))); const k = big.post({op: 'claim'}).key; assert.strictEqual(big.post({op: 'sync', key: k, today: '2026-12-26'}).error, 'too_large');
});
const F = (o = {}) => ({area: 'Finance', section: 'Bank', item: 'Bank balance', value: 'Rs 1,00,000', asOf: '2026-12-20', note: '', ...o});
const claimed = () => { const w = world(); return {w, key: w.post({op: 'claim'}).key}; };
const send = (w, key, extra) => w.post({op: 'sync', key, today: '2026-12-26', ...extra});
t('snapshot: the tab is created with its header, replaced, cleared, and left alone by a request without it', () => {
  const {w, key} = claimed();
  assert.strictEqual(send(w, key, {}).wrote.snapshotRows, null); assert.ok(!w.sheets.Snapshot, 'an older request adds no tab');
  assert.strictEqual(send(w, key, {snapshot: []}).wrote.snapshotRows, 0); assert.ok(!w.sheets.Snapshot, 'nothing to clear adds no tab');
  assert.strictEqual(send(w, key, {snapshot: [F(), F({item: 'Reserve floor'}), F({section: 'Tax'})]}).wrote.snapshotRows, 3);
  const S = w.sheets.Snapshot; assert.deepStrictEqual(S.rows[0], H.Snapshot);
  assert.deepStrictEqual(S.rows[1], ['Finance', 'Bank', 'Bank balance', 'Rs 1,00,000', '2026-12-20', '']);
  assert.strictEqual(send(w, key, {snapshot: [F({value: 'Rs 2'})]}).wrote.snapshotRows, 1); assert.strictEqual(S.getLastRow(), 2); assert.strictEqual(S.rows[1][3], 'Rs 2');
  const writes = S.writes; assert.strictEqual(send(w, key, {agenda: []}).wrote.snapshotRows, null); assert.strictEqual(S.writes, writes);
  assert.strictEqual(send(w, key, {snapshot: []}).wrote.snapshotRows, 0); assert.strictEqual(S.getLastRow(), 1); assert.deepStrictEqual(S.rows[0], H.Snapshot);
});
t('snapshot: a blank tab of that name gets the header; one with other columns is not touched and stops nothing else', () => {
  const {w, key} = claimed(); w.ctx.SpreadsheetApp.getActiveSpreadsheet().insertSheet('Snapshot');
  assert.strictEqual(send(w, key, {snapshot: [F()]}).wrote.snapshotRows, 1); assert.deepStrictEqual(w.sheets.Snapshot.rows[0], H.Snapshot);
  w.sheets.Snapshot.rows = [['My', 'Notes'], ['a', 'b']];
  for (const snapshot of [[F()], []]) {
    const writes = w.sheets.Agenda.writes, r = send(w, key, {snapshot: snapshot, agenda: [{date: '2026-12-28', item: 'x'}]});
    assert.strictEqual(r.ok, true); assert.strictEqual(r.wrote.snapshotRows, null); assert.strictEqual(r.wrote.agendaRows, 1);
    assert.ok(w.sheets.Agenda.writes > writes); assert.ok(Array.isArray(r.leads) && Array.isArray(r.inbox));
    assert.match(r.snapshotProblem, /Snapshot/); assert.deepStrictEqual(w.sheets.Snapshot.rows, [['My', 'Notes'], ['a', 'b']]);
  }
});
t('snapshot: a renamed column stops the writing, said in the answer, and never the emptying', () => {
  const {w, key} = claimed(); send(w, key, {snapshot: [F(), F({item: 'Reserve floor'})]});
  const S = w.sheets.Snapshot; S.rows[0][3] = 'Amount';
  const refused = send(w, key, {snapshot: [F()]});
  assert.strictEqual(refused.wrote.snapshotRows, null); assert.match(refused.snapshotProblem, /"Value"/); assert.strictEqual(S.getLastRow(), 3);
  const cleared = send(w, key, {snapshot: []});
  assert.strictEqual(cleared.wrote.snapshotRows, 0); assert.strictEqual(cleared.snapshotProblem, undefined);
  assert.strictEqual(S.getLastRow(), 1); assert.strictEqual(S.rows[0][3], 'Amount');
});
t('snapshot: a tab that cannot be written stops nothing else', () => {
  const {w, key} = claimed(); send(w, key, {snapshot: [F()]});
  w.sheets.Snapshot.getRange = () => { throw new Error('protected'); };
  const r = send(w, key, {snapshot: [F()], inboxHandled: [], agenda: [{date: '2026-12-28', item: 'x'}]});
  assert.strictEqual(r.ok, true); assert.strictEqual(r.wrote.agendaRows, 1); assert.strictEqual(r.wrote.snapshotRows, null);
  assert.ok(r.snapshotProblem);
});
t('snapshot: formula-looking text is written as text', () => {
  const {w, key} = claimed(); send(w, key, {snapshot: [F()]}); const raw = [];
  const range = w.sheets.Snapshot.getRange.bind(w.sheets.Snapshot);
  w.sheets.Snapshot.getRange = (...a) => { const r = range(...a); const set = r.setValues.bind(r); r.setValues = rows => { raw.push(...rows); return set(rows); }; return r; };
  send(w, key, {snapshot: [{area: '=a', section: '+b', item: '-c', value: '@d', asOf: '=e', note: 'x\n' + 'y'.repeat(3000)}]});
  assert.deepStrictEqual(Array.from(raw[0]).slice(0, 5), ["'=a", "'+b", "'-c", "'@d", "'=e"]); assert.strictEqual(raw[0][5].length, 2000);
});
t('snapshot: more than 200 rows is refused and nothing is written', () => {
  const {w, key} = claimed(); const many = Array.from({length: 201}, () => F());
  const r = send(w, key, {snapshot: many, agenda: [{date: '2026-12-28', item: 'x'}]});
  assert.strictEqual(r.error, 'too_large'); assert.ok(!w.sheets.Snapshot); assert.strictEqual(w.sheets.Agenda.writes, 0); assert.strictEqual(w.locked(), 0);
  assert.strictEqual(send(w, key, {snapshot: many.slice(1)}).wrote.snapshotRows, 200);
});
console.log(n + ' tests passed');
