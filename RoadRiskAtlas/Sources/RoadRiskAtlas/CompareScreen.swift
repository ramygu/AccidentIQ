import SwiftUI

// MARK: - Country comparison
//
// Two countries on the WHO road-death series, laid out like Apple's product comparison
// pages: one hero lens with both countries facing each other, a short side-by-side list,
// then the trend. Chrome stays monochrome Liquid Glass; each country owns one data hue
// (cyan for the first, violet for the second, the app's comparison pair).

/// The comparison screen's whole motion vocabulary. Only the hero's figures and the year
/// move, all on one short curve; charts, lists and layout update in place, so changing a
/// country or the year never sets the page moving. Hover feedback is a quick fade.
enum CompareMotion {
    static let value = Animation.snappy(duration: 0.25)
    static let hover = Animation.easeOut(duration: 0.15)
}

extension Notification.Name {
    /// Posted by `--snapshot` with a section id from `CompareScreen.snapshotSections`.
    static let compareScrollTo = Notification.Name("CompareScreen.scrollTo")
}

struct CompareScreen: View {
    @EnvironmentObject var app: AppState

    /// Section anchors the snapshot mode scrolls to, so every chart gets captured.
    static let snapshotSections = ["trend"]

    var body: some View {
        ZStack {
            ScreenBackground()
            if let cmp = app.comparison {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                            header(cmp)
                            CompareHero(comparison: cmp)
                            CompareTapeCard(comparison: cmp)
                            CompareTrendCard(comparison: cmp, onSelectYear: selectYear)
                                .id("trend")
                        }
                        .padding(.horizontal, 26)
                        .padding(.top, 38)
                        .padding(.bottom, 34)
                    }
                    .scrollIndicators(.never)
                    .onReceive(NotificationCenter.default.publisher(for: .compareScrollTo)) { note in
                        guard let id = note.object as? String else { return }
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            } else {
                ProgressView().controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func selectYear(_ year: Int) {
        guard let index = app.years.firstIndex(of: year) else { return }
        app.compareYearIndex = index
    }

    private func header(_ cmp: CountryComparison) -> some View {
        ScreenHeader(title: tr("compare.title")) {
            Text(tr("compare.subtitle"))
                .font(Theme.Typeface.body)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        } trailing: {
            CompareYearStepper(index: $app.compareYearIndex, years: cmp.years)
        }
    }
}

// MARK: - Year

/// The comparison year as one figure between two chevrons in a glass capsule, like the
/// date steppers in Calendar. Holding a chevron keeps stepping; time reads left to right
/// in both languages, as on every axis in the app.
struct CompareYearStepper: View {
    @Binding var index: Int
    let years: [Int]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var year: String { years.indices.contains(index) ? String(years[index]) : "—" }

    var body: some View {
        HStack(spacing: 0) {
            chevron("chevron.left", help: tr("compare.prevYear"), enabled: index > 0) { step(-1) }
            Text(year)
                .font(Theme.Typeface.metric(20, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(index)))
                .animation(reduceMotion ? nil : CompareMotion.value, value: index)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 64)
            chevron("chevron.right", help: tr("compare.nextYear"), enabled: index < years.count - 1) { step(1) }
        }
        .padding(3)
        .nativeLiquidGlass(variant: .regular, in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("compare.year"))
        .accessibilityValue(year)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard years.indices.contains(next) else { return }
        index = next
    }

    private func chevron(_ icon: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        ControlGroupButton(icon: icon, help: help, action: action)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.3)
            .buttonRepeatBehavior(.enabled)
    }
}
