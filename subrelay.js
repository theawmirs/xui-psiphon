// Tiny subscription relay: exposes another Railway service's 3x-ui subscription
// on this service's own *.up.railway.app domain.
const http = require('http');
const https = require('https');

const UPSTREAM = process.env.UPSTREAM_HOST;
const PORT = Number(process.env.PORT || 8080);

if (!UPSTREAM) {
  console.error('UPSTREAM_HOST is required');
  process.exit(1);
}

const server = http.createServer((req, res) => {
  if (req.url === '/healthz') {
    res.writeHead(200, { 'content-type': 'text/plain' });
    return res.end('ok');
  }
  const headers = Object.assign({}, req.headers, { host: UPSTREAM });
  const preq = https.request(
    { host: UPSTREAM, port: 443, path: req.url, method: req.method, headers },
    (pres) => {
      res.writeHead(pres.statusCode || 502, pres.headers);
      pres.pipe(res);
    }
  );
  preq.on('error', (e) => {
    console.error('upstream error:', e.message);
    res.writeHead(502, { 'content-type': 'text/plain' });
    res.end('bad gateway');
  });
  req.pipe(preq);
});

server.listen(PORT, () => console.log(`subrelay listening on ${PORT} -> https://${UPSTREAM}`));
