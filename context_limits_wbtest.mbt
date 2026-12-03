///|
test "16-bit adaptive contexts support maximum legal RESET without false overflow" {
  // T.87 A.6/A.7 allow RESET=65535 when MAXVAL=65535. Repeated legal
  // -32768 errors can make A exceed 2^24 before its prescribed halving.
  let regular = RegularContext::new(65536)
  let run0 = RunContext::new(0, 65536)
  let run1 = RunContext::new(1, 65536)
  for _ in 0..<65535 {
    regular.update(-32768, 0, 65535)
    run0.update(-32768, 65535, 65535)
    run1.update(-32768, 65534, 65535)
  }
  assert_eq(regular.n, 32768)
  assert_eq(regular.a, (1024 + 32768 * 65535) >> 1)
  assert_eq(regular.golomb(), 15)
  for run in [run0, run1] {
    assert_eq(run.n, 32768)
    assert_true(run.a > 16777216)
    assert_eq(run.golomb(), 15)
  }
}
