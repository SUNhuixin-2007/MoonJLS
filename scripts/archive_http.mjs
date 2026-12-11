// SPDX-License-Identifier: BSD-3-Clause
// Bridge asynchronous HTTP to the synchronous MoonBit Source. The planning
// pass never decodes pixels. It can request only Reader.open's framing reads.
const MAX_REQUEST = 16 * 1024 * 1024;
const MAX_CACHE = 64n * 1024n * 1024n;
const MAX_GETS = 1024;
const key = (offset, length) => String(offset) + '/' + length;
class NeedRange extends Error {
  constructor(offset, length) {
    super('A planned interval is missing');
    this.offset = BigInt(offset);
    this.length = length;
  }
}

export async function prepareRemote(input, library, request) {
  const url = new URL(input);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) {
    throw new Error('Provide an HTTP(S) object URL without user information');
  }
  const cache = new Map();
  let size;
  let tag;
  let bytes = 0n;
  const deadline = Date.now() + 120000;
  async function get(offset, length) {
    const end = offset + BigInt(length) - 1n;
    if (!Number.isSafeInteger(length) || length < 1 || length > MAX_REQUEST ||
        offset < 0n || (size !== undefined && end >= size) ||
        cache.size >= MAX_GETS || bytes + BigInt(length) > MAX_CACHE) {
      throw new Error('HTTP range exceeds object or transfer budget');
    }
    const remaining = deadline - Date.now();
    if (remaining <= 0) throw new Error('HTTP range operation timed out');
    const headers = { Range: 'bytes=' + offset + '-' + end, 'Accept-Encoding': 'identity' };
    if (tag !== undefined) headers['If-Match'] = tag;
    const response = await fetch(url, {
      headers, redirect: 'error', signal: AbortSignal.timeout(Math.min(remaining, 15000)),
    });
    try {
      if (response.status !== 206) throw new Error('Expected HTTP 206, received ' + response.status);
      const current = response.headers.get('etag');
      if (!/^"[\x21\x23-\x7e\x80-\xff]*"$/.test(current ?? '') ||
          (tag !== undefined && current !== tag)) {
        throw new Error('A stable strong ETag is required for range reads');
      }
      const match = /^bytes (\d+)-(\d+)\/(\d+)$/i.exec(response.headers.get('content-range') ?? '');
      if (!match || BigInt(match[1]) !== offset || BigInt(match[2]) !== end ||
          BigInt(match[3]) <= end || BigInt(match[3]) > 1099511627776n ||
          (size !== undefined && BigInt(match[3]) !== size)) {
        throw new Error('Inconsistent HTTP Content-Range');
      }
      const encoding = response.headers.get('content-encoding');
      const declared = response.headers.get('content-length');
      if ((encoding && encoding.toLowerCase() !== 'identity') ||
          (declared !== null && declared !== String(length)) || !response.body) {
        throw new Error('HTTP range encoding or length mismatch');
      }
      // Even chunked responses cannot grow the allocated interval.
      const data = Buffer.alloc(length);
      let used = 0;
      for await (const chunk of response.body) {
        if (chunk.length > length - used) throw new Error('HTTP range too long');
        data.set(chunk, used);
        used += chunk.length;
      }
      if (used !== length) throw new Error('HTTP range too short');
      size = BigInt(match[3]);
      tag = current;
      cache.set(key(offset, length), data);
      bytes += BigInt(used);
    } finally {
      if (response.body && !response.body.locked) await response.body.cancel().catch(() => {});
    }
  }
  function read(offset, length) {
    const found = cache.get(key(offset, length));
    if (found === undefined) throw new NeedRange(offset, length);
    return found;
  }

  // Obtain total size and the object identity with the initial header GET.
  // Replay only this side-effect-free check on each cache miss. The MoonBit
  // reader remains the sole parser for metadata, footer and index offsets.
  await get(0n, 64);
  const inputJson = JSON.stringify({ ...request, size: size.toString() });
  let plan;
  while (true) {
    try {
      const answer = JSON.parse(library.archive_request('plan', inputJson, { read }));
      if (!answer.success) throw new Error(answer.error);
      plan = answer.plan;
      if (!Array.isArray(plan?.ranges) || !/^[0-9]+$/.test(plan.fetched_bytes)) {
        throw new Error('Archive driver returned an invalid range plan');
      }
      break;
    } catch (error) {
      if (!(error instanceof NeedRange) || cache.size >= 5) throw error;
      await get(error.offset, error.length);
    }
  }
  if (cache.size + plan.ranges.length > MAX_GETS || bytes + BigInt(plan.fetched_bytes) > MAX_CACHE) {
    throw new Error('Planned HTTP query exceeds 1024 requests or 64 MiB');
  }
  for (const range of plan.ranges) await get(BigInt(range.offset), range.length);
  return { size, bytes, reads: cache.size, read };
}
