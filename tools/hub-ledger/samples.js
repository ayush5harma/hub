// Prints one answer of each kind from the real Code.gs, for the Swift decoding tests:
//   node samples.js > ../../Core/Tests/HubCoreTests/Fixtures/ledger-answers.json
// Every company, address and amount is invented.
const {H, world} = require('./sheet');

let n = 0; // fixed "UUIDs", so the output does not change from run to run
const uuid = () => '00000000-0000-4000-8000-' + String(++n).padStart(12, '0');
const lead = (company, link, status, extra = {}) => {
  const row = {Company: company, Role: 'Staff Engineer', Pay: 'Rs 80 lakh', 'Work mode': 'remote', Location: 'India', Link: link,
    'Where found': 'Careers page', 'Found on': '2026-12-25', Status: status, Note: '', 'Next date': '', 'Updated on': '2026-12-25', 'Updated by': 'Duet', ...extra};
  return H.Leads.map(h => row[h]);
};
const inbox = [
  ['2026-12-26', 'Duet', 'bill', 'Electricity bill', '2027-01-05', 'Rs 2,340', 'From the board email', 'https://example.com/bill', 'new', ''],
  ['2026-12-26', 'Muse', 'reminder', 'Renew insurance', 'early January', '', '', '', '', ''],
  ['2026-12-26', 'Duet', 'task', '', '', '', 'no title', '', 'new', ''],
];
const leads = [
  lead('Example Systems', 'https://www.example.com/jobs/1/?utm_source=mail', 'applied', {Note: 'Spoke to the recruiter', 'Next date': '2027-01-12'}),
  lead('Northwind Labs', 'https://northwind.example/careers?id=7', 'phone screen'),
  lead('Contoso', 'https://contoso.example/j/2', '', {'Work mode': ''}),
];
const w = world(leads, inbox, H, uuid);
const out = {};
out.unauthorized = w.post({op: 'ping', key: 'nobody'});
out.claim = w.post({op: 'claim'});
out.already_claimed = w.post({op: 'claim'});
const key = out.claim.key;
out.ping = w.post({op: 'ping', key});
out.sync = w.post({op: 'sync', key, today: '2026-12-26', by: 'Hub'});
out.snapshot = w.post({op: 'sync', key, today: '2026-12-26', by: 'Hub', snapshot: [
  {area: 'Finance', section: 'Bank', item: 'Bank balance', value: 'Rs 1,00,000', asOf: '2026-12-20', note: ''},
  {area: 'Health', section: 'Sprint', item: 'Sprint day', value: '1 of 100', asOf: '2026-12-26', note: ''},
]});
out.bad_request = w.post({op: 'sync', key, today: 'today'});
const broken = world([], [], {...H, Leads: H.Leads.filter(h => h !== 'Status')}, uuid);
out.layout_changed = broken.post({op: 'sync', key: broken.post({op: 'claim'}).key, today: '2026-12-26'});
const big = world(Array.from({length: 2001}, (_, i) => lead('Example', 'https://example.com/jobs/' + i, 'new')), [], H, uuid);
out.too_large = big.post({op: 'sync', key: big.post({op: 'claim'}).key, today: '2026-12-26'});
console.log(JSON.stringify(out, null, 2));
