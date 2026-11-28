#!/usr/bin/env node
import { readFile, rm } from 'node:fs/promises';
import { watchFile } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

process.chdir('/app');
process.umask(0o077);
const state = '/run/lzc-vue';
const portsFile = state + '/ports.json';
async function setUpstream() {
  const ports = JSON.parse(await readFile(portsFile, 'utf8'));
  if (!Number.isInteger(ports.web) || ports.web < 1024 || ports.web > 65535)
    throw new Error('Invalid instance WebUI port');
  process.env.QBIT_BASE = 'http://127.0.0.1:' + ports.web;
}
for (;;) {
  try {
    await setUpstream();
    break;
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    await sleep(500);
  }
}
watchFile(portsFile, { interval: 500, persistent: false }, async () => {
  await setUpstream();
});
process.env.PORT = state + '/frontend.sock';
await rm(process.env.PORT, { force: true });
await import('/app/src/index.js');
