// SPDX-License-Identifier: BSD-3-Clause

///|
/// JSON is host transport only. All marker, prediction and entropy processing is
/// performed by the shared MoonBit baseline implementation.
pub fn process_request(operation : String, request : String) -> String {
  let input = @json.parse(
    request[:],
    max_nesting_depth=16,
    reject_duplicate_keys=true,
  ) catch {
    _ =>
      return Json::object({ "error": "invalid baseline request JSON" }).stringify()
  }
  let result = @jls.baseline_bridge(operation, input) catch {
    error => return Json::object({ "error": error.describe() }).stringify()
  }
  result.stringify()
}
