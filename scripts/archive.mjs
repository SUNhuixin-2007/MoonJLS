#!/usr/bin/env node
// SPDX-License-Identifier: BSD-3-Clause
// Host file access only. The archive, masks, checksums and JPEG-LS run in MoonBit.
import fs from 'node:fs';
import { prepareRemote } from './archive_http.mjs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const project = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const driver = path.join(project,
  'work/archive-upstream-consumer/_build/js/debug/build/cmd/driver/driver.js');
const usage = 'Usage: node scripts/archive.mjs pack MANIFEST.json OUTPUT.mjar\n'
  + '       node scripts/archive.mjs crop INPUT.mjar FRAME X Y WIDTH HEIGHT OUTPUT.json\n'
  + '       node scripts/archive.mjs summarize INPUT.mjar FRAME X Y WIDTH HEIGHT\n'
  + '       node scripts/archive.mjs batch INPUT.mjar REQUESTS.json OUTPUT.jsonl\n'
  + '       node scripts/archive.mjs ranges INPUT.mjar|URL OPTIONS.json OUTPUT.jsonl\n'
  + '       node scripts/archive.mjs temporal INPUT.mjar OPTIONS.json OUTPUT.json\n'
  + '       node scripts/archive.mjs subset INPUT.mjar OPTIONS.json OUTPUT.mjar\n'
  + '       node scripts/archive.mjs inspect INPUT.mjar\n'
  + '       node scripts/archive.mjs verify INPUT.mjar';

function integer(value, name, minimum = 0) {
  if (!Number.isSafeInteger(value) || value < minimum || value > 2147483647) {
    throw new Error(`${name} must be an integer in ${minimum}..2147483647`);
  }
  return value;
}

function argument(value, name, minimum = 0) {
  if (!/^[0-9]+$/.test(value)) throw new Error(name + ' must be a decimal integer');
  return integer(Number(value), name, minimum);
}

function readExact(fd, offset, length) {
  if (!Number.isSafeInteger(length) || length < 0 || length > 16777216) {
    throw new Error('Invalid bounded source read');
  }
  const bytes = Buffer.alloc(length);
  let done = 0;
  while (done < length) {
    const count = fs.readSync(fd, bytes, done, length - done, BigInt(offset) + BigInt(done));
    if (count === 0) throw new Error('Source returned a truncated read');
    done += count;
  }
  return bytes;
}

