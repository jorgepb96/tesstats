import SwiftUI

/// Draws a `MileageReport` as an A4 PDF. Pages are SwiftUI views rendered straight into a PDF
/// context, so iOS and macOS share one layout and text stays sharp at any size.
@MainActor
enum MileageReportPDF {
    static let pageSize = CGSize(width: 595, height: 842)
    static let firstPageRows = 26
    static let otherPageRows = 34
    /// Height of the totals and signature, counted in rows.
    static let summaryRows = 6

    static func pages(for report: MileageReport) -> [Range<Int>] {
        MileageReport.pages(rowCount: report.rows.count, firstCapacity: firstPageRows,
                            otherCapacity: otherPageRows, summaryRows: summaryRows)
    }

    static func write(report: MileageReport, header: MileageReportHeader) -> URL? {
        let parts = Calendar.current.dateComponents([.year, .month], from: report.month)
        let name = String(format: "tesstats-mileage-%04d-%02d.pdf", parts.year ?? 0, parts.month ?? 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        let pages = pages(for: report)
        for index in pages.indices {
            let page = MileageReportPage(report: report, header: header, range: pages[index],
                                         index: index, count: pages.count)
            ImageRenderer(content: page).render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return url
    }

    /// First page, scaled to the available width.
    static func preview(report: MileageReport, header: MileageReportHeader) -> some View {
        let pages = pages(for: report)
        return GeometryReader { proxy in
            MileageReportPage(report: report, header: header, range: pages[0], index: 0, count: pages.count)
                .scaleEffect(proxy.size.width / pageSize.width, anchor: .topLeading)
        }
        .aspectRatio(pageSize.width / pageSize.height, contentMode: .fit)
        .clipped()
        .accessibilityHidden(true)
    }

    nonisolated static func money(_ value: Decimal, currency: String, locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale).precision(.fractionLength(2)))
    }
    nonisolated static func rate(_ value: Decimal, currency: String, locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale).precision(.fractionLength(2...4)))
    }
    nonisolated static func distance(_ value: Decimal, locale: Locale) -> String {
        value.formatted(.number.locale(locale).precision(.fractionLength(1)))
    }
    nonisolated static func monthTitle(_ month: Date, locale: Locale) -> String {
        let text = month.formatted(Date.FormatStyle(locale: locale).month(.wide).year())
        return text.prefix(1).uppercased(with: locale) + text.dropFirst()
    }
}

/// Fixed black on white: this is paper, so it ignores the app theme and text size.
private struct MileageReportPage: View {
    let report: MileageReport
    let header: MileageReportHeader
    let range: Range<Int>
    let index: Int
    let count: Int

    private let rowHeight: CGFloat = 21
    private let rule = Color(white: 0.8)
    private let secondary = Color(white: 0.4)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if index == 0 { heading }
            if !range.isEmpty { table }
            if index == count - 1 { summary }
            Spacer(minLength: 0)
            footer
        }
        .padding(36)
        .frame(width: MileageReportPDF.pageSize.width, height: MileageReportPDF.pageSize.height, alignment: .topLeading)
        .font(.system(size: 8.5))
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("Mileage report")).font(.system(size: 22, weight: .bold))
            Text(MileageReportPDF.monthTitle(report.month, locale: header.locale))
                .font(.system(size: 13)).foregroundStyle(secondary)
                .padding(.bottom, 12)
            field(L("Driver"), header.driver)
            field(L("Vehicle"), header.vehicle)
            field(L("Number plate"), header.plate)
            field(L("VIN"), header.vin)
            field(L("Trips included"), header.tag)
        }
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(spacing: 0) {
                Text(label).foregroundStyle(secondary).frame(width: 90, alignment: .leading)
                Text(value).lineLimit(1)
            }
            .font(.system(size: 10))
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            columns(L("Date"), L("Time of day"), L("Origin"), L("Destination"), header.distanceUnit, L("Amount"))
                .fontWeight(.semibold)
                .background(Color(white: 0.94))
            ForEach(report.rows[range]) { row in
                columns(row.start.formatted(Date.FormatStyle(locale: header.locale).day(.twoDigits).month(.twoDigits).year()),
                        time(row), row.origin, row.destination,
                        MileageReportPDF.distance(row.distance, locale: header.locale),
                        MileageReportPDF.money(row.amount, currency: header.currency, locale: header.locale))
                    .overlay(alignment: .bottom) { rule.frame(height: 0.5) }
            }
        }
    }

    private func time(_ row: MileageReport.Row) -> String {
        [row.start, row.end].compactMap { $0 }
            .map { $0.formatted(Date.FormatStyle(locale: header.locale).hour().minute()) }
            .joined(separator: "–")
    }

    private func columns(_ date: String, _ time: String, _ origin: String, _ destination: String,
                         _ distance: String, _ amount: String) -> some View {
        HStack(spacing: 0) {
            Text(date).frame(width: 56, alignment: .leading)
            Text(time).frame(width: 86, alignment: .leading)
            Text(origin).padding(.trailing, 6).frame(width: 137, alignment: .leading)
            Text(destination).padding(.trailing, 6).frame(width: 137, alignment: .leading)
            Text(distance).frame(width: 45, alignment: .trailing)
            Text(amount).frame(width: 62, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(height: rowHeight)
    }

    private var summary: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 34) {
                Text(L("Signature")).foregroundStyle(secondary)
                rule.frame(width: 180, height: 0.5)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Text(L("\(report.rows.count) trips · \(MileageReportPDF.distance(report.totalDistance, locale: header.locale)) \(header.distanceUnit)"))
                Text(L("Rate: \(MileageReportPDF.rate(report.rate, currency: header.currency, locale: header.locale)) per \(header.distanceUnit)"))
                    .foregroundStyle(secondary)
                Text(MileageReportPDF.money(report.totalAmount, currency: header.currency, locale: header.locale))
                    .font(.system(size: 17, weight: .bold))
            }
            .font(.system(size: 10))
        }
        .padding(.top, 20)
    }

    private var footer: some View {
        HStack {
            Text(L("Generated with Tesstats from TeslaMate records."))
            Spacer()
            Text("\(index + 1) / \(count)")
        }
        .font(.system(size: 7.5)).foregroundStyle(secondary)
    }
}
