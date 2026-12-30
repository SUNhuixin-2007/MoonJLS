// SPDX-License-Identifier: BSD-3-Clause

///|
/// Keep the bridge's 16-container ceiling independent of the JSON parser's
/// stack strategy. The parser still owns grammar, escape and duplicate checks.
pub fn parse(input : String, preserve_number_repr~ : Bool = false) -> Json? {
  let mut depth = 0
  let mut quoted = false
  let mut escaped = false
  for c in input {
    if quoted {
      if escaped {
        escaped = false
      } else if c == '\\' {
        escaped = true
      } else if c == '"' {
        quoted = false
      }
    } else {
      match c {
        '"' => quoted = true
        '{' | '[' => {
          depth += 1
          guard depth <= 16 else { return None }
        }
        '}' | ']' => {
          guard depth > 0 else { return None }
          depth -= 1
        }
        _ => ()
      }
    }
  }
  guard !quoted && depth == 0 else { return None }
  let value = @json.parse(
    input[:],
    reject_duplicate_keys=true,
    preserve_number_repr~,
  ) catch {
    _ => return None
  }
  Some(value)
}
