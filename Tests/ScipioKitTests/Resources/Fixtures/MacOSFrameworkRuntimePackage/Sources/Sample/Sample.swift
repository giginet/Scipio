import Foundation
import Helper

public func answer() -> Int { Int(helperValue()) }

public func resourceMessage() -> String {
    let url = Bundle.module.url(forResource: "message", withExtension: "txt")!
    return try! String(contentsOf: url, encoding: .utf8)
}
