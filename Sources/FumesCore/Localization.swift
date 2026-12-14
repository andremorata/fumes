import Foundation

// O app recebe os .lproj em Contents/Resources. O SwiftPM usa seu próprio bundle.
package let textBundle: Bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module

package func L(_ key: String, _ values: String...) -> String {
    let format = textBundle.localizedString(forKey: key, value: nil, table: nil)
    return values.isEmpty ? format : String(format: format, arguments: values)
}

package func percent(_ value: Double) -> String {
    value.formatted(.percent.scale(1).precision(.fractionLength(0...1)))
}
