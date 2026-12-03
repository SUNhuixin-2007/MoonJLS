#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Exercise real files through the component-plane CLI, including failures."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def invoke(*args: str, success: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(['node', 'scripts/baseline.mjs', *map(str, args)],
                            cwd=ROOT, capture_output=True, encoding='utf-8', timeout=60)
    assert (result.returncode == 0) == success, (args, result.stdout, result.stderr)
    return result


def main() -> None:
    base = ROOT / 'work/baseline-file-tests'
    base.mkdir(parents=True, exist_ok=True)
    rows = []
    with tempfile.TemporaryDirectory(prefix='files-', dir=base) as temporary:
        directory = Path(temporary)
        request = dict(
            frame=dict(width=7, height=5, bits=12, components=[
                dict(id=17, h=2, v=2), dict(id=23, h=1, v=1), dict(id=255, h=1, v=2)]),
            planes=[dict(width=w, height=h, samples=[(i * 61 + c * 31) % 1001 for i in range(w * h)])
                    for c, (w, h) in enumerate(((7, 5), (4, 3), (4, 5)))],
            scans=[dict(components=[0, 1, 2], interleave=1, preset=dict(maximum=1000), restart='2')],
            deferred_height=True, dimension_bytes=4, dnl_bytes=4, restart_bytes=3,
        )
        source = directory / 'input.json'
        wire = directory / 'encoded.jls'
        output = directory / 'restored.json'
        source.write_text(json.dumps(request), encoding='utf-8')
        invoke('encode', source, wire)
        invoke('decode', wire, output)
        restored = json.loads(output.read_text(encoding='utf-8'))
        assert restored['frame'] == request['frame'] and restored['planes'] == request['planes']
        assert restored['entropy_validated'] is True
        rows.append(dict(case='subsampled-non-full-maxval-restarted-deferred-height', result='PASS'))
        inspected = json.loads(invoke('inspect', wire).stdout)
        assert inspected['frame'] == request['frame'] and inspected['entropy_validated'] is False
        rows.append(dict(case='structural-inspection-does-not-claim-entropy-validation', result='PASS'))
        snapshot = output.read_bytes()
        invoke('decode', wire, output, success=False)
        assert output.read_bytes() == snapshot
        rows.append(dict(case='existing-output-never-overwritten', result='PASS'))
        truncated = directory / 'truncated.jls'
        partial = directory / 'partial.json'
        truncated.write_bytes(wire.read_bytes()[:-3])
        invoke('decode', truncated, partial, success=False)
        assert not partial.exists()
        rows.append(dict(case='truncated-input-leaves-no-partial-output', result='PASS'))

        manifest = json.loads((ROOT / 'fixtures/t87-baseline-syntax/golden.json').read_text(encoding='utf-8'))
        cases = {case['label']: case for case in manifest['cases']}
        for label in ('published-palette-example-h12', 'point-transform-p8-pt3-near1'):
            case = cases[label]
            source = directory / (label + '.jls')
            destination = directory / (label + '.json')
            source.write_bytes(bytes.fromhex(case['wire_hex']))
            invoke('decode', source, destination)
            value = json.loads(destination.read_text(encoding='utf-8'))['planes'][0]
            if 'expected_mapped_hex' in case:
                assert value['entry_width'] == case['table']['width']
                assert value['hex'] == case['expected_mapped_hex']
            else:
                assert value['samples'] == case['expected_samples']
            rows.append(dict(case=label, result='PASS'))
        case = cases['continued-table-and-abbreviated-image']
        tables = directory / 'installed-tables.jls'
        abbreviated = directory / 'abbreviated.jls'
        result_path = directory / 'mapped.json'
        tables.write_bytes(bytes.fromhex(case['table_only_hex']))
        abbreviated.write_bytes(bytes.fromhex(case['abbreviated_hex']))
        invoke('decode', abbreviated, result_path, success=False)
        assert not result_path.exists()
        invoke('decode', abbreviated, result_path, '--table', tables)
        mapped = json.loads(result_path.read_text(encoding='utf-8'))['planes'][0]
        assert mapped['hex'] == case['expected_mapped_hex']
        rows.append(dict(case='continued-table-install-and-abbreviated-file', result='PASS'))
    report = dict(recorded_at=datetime.now(timezone(timedelta(hours=8))).isoformat(),
                  result='PASS', cases=len(rows), results=rows,
                  scope='Actual filesystem/JSON adapter and public MoonBit baseline API; full-image materialization')
    target = ROOT / 'docs/BASELINE_FILE_VALIDATION.json'
    target.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(f"PASS: {len(rows)} baseline file scenarios")


if __name__ == '__main__':
    main()
