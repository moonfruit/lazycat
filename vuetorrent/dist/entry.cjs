#!/usr/bin/env node
// LazyCat routes to this process on its own instance loopback. The backend
// serves HTTP exclusively on a Unix socket shared with this instance.
const net = require('node:net');
const socketPath = '/lzcapp/var/vue-network/frontend.sock';
net.createServer(client => {
  const backend = net.createConnection(socketPath);
  client.on('error', () => backend.destroy());
  backend.on('error', () => client.destroy());
  client.on('close', () => backend.destroy());
  backend.on('close', () => client.destroy());
  client.pipe(backend).pipe(client);
}).listen(8090, '127.0.0.1');
