'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const net = require('node:net');
const crypto = require('node:crypto');
const active = new Set();

function failed(code) {
  // Signals and common shell cancellation statuses must not count as a failed build.
  return Number.isInteger(code) && code > 0 && code < 128;
}

function signal() {
  const dir = path.join(os.tmpdir(), 'voicebar-vscode');
  try {
    fs.mkdirSync(dir, {mode: 0o700, recursive: true});
    const info = fs.lstatSync(dir);
    if (!info.isDirectory() || info.uid !== process.getuid() || (info.mode & 0o077)) return;
    const name = path.join(dir, crypto.randomBytes(8).toString('hex'));
    const server = net.createServer(client => setTimeout(() => client.destroy(), 300));
    const stop = () => {
      clearTimeout(timer);
      active.delete(stop);
      if (server.listening) server.close();
    };
    const timer = setTimeout(stop, 1600);
    active.add(stop);
    server.once('error', stop);
    server.listen(name);
    server.unref();
  } catch {
    // A local sound must never affect the task or its output.
  }
}

function activate(context) {
  const vscode = require('vscode');
  if (process.platform !== 'darwin') return;
  context.subscriptions.push(vscode.tasks.onDidEndTaskProcess(event => {
    if (vscode.workspace.isTrusted && failed(event.exitCode)) signal();
  }));
}
function deactivate() { for (const stop of active) stop(); }
module.exports = {activate, deactivate, failed};
