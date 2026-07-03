const h     = require('http');
const fs    = require('fs');
const p     = require('path');
const https = require('https');

const BASE     = p.join(__dirname);
const ENV_FILE = p.join(__dirname, '..', '..', '..', '.env');

function readEnv() {
  try {
    return fs.readFileSync(ENV_FILE, 'utf8').split('\n').reduce((acc, line) => {
      const m = line.match(/^\s*([^#=\s]+)\s*=\s*(.+)\s*$/);
      if (m) acc[m[1].trim()] = m[2].trim();
      return acc;
    }, {});
  } catch(e) { return {}; }
}

function httpsGet(url) {
  return new Promise((resolve, reject) => {
    https.get(url, { headers: { 'User-Agent': 'Mozilla/5.0' } }, res => {
      let data = '';
      res.on('data', c => data += c);
      res.on('end', () => resolve(data));
    }).on('error', reject);
  });
}

function sleep(ms) { return new Promise(r => setTimeout(r, ms)); }

async function fetchIBKRFlex(token, queryId) {
  const sendUrl = 'https://gdcdyn.interactivebrokers.com/Universal/servlet/FlexStatementService.SendRequest?t=' + token + '&q=' + queryId + '&v=3';
  const xml1 = await httpsGet(sendUrl);

  const refMatch = xml1.match(/<ReferenceCode>(\d+)<\/ReferenceCode>/);
  if (!refMatch) {
    const err = xml1.match(/<ErrorMessage>([^<]+)<\/ErrorMessage>/);
    throw new Error('IBKR SendRequest: ' + (err ? err[1] : xml1.substring(0, 300)));
  }
  const refCode = refMatch[1];

  const getUrl = 'https://gdcdyn.interactivebrokers.com/Universal/servlet/FlexStatementService.GetStatement?q=' + refCode + '&t=' + token + '&v=3';
  for (let i = 0; i < 6; i++) {
    await sleep(3000);
    const xml2 = await httpsGet(getUrl);
    if (xml2.includes('<ErrorCode>1012</ErrorCode>')) { console.log('  IBKR: generating... retry ' + (i+1)); continue; }
    if (xml2.includes('<FlexQueryResponse') || xml2.includes('<FlexStatements')) return xml2;
    const err = xml2.match(/<ErrorMessage>([^<]+)<\/ErrorMessage>/);
    throw new Error('IBKR GetStatement: ' + (err ? err[1] : xml2.substring(0, 300)));
  }
  throw new Error('IBKR timeout: le releve prend trop de temps a generer');
}

const MIME = { html: 'text/html', js: 'text/javascript', css: 'text/css', json: 'application/json', xml: 'application/xml' };

h.createServer(async (req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }

  if (req.url === '/api/ibkr-sync') {
    console.log('[IBKR] Sync request received');
    try {
      const env     = readEnv();
      const token   = env['IBKR_FLEX_TOKEN'];
      const queryId = env['IBKR_FLEX_QUERY_ID'];
      if (!token || !queryId) {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: 'IBKR_FLEX_TOKEN ou IBKR_FLEX_QUERY_ID manquant dans .env' }));
        return;
      }
      console.log('[IBKR] Calling Flex Web Service, queryId=' + queryId);
      const xml = await fetchIBKRFlex(token, queryId);
      console.log('[IBKR] Success, ' + xml.length + ' chars');
      res.writeHead(200, { 'Content-Type': 'application/xml; charset=utf-8' });
      res.end(xml);
    } catch(e) {
      console.error('[IBKR] Error:', e.message);
      res.writeHead(500, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: e.message }));
    }
    return;
  }

  const filePath = p.join(BASE, req.url === '/' ? '/index.html' : req.url);
  fs.readFile(filePath, (err, data) => {
    if (err) { res.writeHead(404); res.end('Not found'); return; }
    const ext = filePath.split('.').pop();
    res.writeHead(200, { 'Content-Type': MIME[ext] || 'text/plain' });
    res.end(data);
  });

}).listen(8080, () => {
  console.log('\n  Screener server  ->  http://localhost:8080');
  console.log('  IBKR sync API    ->  http://localhost:8080/api/ibkr-sync\n');
});
