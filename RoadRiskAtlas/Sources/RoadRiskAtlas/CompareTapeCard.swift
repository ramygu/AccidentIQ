import SwiftUI

// MARK: - Side by side

/// The two countries' key figures in one list, like Apple's product comparison pages: the
/// first country's value on the leading edge, the second's on the trailing edge, and what
/// the row measures centred between them.
struct CompareTapeCard: View {
    let comparison: CountryComparison

    var body: some View {
        let cmp = comparison
        let latest = cmp.world.latestYear
        // WHO publishes the split by sex for its latest year only.
        let sexNote = cmp.year == latest ? nil : String(latest)

        GlassSection(title: tr("compare.facts.title"),
                     subtitle: String(format: tr("compare.facts.subtitle"), String(cmp.year))) {
            VStack(spacing: 0) {
                FactHeader(comparison: cmp)
                    .padding(.bottom, 6)
                row(String(format: tr("compare.facts.rank"), cmp.rankedCount), note: tr("compare.tape.rankNote"),
                    a: FactValue.rank(cmp.rank(cmp.a)), b: FactValue.rank(cmp.rank(cmp.b)))
                row(tr("compare.stat.vsWorld"),
                    a: FactValue.change(vsWorld(cmp.a)), b: FactValue.change(vsWorld(cmp.b)))
                row(String(format: tr("compare.tape.change"), String(cmp.firstYear)),
                    a: FactValue.change(cmp.change(cmp.a)), b: FactValue.change(cmp.change(cmp.b)))
                row(tr("compare.tape.deaths"),
                    a: FactValue.number(cmp.deaths(cmp.a), digits: 0), b: FactValue.number(cmp.deaths(cmp.b), digits: 0))
                row(tr("compare.facts.men"), note: sexNote,
                    a: FactValue.number(cmp.a.male, digits: 1), b: FactValue.number(cmp.b.male, digits: 1))
                row(tr("compare.facts.women"), note: sexNote,
                    a: FactValue.number(cmp.a.female, digits: 1), b: FactValue.number(cmp.b.female, digits: 1))
            }
        }
    }

    /// The country's rate against the world average that year, as a fraction.
    private func vsWorld(_ c: Country) -> Double? {
        guard let rate = comparison.rate(c), let world = comparison.worldRate, world > 0 else { return nil }
        return (rate - world) / world
    }

    private func row(_ label: String, note: String? = nil, a: FactValue, b: FactValue) -> some View {
        VStack(spacing: 0) {
            ListDivider(inset: 0)
            HStack(alignment: .center, spacing: 12) {
                a.frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 1) {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    if let note {
                        Text(note)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .fixedSize()
                b.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Both countries' flags and names over their columns, so the list reads on its own.
private struct FactHeader: View {
    let comparison: CountryComparison

    var body: some View {
        HStack(spacing: 12) {
            key(comparison.a, series: CompareSeries.a)
            Spacer(minLength: 12)
            key(comparison.b, series: CompareSeries.b)
        }
    }

    private func key(_ c: Country, series: String) -> some View {
        HStack(spacing: 7) {
            FlagBadge(flag: c.flag, size: 20)
            Text(c.localizedName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            SeriesKey(tint: CompareSeries.tint(series), size: 7)
        }
    }
}

/// One figure in the list: a plain number, a world rank, or a change where falling is good
/// news (green, down arrow) and rising is bad news (red, up arrow).
private struct FactValue: View {
    enum Kind {
        case number(Double?, digits: Int)
        case rank(Int?)
        case change(Double?)
    }

    let kind: Kind

    static func number(_ v: Double?, digits: Int) -> FactValue { FactValue(kind: .number(v, digits: digits)) }
    static func rank(_ r: Int?) -> FactValue { FactValue(kind: .rank(r)) }
    static func change(_ c: Double?) -> FactValue { FactValue(kind: .change(c)) }

    /// Below this a relative difference reads as level.
    private static let level = 0.005

    var body: some View {
        switch kind {
        case .number(let v, let digits):
            figure(v.map { Fmt.number($0, digits: digits) })
        case .rank(let r):
            figure(r.map { "#\($0)" })
        case .change(let c):
            if let c {
                let isLevel = abs(c) < Self.level
                HStack(spacing: 4) {
                    Image(systemName: isLevel ? "equal" : (c < 0 ? "arrow.down.right" : "arrow.up.right"))
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(isLevel ? Theme.inkSecondary : (c < 0 ? Theme.green : Theme.red))
                    figure(Fmt.signedPercent(c * 100))
                }
                .environment(\.layoutDirection, .leftToRight)
            } else {
                figure(nil)
            }
        }
    }

    private func figure(_ text: String?) -> some View {
        Text(text ?? "—")
            .font(Theme.Typeface.metric(17, weight: .semibold))
            .foregroundStyle(text == nil ? Theme.inkTertiary : Theme.ink)
            .lineLimit(1)
            .environment(\.layoutDirection, .leftToRight)
    }
}
