#!/usr/bin/env node
// SPDX-License-Identifier: BSD-3-Clause
// Filesystem/JSON adapter. The codec and parameter validation run in MoonBit.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const help = 'Usage: node scripts/baseline.mjs encode INPUT.json OUTPUT.jls\n'
  + '       node scripts/baseline.mjs decode INPUT.jls OUTPUT.json [--table TABLES.jls]...\n'
  + '       node scripts/baseline.mjs inspect INPUT.jls [--table TABLES.jls]...';

async function main() {
  const [operation, input, ...args] = process.argv.slice(2);
  if (!['encode', 'decode', 'inspect'].includes(operation) || !input) throw new Error(help);
  const output = operation === 'inspect' ? undefined : args.shift();
  if (operation !== 'inspect' && (!output || output.startsWith('--'))) throw new Error(help);
  const tables = [];
  while (args.length) {
    if (operation === 'encode' || args.shift() !== '--table' || !args.length) throw new Error(help);
    tables.push(args.shift());
  }
  const source = path.resolve(input);
  const destination = output && path.resolve(output);
  if (destination === source) throw new Error('Input and output paths must differ');
  const command = process.platform === 'win32' ? 'moon.exe' : 'moon';
  const build = spawnSync(command, ['build', 'cmd/baseline', '--target', 'js', '--deny-warn'],
    { cwd: root, encoding: 'utf8' });
  if (build.error) throw build.error;
  if (build.status !== 0) throw new Error(build.stderr || build.stdout || 'MoonBit build failed');
  const library = await import(pathToFileURL(path.join(root,
    '_build/js/debug/build/cmd/baseline/baseline.js')).href);
  function readFile(file) {
    const info = fs.statSync(file);
    if (!info.isFile() || info.size > 268435456) throw new Error('Input must be a regular file within the byte budget');
    return fs.readFileSync(file);
  }
  const inputBytes = readFile(source);
  const request = operation === 'encode' ? inputBytes.toString('utf8') : JSON.stringify({
    hex: inputBytes.toString('hex'),
    install_tables: tables.map(file => readFile(path.resolve(file)).toString('hex')),
  });
  const answer = JSON.parse(library.process_request(`${operation}_baseline`, request));
  if (Object.hasOwn(answer, 'error')) throw new Error(answer.error);
  let fd;
  let complete = false;
  try {
    if (destination) {
      const bytes = operation === 'encode' ? Buffer.from(answer.hex, 'hex')
        : Buffer.from(`${JSON.stringify(answer)}\n`);
      fd = fs.openSync(destination, 'wx');
      fs.writeFileSync(fd, bytes);
      fs.fsyncSync(fd);
    }
    complete = true;
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
    if (fd !== undefined && !complete) fs.unlinkSync(destination);
  }
  const report = operation === 'inspect' ? answer : {
    success: true, operation, output: destination,
    representation: operation === 'decode' ? 'component planes; mapped entries are raw bytes' : 'JPEG-LS',
  };
  process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
}

main().catch(error => { process.stderr.write(`${error.message}\n`); process.exitCode = 1; });
