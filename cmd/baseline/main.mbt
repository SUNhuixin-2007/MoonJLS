// SPDX-License-Identifier: BSD-3-Clause

///|
/// JSON is host transport only. All marker, prediction and entropy processing is
/// performed by the shared MoonBit baseline implementation.
#export_name("process_request")
pub fn process_request(operation : String, request : String) -> String {
  guard @bridge.parse(request) is Some(input) else {
    return Json::object({ "error": "invalid baseline request JSON" }).stringify()
  }
  let result = @jls.baseline_bridge(operation, input) catch {
    error => return Json::object({ "error": error.describe() }).stringify()
  }
  result.stringify()
}
