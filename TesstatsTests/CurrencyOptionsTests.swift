import XCTest
@testable import Tesstats

final class CurrencyOptionsTests: XCTestCase {
    func testValidCodesAreKept() {
        XCTAssertEqual(CurrencyOptions.normalized("USD", deviceCurrency: "EUR"), "USD")
        XCTAssertEqual(CurrencyOptions.normalized(" gbp ", deviceCurrency: "EUR"), "GBP")
    }

    func testSymbolsAndCountriesBecomeCodes() {
        for raw in ["$", "US$", "us", "Dollar"] {
            XCTAssertEqual(CurrencyOptions.normalized(raw, deviceCurrency: "EUR"), "USD", raw)
        }
        XCTAssertEqual(CurrencyOptions.normalized("$", deviceCurrency: "CAD"), "CAD")
        XCTAssertEqual(CurrencyOptions.normalized("€", deviceCurrency: "USD"), "EUR")
        XCTAssertEqual(CurrencyOptions.normalized("£", deviceCurrency: "USD"), "GBP")
    }

    func testUnknownOrEmptyUsesDeviceCurrencyThenEuro() {
        XCTAssertEqual(CurrencyOptions.normalized("", deviceCurrency: "USD"), "USD")
        XCTAssertEqual(CurrencyOptions.normalized("??", deviceCurrency: "SEK"), "SEK")
        XCTAssertEqual(CurrencyOptions.normalized("", deviceCurrency: nil), "EUR")
    }

    func testSavedInvalidCodeIsRepairedAndNeverPrintsPlaceholder() throws {
        let config = try JSONDecoder().decode(ServerConfig.self,
                                              from: Data(#"{"currencyCode":"US$","languageCode":"en"}"#.utf8))
        XCTAssertEqual(config.currencyCode, "USD")
        XCTAssertEqual(Units(config: config).money(677.99), "$677.99")
    }

    func testSelectedCurrencyIsAlwaysOfferedExactlyOnce() {
        for code in ["EUR", "JPY", "DEM"] {
            let all = CurrencyOptions.suggested + CurrencyOptions.others(selected: code)
            XCTAssertEqual(all.filter { $0 == code }.count, 1, code)
        }
    }
}
