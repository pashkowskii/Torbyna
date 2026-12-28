import Foundation

extension NSRegularExpression {
    /// A pattern that is written in the code. The tests use all of them, so a mistake cannot reach the user.
    public static func constant(_ pattern: String, options: Options = []) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }
}
