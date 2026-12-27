// Serves Code.gs over an in-memory sheet on 127.0.0.1, to check the Swift side by hand against the real script:
//   node serve.js [port]
//   HUB_LEDGER_URL=http://127.0.0.1:8787/exec swift test --package-path ../../Core --filter LedgerEndToEnd
// Like Google, a POST is answered with a redirect and the body is fetched from there by GET. Invented data only.
const http = require('http');
const {world} = require('./sheet');

const w = world([], [['2026-12-26', 'Duet', 'bill', 'Electricity bill', '2027-01-05', 'Rs 2,340', 'From the board email', 'https://example.com/bill', 'new', '']]);
const answers = new Map();
let served = 0;

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'GET' && url.pathname === '/echo') {
    const body = answers.get(url.searchParams.get('id'));
    answers.delete(url.searchParams.get('id'));
    res.writeHead(body ? 200 : 404, {'Content-Type': 'application/json'});
    return res.end(body || '');
  }
  if (req.method === 'GET') {
    // Not part of the script: lets the check read back what reached the sheet.
    if (url.pathname === '/sheet') {
      res.writeHead(200, {'Content-Type': 'application/json'});
      return res.end(JSON.stringify(Object.fromEntries(Object.entries(w.sheets).map(([name, s]) => [name, s.rows]))));
    }
    res.writeHead(200, {'Content-Type': 'application/json'});
    return res.end(w.ctx.doGet().text);
  }
  let data = '';
  req.setEncoding('utf8');
  req.on('data', chunk => { data += chunk; });
  req.on('end', () => {
    const id = String(++served);
    answers.set(id, w.ctx.doPost({postData: {contents: data}}).text);
    res.writeHead(302, {Location: '/echo?id=' + id});
    res.end();
  });
}).listen(Number(process.argv[2] || 8787), '127.0.0.1', function () {
  console.log('http://127.0.0.1:' + this.address().port + '/exec');
});
