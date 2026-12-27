import Foundation

/// Resolves localized UI labels from the `BucksUI` String Catalog (`Resources/Localizable.xcstrings`).
public func bucksL10n(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}
