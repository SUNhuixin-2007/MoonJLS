# Mixed explicit and zero/default thresholds

These 12 synthetic cases cover MAXVAL=100/255/65535, NEAR=0/3, and a zero T2 or T3 following an explicit preceding threshold. T.87 C.5 CLAMP uses the actual preceding threshold, so default T2/T3 must remain ordered even when another threshold is explicitly overridden.

Expected entropy and reconstructed samples come from the pinned official T.87 reference. The encoder first writes an explicit resolved threshold; the declared field is changed to zero, and the official decoder separately verifies that this default selector has the same reconstruction. Original reference software is not redistributed, and MoonJLS does not generate the expectations. SHA-256 identifies both the explicit and edited streams.

Generate and verify on Windows: `python scripts/t87_partial_defaults.py --generate`. Replay incoming expectations in CI: `python scripts/t87_partial_defaults.py --golden-only`. Full baseline conformance has separate image, parameter and syntax matrices.
