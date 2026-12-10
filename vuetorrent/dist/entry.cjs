#!/usr/bin/env node
const http = require('node:http');
const httpProxy = require(require.resolve('http-proxy', { paths: ['/app'] }));
const socketPath = '/lzcapp/var/vue-network/frontend.sock';
const owner = process.env.LAZYCAT_APP_DEPLOY_UID;
const domain = process.env.LAZYCAT_APP_DOMAIN?.toLowerCase();
const appId = process.env.LAZYCAT_APP_ID;
const password = process.env.QBIT_PASSWORD_B64;
if (!owner || !domain || !appId || !password) throw new Error('Missing LazyCat instance configuration');
const appHost = 'app.' + appId.toLowerCase() + '.lzcx';
const basic = 'Basic ' + Buffer.concat([Buffer.from('admin:'), Buffer.from(password, 'base64')]).toString('base64');
delete process.env.QBIT_PASSWORD_B64;

const proxy = httpProxy.createProxyServer({ target: { protocol: 'http:', socketPath } });
proxy.on('error', (_err, _req, res) => {
  if (res.headersSent) return res.destroy();
  res.writeHead(502).end();
});
function isDelegated(req) {
  return /^app:\S+$/.test(req.headers['x-hc-source'] || '');
}

proxy.on('proxyRes', (upstream, req, res) => {
  // TLS terminates at LazyCat. Keep the upstream session cookie HTTPS-only.
  const cookies = upstream.headers['set-cookie'];
  if (cookies) {
    upstream.headers['set-cookie'] = cookies.map(cookie =>
      /^QBT_SID_\d+=/.test(cookie) && !/;\s*secure(?:;|$)/i.test(cookie) ? cookie + '; Secure' : cookie);
    upstream.headers['cache-control'] = 'private, no-store';
  }
  // The movie skill expects the legacy login body. Translate only a successful upstream login.
  if (upstream.statusCode === 204 && req.method === 'POST' &&
      req.url.split('?', 1)[0] === '/api/v2/auth/login' && isDelegated(req)) {
    if (cookies) res.setHeader('set-cookie', upstream.headers['set-cookie']);
    res.writeHead(200, { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'private, no-store' });
    res.end('Ok.');
    upstream.resume();
  }
});

http.createServer((req, res) => {
  const headers = req.headers;
  const host = headers.host?.toLowerCase();
  const delegated = isDelegated(req);
  const instanceHost = host === domain || host === domain + ':443';
  const internalHost = delegated && (host === appHost || host === appHost + ':80');
  if (headers['x-hc-user-id'] !== owner || !(instanceHost || internalHost))
    return res.writeHead(403).end();
  if (headers['x-hc-source'] && headers['x-hc-source'] !== 'client' && !delegated)
    return res.writeHead(403).end();
  const path = req.url.split('?', 1)[0];
  if (path.startsWith('/api/') || path.startsWith('/backend/')) {
    const origin = 'https://' + domain;
    const site = headers['sec-fetch-site'];
    if ((headers.origin && headers.origin !== origin) ||
        (headers.referer && !headers.referer.startsWith(origin + '/')) ||
        (site && site !== 'same-origin' && site !== 'none'))
      return res.writeHead(403).end();
  }
  // VueTorrent probes this read-only endpoint before loading any private data.
  // qBittorrent issues its normal HttpOnly session cookie, including on renewal.
  if (!delegated && req.method === 'GET' && path === '/api/v2/app/version') headers.authorization = basic;
  headers.host = domain;
  proxy.web(req, res);
}).listen(8090, '127.0.0.1');
