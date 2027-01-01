import Foundation

/// A text in the system's language. The Chinese text in the code is the key into Localizable.xcstrings;
/// SwiftUI looks up the literals it is given by itself. Only for showing: what is stored or sent keeps the key.
func L(_ key: String, _ values: CVarArg...) -> String {
    let text = NSLocalizedString(key, comment: "")
    return values.isEmpty ? text : String(format: text, arguments: values)
}
