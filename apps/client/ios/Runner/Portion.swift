import Foundation

/// Whether an answer brings what [range] asked for, as in `Range`, or the whole file where that is nil. [span] is what the
/// server says in `Content-Range`. A refusal is a file for iOS as well.
func isPortion(_ range: String?, status: Int, span: String?) -> Bool {
  guard let range else { return status == 200 }

  return status == 206 && span?.hasPrefix(range.replacingOccurrences(of: "=", with: " ") + "/") == true
}
