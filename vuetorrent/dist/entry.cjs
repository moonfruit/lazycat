#!/usr/bin/env node
const http = require('node:http');
const httpProxy = require(require.resolve('http-proxy', { paths: ['/app'] }));
const socketPath = '/lzcapp/var/vue-network/frontend.sock';
const owner = process.env.LAZYCAT_APP_DEPLOY_UID;
const domain = process.env.LAZYCAT_APP_DOMAIN?.toLowerCase();
const password = process.env.QBIT_PASSWORD_B64;
if (!owner || !domain || !password) throw new Error('Missing LazyCat instance configuration');
const basic = 'Basic ' + Buffer.concat([Buffer.from('admin:'), Buffer.from(password, 'base64')]).toString('base64');
delete process.env.QBIT_PASSWORD_B64;

const proxy = httpProxy.createProxyServer({ target: { protocol: 'http:', socketPath } });
proxy.on('error', (_err, _req, res) => {
  if (res.headersSent) return res.destroy();
  res.writeHead(502).end();
});
proxy.on('proxyRes', upstream => {
  // TLS terminates at LazyCat. Keep the upstream session cookie HTTPS-only.
  const cookies = upstream.headers['set-cookie'];
  if (cookies) {
    upstream.headers['set-cookie'] = cookies.map(cookie =>
      /^QBT_SID_\d+=/.test(cookie) && !/;\s*secure(?:;|$)/i.test(cookie) ? cookie + '; Secure' : cookie);
    upstream.headers['cache-control'] = 'private, no-store';
  }
});

http.createServer((req, res) => {
  const headers = req.headers;
  const host = headers.host?.toLowerCase();
  if (headers['x-hc-user-id'] !== owner || (host !== domain && host !== domain + ':443'))
    return res.writeHead(403).end();
  if (headers['x-hc-source'] && headers['x-hc-source'] !== 'client')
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
  if (req.method === 'GET' && path === '/api/v2/app/version') headers.authorization = basic;
  headers.host = domain;
  proxy.web(req, res);
}).listen(8090, '127.0.0.1');