async function main() {
  const [operation, inputName, ...args] = process.argv.slice(2);
  if (!['pack', 'crop', 'summarize', 'batch', 'ranges', 'temporal', 'subset', 'inspect', 'verify'].includes(operation) || !inputName) throw new Error(usage);
  const remote = operation === 'ranges' && /^https?:\/\//i.test(inputName);
  const input = remote ? inputName : path.resolve(inputName);
  const multiple = ['batch', 'ranges', 'temporal', 'subset'].includes(operation);
  const binary = operation === 'pack' || operation === 'subset';
  const lines = operation === 'batch' || operation === 'ranges';
  let output;
  let request;
  if (operation === 'pack') {
    if (args.length !== 1) throw new Error(usage);
    output = path.resolve(args[0]);
  } else if (operation === 'crop' || operation === 'summarize') {
    if (args.length !== (operation === 'crop' ? 6 : 5)) throw new Error(usage);
    request = { frame: argument(args[0], 'frame'), region: {
      x: argument(args[1], 'x'), y: argument(args[2], 'y'),
      width: argument(args[3], 'width', 1), height: argument(args[4], 'height', 1),
    } };
    if (operation === 'crop') output = path.resolve(args[5]);
  } else if (multiple) {
    if (args.length !== 2) throw new Error(usage);
    output = path.resolve(args[1]);
  } else if (args.length) throw new Error(usage);
  if (output && output.toLowerCase() === input.toLowerCase()) throw new Error('Input and output paths must differ');
  const prepared = spawnSync('python', ['scripts/test_archive_upstream.py', '--prepare-only'],
    { cwd: project, encoding: 'utf8', maxBuffer: 4 * 1024 * 1024 });
  if (prepared.error) throw prepared.error;
  if (prepared.status !== 0) throw new Error(prepared.stderr || prepared.stdout || 'Archive backend build failed');
  const library = await import(pathToFileURL(driver).href);
  const inputs = [];
  let outputFd;
  let created = false;
  let completed = false;
  let hostReads = 0;
  let hostBytes = 0n;
  let written = 0n;
  const host = {
    read() { throw new Error('No archive input was opened'); },
    write(bytes) {
      if (outputFd === undefined || !binary) throw new Error('No archive output was opened');
      let done = 0;
      while (done < bytes.length) {
        const count = fs.writeSync(outputFd, bytes, done, bytes.length - done);
        if (count === 0) throw new Error('Destination returned a short write');
        done += count;
      }
      written += BigInt(done);
      return done;
    },
    result(line) {
      if (outputFd === undefined || !lines) throw new Error('No JSONL output was opened');
      fs.writeFileSync(outputFd, line + '\n', 'utf8');
    },
    tile() { throw new Error('No raw frame inputs were opened'); },
  };
  function openInput(file, expectedSize) {
    const fd = fs.openSync(file, 'r');
    const info = fs.fstatSync(fd, { bigint: true });
    inputs.push({ fd, file, info });
    if (!info.isFile() || (expectedSize !== undefined && info.size !== expectedSize)) {
      throw new Error(`Input file size does not match the declared raster: ${file}`);
    }
    return fd;
  }
  function countedRead(fd, offset, length) {
    const bytes = readExact(fd, offset, length);
    hostReads += 1;
    hostBytes += BigInt(length);
    return bytes;
  }
  try {
    if (operation === 'pack') {
      const manifestFd = openInput(input);
      const manifestSize = fs.fstatSync(manifestFd).size;
      if (manifestSize > 1048576) throw new Error('Manifest exceeds 1 MiB');
      const manifest = JSON.parse(readExact(manifestFd, 0n, manifestSize).toString('utf8'));
      const directory = path.dirname(input);
      const spec = { ...manifest.spec };
      for (const key of ['width', 'height', 'channels', 'bits', 'maximum', 'tile_width', 'tile_height']) {
        spec[key] = integer(spec[key], key, 1);
      }
      if (!Array.isArray(manifest.frames) || manifest.frames.length < 1) throw new Error('Manifest requires frames');
      spec.frames = manifest.frames.length;
      spec.near = integer(spec.near === undefined ? 0 : spec.near, 'near');
      spec.nodata = integer(spec.nodata === undefined ? 65535 : spec.nodata, 'nodata');
      spec.metadata_hex = Buffer.from(JSON.stringify(manifest.metadata ?? {}), 'utf8').toString('hex');
      const pixels = BigInt(spec.width) * BigInt(spec.height);
      const frames = manifest.frames.map(frame => {
        if (!frame || typeof frame.path !== 'string') throw new Error('Every frame requires a raw file path');
        const format = frame.format ?? 'u16le';
        if (!['u8', 'u16le', 'u16be'].includes(format)) throw new Error('Raw format must be u8, u16le or u16be');
        const step = format === 'u8' ? 1 : 2;
        const fd = openInput(path.resolve(directory, frame.path), pixels * BigInt(spec.channels * step));
        const mask = frame.validity === undefined ? undefined
          : openInput(path.resolve(directory, frame.validity), pixels);
        return { fd, mask, format, step };
      });
      host.tile = rawInfo => {
        const info = JSON.parse(rawInfo);
        const frame = frames[info.frame];
        if (!frame) throw new Error('Requested frame does not exist');
        const values = [];
        const valid = [];
        for (let row = 0; row < info.height; row++) {
          const firstPixel = BigInt(info.y + row) * BigInt(spec.width) + BigInt(info.x);
          const data = countedRead(frame.fd, firstPixel * BigInt(spec.channels * frame.step),
            info.width * spec.channels * frame.step);
          for (let at = 0; at < data.length; at += frame.step) {
            values.push(frame.format === 'u8' ? data[at]
              : frame.format === 'u16le' ? data.readUInt16LE(at) : data.readUInt16BE(at));
          }
          const mask = frame.mask === undefined ? undefined : countedRead(frame.mask, firstPixel, info.width);
          for (let x = 0; x < info.width; x++) {
            if (mask && mask[x] !== 0 && mask[x] !== 1) throw new Error('Validity file must contain only 0 or 1');
            valid.push(mask ? mask[x] === 1 : true);
          }
        }
        return JSON.stringify({ values, valid });
      };
      request = { spec, verify_on_write: true };
    } else {
      if (multiple) {
        const queryFd = openInput(path.resolve(args[0]));
        const length = fs.fstatSync(queryFd).size;
        if (length > 1048576) throw new Error('Query options exceed 1 MiB');
        const text = new TextDecoder('utf-8', { fatal: true }).decode(readExact(queryFd, 0n, length));
        // Preserve duplicate keys for the checked MoonBit parser.
        const key = operation === 'batch' ? 'queries' : 'options';
        request = { [key]: text, limits: { max_output_samples: 4194304 } };
      }
      if (remote) {
        const source = await prepareRemote(input, library, request);
        host.read = source.read;
        hostReads = source.reads;
        hostBytes = source.bytes;
        request.size = source.size.toString();
      } else {
        const fd = openInput(input);
        const size = fs.fstatSync(fd, { bigint: true }).size;
        host.read = (offset, length) => {
          const at = BigInt(offset);
          if (at < 0n || at > size || BigInt(length) > size - at) throw new Error('Archive requested a read outside the source');
          return countedRead(fd, at, length);
        };
        request = { ...request, size: size.toString() };
      }
    }
    if (output) { outputFd = fs.openSync(output, 'wx'); created = true; }
    const answer = JSON.parse(library.archive_request(operation, JSON.stringify(request), host));
    if (answer.success !== true) throw new Error(answer.error ?? 'Archive operation failed');
    for (const source of inputs) {
      const now = fs.fstatSync(source.fd, { bigint: true });
      if (now.size !== source.info.size || now.mtimeNs !== source.info.mtimeNs) throw new Error('Source changed during operation');
    }
    if (operation === 'crop' || operation === 'temporal') fs.writeFileSync(outputFd, `${JSON.stringify(answer)}\n`);
    if (outputFd !== undefined) fs.fsyncSync(outputFd);
    completed = true;
    const report = { ...answer, host_reads: hostReads, host_read_bytes: hostBytes.toString() };
    if (operation === 'crop') {
      delete report.values; delete report.valid;
      report.output = output;
    }
    if (operation === 'temporal') {
      for (const key of ['counts', 'first_frames', 'last_frames', 'minimum', 'maximum',
        'sums', 'first_values', 'last_values', 'changes']) delete report[key];
    }
    if (output) report.output = output;
    if (binary) report.host_written_bytes = written.toString();
    if (remote) report.transport = 'http-range';
    process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
  } finally {
    for (const source of inputs) fs.closeSync(source.fd);
    if (outputFd !== undefined) fs.closeSync(outputFd);
    if (created && !completed) fs.unlinkSync(output);
  }
}

main().catch(error => { process.stderr.write(`${error.message}\n`); process.exitCode = 1; });
