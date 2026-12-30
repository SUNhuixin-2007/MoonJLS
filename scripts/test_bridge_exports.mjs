// SPDX-License-Identifier: BSD-3-Clause
// Test the actual ES module exports, including the generated archive consumer.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const spec = {width: 2, height: 2, channels: 1, bits: 8, maximum: 255, tile_width: 2, tile_height: 2};
const manifest = metadata => JSON.stringify({spec, frames: [{path: 'image.raw'}], metadata});
const nested = n => JSON.parse('['.repeat(n) + '"text"' + ']'.repeat(n));

for (const profile of ['debug', 'release']) {
  const path = '_build/js/' + profile + '/build/cmd/';
  const {process_request} = await import(new URL(path + 'baseline/baseline.js', root));
  const {convert_file} = await import(new URL(path + 'node/node.js', root));
  const {archive_request} = await import(new URL('work/archive-upstream-consumer/' + path + 'driver/driver.js', root));
  const interop = fileURLToPath(new URL(path + 'interop/interop.js', root));
  const archive = text => JSON.parse(archive_request('manifest', text, {}));
  const baseline = text => JSON.parse(process_request('inspect_baseline', text));
  const inspect = text => {
    const result = spawnSync(process.execPath, [interop, 'inspect', text], {encoding: 'utf8'});
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  };

  // The root object consumes one level. Escapes and bracket characters in a
  // JSON string must not consume any part of the remaining 15 levels.
  const valid = manifest(nested(15));
  assert.equal(archive(valid).success, true);
  assert.notEqual(baseline(valid).error, 'invalid baseline request JSON');
  assert.notEqual(inspect(valid).error, 'invalid bridge JSON');
  const note = '\\"]}{{[[\\"'.repeat(64) + '\\';
  assert.equal(JSON.parse(archive(manifest(note)).metadata_json), note);
  for (const text of [manifest(nested(16)), '{"a":0,"\\u0061":1}', '{"x":[1}', '{"broken":"\\']) {
    assert.match(archive(text).error, /invalid request JSON/);
    assert.equal(baseline(text).error, 'invalid baseline request JSON');
    assert.equal(inspect(text).error, 'invalid bridge JSON');
  }
  const invalid = JSON.parse(convert_file({}, '-1', 'inspect', 0, 0, false));
  assert.equal(invalid.success, false);
  assert.match(invalid.error, /file size must be an unsigned decimal/);
  console.log('PASS: JS exports, depth 16/17, escapes, duplicate keys, invalid size (' + profile + ')');
}
