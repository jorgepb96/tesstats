import Foundation

/// Currencies offered in Settings, and the repair of codes typed when the setting was free text.
/// `NumberFormatter` prints "¤" for anything that is not an ISO 4217 code, such as "$" or "US".
enum CurrencyOptions {
    static let suggested = ["EUR", "USD", "GBP", "CAD", "AUD", "CHF", "NOK", "SEK", "DKK"]

    private static let known = Set(Locale.Currency.isoCurrencies.map { $0.identifier.uppercased() })
    private static let dollarCurrencies: Set<String> = ["USD", "CAD", "AUD", "NZD", "MXN", "SGD", "HKD", "TWD"]

    /// A valid ISO code for `raw`: itself when valid, the currency its symbol or country stands
    /// for, or else the device's currency.
    static func normalized(_ raw: String, deviceCurrency: String? = Locale.current.currency?.identifier) -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if known.contains(code) { return code }
        let device = deviceCurrency.map { $0.uppercased() }.flatMap { known.contains($0) ? $0 : nil }
        switch code {
        case "$": return device.flatMap { dollarCurrencies.contains($0) ? $0 : nil } ?? "USD"
        case "US$", "US", "USA", "DOLLAR", "DOLLARS": return "USD"
        case "€", "EURO", "EUROS": return "EUR"
        case "£", "UK": return "GBP"
        case "C$", "CA$": return "CAD"
        case "A$", "AU$": return "AUD"
        default: return device ?? "EUR"
        }
    }

    /// The suggested currencies, then every other current one by code. `selected` is always
    /// included, so the picker never shows an empty value.
    static func all(selected: String) -> [String] {
        suggested + Set(Locale.commonISOCurrencyCodes).union([selected]).subtracting(suggested).sorted()
    }

    static func label(_ code: String, locale: Locale) -> String {
        guard let name = locale.localizedString(forCurrencyCode: code), name != code else { return code }
        return "\(code) · \(name)"
    }
}
