#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Real multi-frame raw files through the upstream-backed archive application."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


def command(*args: object, success: bool = True) -> dict | str:
    result = subprocess.run(['node', 'scripts/archive.mjs', *map(str, args)], cwd=ROOT,
                            capture_output=True, encoding='utf-8', timeout=180)
    assert (result.returncode == 0) == success, (args, result.stdout[-1000:], result.stderr[-2000:])
    return json.loads(result.stdout) if success else result.stderr


def samples(width: int, height: int, channels: int, frame: int, maximum: int) -> list[int]:
    return [((x * 71 + y * 113 + c * 127 + frame * 19) ^ (x * y * 3)) % (maximum + 1)
            for y in range(height) for x in range(width) for c in range(channels)]


def crop_values(values: list[int], validity: list[bool], width: int, channels: int,
                x: int, y: int, w: int, h: int, nodata: int) -> tuple[list[int], list[bool]]:
    output, mask = [], []
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            at = yy * width + xx
            mask.append(validity[at])
            output.extend(values[at * channels:(at + 1) * channels] if validity[at] else [nodata] * channels)
    return output, mask


def run() -> None:
    base = ROOT / 'work/archive-file-tests'
    base.mkdir(parents=True, exist_ok=True)
    results = []
    with tempfile.TemporaryDirectory(prefix='real-files-', dir=base) as temporary:
        directory = Path(temporary)
        width, height, channels, maximum, nodata = 37, 23, 3, 1000, 65535
        frames = []
        original = []
        masks = []
        for f in range(3):
            values = samples(width, height, channels, f, maximum)
            mask = [(i + f * 3) % 17 != 0 for i in range(width * height)]
            # One complete tile is missing and should need no codec or payload I/O.
            if f == 2:
                for y in range(8):
                    for x in range(8): mask[y * width + x] = False
            original.append(values)
            masks.append(mask)
            stored = [v if mask[i // channels] else nodata for i, v in enumerate(values)]
            raw = directory / f'frame-{f}.raw'
            validity = directory / f'frame-{f}.valid'
            raw.write_bytes(struct.pack('<' + 'H' * len(stored), *stored))
            validity.write_bytes(bytes(mask))
            frames.append(dict(path=raw.name, format='u16le', validity=validity.name))
        manifest = dict(spec=dict(width=width, height=height, channels=channels, bits=10,
                                 maximum=maximum, near=3, nodata=nodata, tile_width=8, tile_height=8),
                        metadata=dict(unit='sensor-count', purpose='independent file integration'), frames=frames)
        manifest_path = directory / '输入清单.json'
        manifest_path.write_text(json.dumps(manifest, ensure_ascii=False), encoding='utf-8')
        archive = directory / '采集序列.mjar'
        packed = command('pack', manifest_path, archive)
        assert packed['success'] is True and packed['verified_on_write'] is True
        assert packed['codec'] == 'ZSY2221/moon_jpegls@0.10.1'
        wire = archive.read_bytes()
        assert wire[:8] == b'MJLSAR01' and wire[-40:-32] == b'MJLSEND1'
        assert struct.unpack_from('>I', wire, 60)[0] == zlib.crc32(wire[:60])
        index_offset = struct.unpack_from('>Q', wire, len(wire) - 32)[0]
        count = struct.unpack_from('>I', wire, len(wire) - 24)[0]
        assert count == 45
        assert zlib.crc32(wire[index_offset:-40]) == struct.unpack_from('>I', wire, len(wire) - 8)[0]
        results.append(dict(case='raw-multiframe-rgb-nodata-near3-pack', result='PASS', tiles=count,
                            archive_bytes=len(wire), archive_sha256=hashlib.sha256(wire).hexdigest()))

        report = command('inspect', archive)
        assert report['open_stats']['tiles_decoded'] == 0
        assert int(report['host_read_bytes']) < len(wire)
        results.append(dict(case='inspect-reads-index-without-decoding-payloads', result='PASS'))
        selected = directory / 'roi.json'
        queried = command('crop', archive, 1, 9, 9, 3, 2, selected)
        block = json.loads(selected.read_text(encoding='utf-8'))
        expected, valid = crop_values(original[1], masks[1], width, channels, 9, 9, 3, 2, nodata)
        assert block['valid'] == valid
        assert all((abs(a - b) <= 3 if valid[i // channels] else a == nodata)
                   for i, (a, b) in enumerate(zip(block['values'], expected)))
        assert block['stats']['tiles_selected'] == block['stats']['tiles_decoded'] == 1
        assert int(queried['host_read_bytes']) < len(wire)
        assert queried['host_reads'] == block['stats']['range_reads'] + block['open_stats']['range_reads']
        results.append(dict(case='small-roi-real-range-reads-validity-and-error-bound', result='PASS',
                            selected_tiles=1, total_tiles=count, actual_read_bytes=int(queried['host_read_bytes'])))

        missing = directory / 'missing.json'
        no_data = command('crop', archive, 2, 0, 0, 8, 8, missing)
        block = json.loads(missing.read_text(encoding='utf-8'))
        assert block['values'] == [nodata] * (8 * 8 * channels) and block['valid'] == [False] * 64
        assert block['stats']['range_reads'] == block['stats']['tiles_decoded'] == 0
        results.append(dict(case='all-missing-tile-skips-codec-and-payload', result='PASS'))

        # Compare exact statistics to independently sorted reconstructed
        # values (not original sensor samples, since this archive is near-lossless).
        for frame, x, y, w, h in [(2, 0, 0, 8, 8), (0, 3, 2, 34, 21), (1, 36, 22, 1, 1)]:
            destination = directory / f'comparison-{frame}.json'
            complete = command('crop', archive, frame, x, y, w, h, destination)
            reference = json.loads(destination.read_text(encoding='utf-8'))
            summary = command('summarize', archive, frame, x, y, w, h)
            assert 'values' not in summary and 'valid' not in summary
            assert complete['stats'] == summary['stats']
            assert complete['host_read_bytes'] == summary['host_read_bytes']
            assert summary['valid_pixels'] == str(sum(reference['valid']))
            assert summary['missing_pixels'] == str(w * h - sum(reference['valid']))
            expected_bands = []
            for c in range(channels):
                data = sorted(v for v, ok in zip(reference['values'][c::channels], reference['valid']) if ok)
                def rank(p):
                    return data[(len(data) * p + 99) // 100 - 1] if data else None
                expected_bands.append(dict(min=min(data, default=None), max=max(data, default=None),
                                           sum=str(sum(data)), p50=rank(50), p95=rank(95)))
            assert summary['bands'] == expected_bands
        results.append(dict(case='streamed-exact-bands-equal-sorted-crops-including-missing-and-edge',
                            result='PASS', regions=3))
        command('summarize', archive, 0, 0, 0, 0, 2, success=False)
        command('summarize', archive, 0, 0, 0, width + 1, 2, success=False)

        # Sequential reads share one validated index. Overlap is intentional:
        # reusing a Reader does not implicitly cache decoded tiles.
        jobs = directory / '区域列表.json'
        lines = directory / '连续结果.jsonl'
        roi = dict(frame=1, region=dict(x=9, y=9, width=3, height=2))
        absent = dict(frame=2, region=dict(x=0, y=0, width=8, height=8))
        jobs.write_text(json.dumps([roi, absent, roi]), encoding='utf-8')
        batch = command('batch', archive, jobs, lines)
        records = [json.loads(line) for line in lines.read_text(encoding='utf-8').splitlines()]
        assert batch['queries'] == len(records) == 3
        assert [record['index'] for record in records] == [0, 1, 2]
        assert [record['frame'] for record in records] == [1, 2, 1]
        for record, single in zip(records, [selected, missing, selected]):
            reference = json.loads(single.read_text(encoding='utf-8'))
            assert all(record[k] == reference[k] for k in ('values', 'valid', 'stats', 'width', 'height', 'channels'))
        opened = int(batch['open_stats']['compressed_bytes'])
        reopened = int(queried['host_read_bytes']) * 2 + int(no_data['host_read_bytes'])
        assert reopened - int(batch['host_read_bytes']) == 2 * opened
        assert batch['host_reads'] == batch['open_stats']['range_reads'] + batch['stats']['range_reads']
        assert batch['stats']['tiles_selected'] == 3 and batch['stats']['tiles_decoded'] == 2
        results.append(dict(case='single-reader-streamed-jsonl-compared-with-three-separate-crops', result='PASS',
                            opened_bytes=opened, reopened_bytes=reopened, single_reader_bytes=int(batch['host_read_bytes'])))

        unchanged = lines.read_bytes()
        command('batch', archive, jobs, lines, success=False)
        assert unchanged == lines.read_bytes()
        partial = directory / 'partial.jsonl'
        for bad_queries in ['[]', json.dumps([roi, dict(roi, frame=3)]),
                            json.dumps([roi] * 1025), json.dumps([roi]).replace('"frame":', '"frame":0,"frame":')]:
            jobs.write_text(bad_queries, encoding='utf-8')
            command('batch', archive, jobs, partial, success=False)
            assert not partial.exists()
        results.append(dict(case='batch-no-overwrite-bounds-order-and-duplicate-key-validation', result='PASS'))

        snapshot = selected.read_bytes()
        command('crop', archive, 1, 9, 9, 3, 2, selected, success=False)
        assert selected.read_bytes() == snapshot
        command('pack', manifest_path, archive, success=False)
        assert archive.read_bytes() == wire
        results.append(dict(case='existing-files-are-not-overwritten', result='PASS'))

        damaged = bytearray(wire)
        first = report['entries'][0]
        damaged[int(first['offset'])] ^= 1
        bad = directory / 'one-damaged-tile.mjar'
        bad.write_bytes(damaged)
        assert 'CRC32' in command('summarize', bad, 0, 0, 0, width, height, success=False)
        assert command('summarize', bad, 1, 0, 0, width, height)['success']
        results.append(dict(case='damaged-selected-tile-fails-summary-healthy-frame-still-works', result='PASS'))
        safe = directory / 'unaffected.json'
        command('crop', bad, 1, 9, 9, 3, 2, safe)
        assert json.loads(safe.read_text())['values'] == json.loads(selected.read_text())['values']
        failed = directory / 'corrupt-roi.json'
        error = command('crop', bad, 0, 0, 0, 4, 4, failed, success=False)
        assert 'CRC32' in error and not failed.exists()
        command('verify', bad, success=False)
        results.append(dict(case='unselected-damage-is-isolated-selected-damage-fails-cleanly', result='PASS'))

        jobs.write_text(json.dumps([roi, dict(frame=0, region=dict(x=0, y=0, width=4, height=4))]), encoding='utf-8')
        assert 'CRC32' in command('batch', bad, jobs, partial, success=False)
        assert not partial.exists()
        results.append(dict(case='late-batch-crc-failure-removes-already-written-results', result='PASS'))

        for invalid in ['', '1e0', ' 1', '0x1', '+1', '1.0']:
            assert 'decimal integer' in command('crop', archive, invalid, 9, 9, 3, 2, failed, success=False)
            assert not failed.exists()
        wrong_kind = directory / 'wrong-kind.json'
        for key, value in [('width', str(width)), ('channels', True), ('near', None), ('nodata', False)]:
            wrong_kind.write_text(json.dumps(dict(manifest, spec=dict(manifest['spec'], **{key: value}))), encoding='utf-8')
            assert key + ' must be an integer' in command('pack', wrong_kind, failed, success=False)
            assert not failed.exists()
        results.append(dict(case='strict-manifest-integers-and-decimal-cli-arguments', result='PASS'))

        invalid_mask = directory / frames[0]['validity']
        previous = invalid_mask.read_bytes()
        invalid_mask.write_bytes(bytes([2]) + previous[1:])
        incomplete = directory / 'incomplete.mjar'
        command('pack', manifest_path, incomplete, success=False)
        assert not incomplete.exists()
        invalid_mask.write_bytes(previous)
        verified = command('verify', archive)
        assert verified['stats']['tiles_selected'] == count
        results.append(dict(case='host-input-error-cleans-incomplete-archive-and-complete-verify-passes', result='PASS'))
    report = dict(recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
                  result='PASS', cases=len(results), results=results,
                  codec='unchanged registry dependency ZSY2221/moon_jpegls@0.10.1',
                  scope='Actual raw/validity files and range I/O through the MoonBit archive application')
    (ROOT / 'docs/ARCHIVE_FILE_VALIDATION.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(f'PASS: {len(results)} actual archive file scenarios')


if __name__ == '__main__':
    run()
