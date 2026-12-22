import SwiftUI

// MARK: - Country chip

/// A country's flag and name as a flat capsule inside the hero lens (a second glass layer
/// there would read as a box in a box). Clicking it opens a searchable list. The caption
/// ("First country") is spoken, not shown: the layout already says which side is which.
struct CountryChip: View {
    let country: Country
    let caption: String
    let comparison: CountryComparison
    let onPick: (String) -> Void

    @State private var isOpen = false
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 10) {
                FlagBadge(flag: country.flag, size: 28)
                Text(country.localizedName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Theme.inkTertiary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.leading, 7)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(hover || isOpen ? 0.13 : 0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hover = $0 }
        .animation(reduceMotion ? nil : CompareMotion.hover, value: hover)
        .animation(reduceMotion ? nil : CompareMotion.hover, value: isOpen)
        .help(tr("compare.change"))
        .accessibilityLabel("\(caption): \(country.localizedName)")
        .accessibilityHint(tr("compare.change"))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            CountryPickerList(selectedISO: country.iso, comparison: comparison) { iso in
                isOpen = false
                onPick(iso)
            }
        }
    }
}

/// A country's colour dot, as used in legends across the app.
struct SeriesKey: View {
    let tint: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Picker list

/// Searchable list of every country with its rate in the comparison year.
private struct CountryPickerList: View {
    let selectedISO: String
    let comparison: CountryComparison
    let onPick: (String) -> Void

    @State private var query = ""
    @State private var hoveredISO: String?
    @FocusState private var isSearchFocused: Bool

    private var matches: [Country] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = comparison.world.countries.sorted {
            $0.localizedName.localizedCompare($1.localizedName) == .orderedAscending
        }
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.localizedName.lowercased().contains(q) || $0.name.lowercased().contains(q) || $0.iso.lowercased() == q
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
                TextField("", text: $query, prompt: Text(tr("compare.search")).foregroundStyle(Theme.inkTertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($isSearchFocused)
                    .onSubmit {
                        if let first = matches.first { onPick(first.iso) }
                    }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(Theme.fill))

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(matches) { c in row(c) }
                    if matches.isEmpty {
                        Text(tr("compare.noMatch"))
                            .font(Theme.Typeface.callout)
                            .foregroundStyle(Theme.inkTertiary)
                            .padding(.top, 24)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .scrollEdgeFade(top: 4, bottom: 10)
        }
        .padding(10)
        .frame(width: 300, height: 400)
        .environment(\.colorScheme, .dark)
        .onAppear { isSearchFocused = true }
    }

    private func row(_ c: Country) -> some View {
        let selected = c.iso == selectedISO
        let rate = comparison.rate(c)
        return Button { onPick(c.iso) } label: {
            HStack(spacing: 9) {
                FlagBadge(flag: c.flag, size: 22)
                Text(c.localizedName)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.black : Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(rate.map { Fmt.number($0, digits: 1) } ?? "—")
                    .font(Theme.Typeface.metric(11.5, weight: .medium))
                    .foregroundStyle(selected ? Color.black.opacity(0.6) : Theme.inkTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.94) : Color.white.opacity(hoveredISO == c.iso ? 0.08 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredISO = $0 ? c.iso : (hoveredISO == c.iso ? nil : hoveredISO) }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
