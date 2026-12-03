# Independent T.87 parameter vectors

These 79 project-defined synthetic inputs cover MAXVAL 100/255/1000/65535, NEAR 0/3, RESET 3/31/the legal upper bound, gradient/run/noise patterns, narrow dimensions, grayscale, two/four-component line interleave, and three/four-component sample interleave, and a 320x256 high-RESET 16-bit noise regression. Expected codestreams and all reconstructed samples come from the hash-pinned official T.87 reference; MoonJLS is not used to produce expectations. The original reference software is not redistributed.

Generate privately on Windows: `python scripts/t87_parameter_matrix.py --generate`. Run live bidirectional checks: `python scripts/t87_parameter_matrix.py`. Replay independent incoming vectors in CI: `python scripts/t87_parameter_matrix.py --golden-only`.

RESET 65535 is valid here only for MAXVAL=65535; other upper bounds are max(255, MAXVAL). The old reference decoder requires a single output file for sample interleave: its private P12 carrier contains two samples per position and its private P7 carrier contains four (this P7 is not PAM). All channel counts, dimensions, maxima, raster lengths and samples are checked. The encoder accepts four-component P7 but rejects P12; two-component sample results are therefore reported separately as independently decoded outgoing cases, not bidirectional coverage.

`large-reset-regression-before-fix.json` records the original high-RESET failure, the exact old context source hash (also present at its recorded Git HEAD), and the official input checksum. The current report independently retests both directions for that same input.
