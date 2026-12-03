import SwiftUI

/// The Dates tab: the year and month filters over the days they leave.
struct DatesTabView: View {
    @Environment(TimelineStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            SidebarHeader { dateFilters }
            datesList
        }
    }

    private var dateFilters: some View {
        // Explicit halves — bordered menus on macOS ignore maxWidth and stay
        // title-sized, so GeometryReader is what makes the two match.
        GeometryReader { geo in
            let half = max(0, (geo.size.width - 8) / 2)
            HStack(spacing: 8) {
                filterMenu(
                    "Year",
                    caption: store.filterYear == 0 ? "All years" : String(store.filterYear),
                    selection: Bindable(store).filterYear
                ) {
                    Text("All years").tag(0)
                    ForEach(store.availableYears, id: \.self) { year in
                        Text(String(year)).tag(year)
                    }
                }
                .frame(width: half, height: SidebarFieldMetrics.height)

                filterMenu(
                    "Month",
                    caption: store.filterMonth == 0 ? "All months" : Self.monthName(store.filterMonth),
                    selection: Bindable(store).filterMonth
                ) {
                    Text("All months").tag(0)
                    ForEach(store.availableMonths, id: \.self) { month in
                        Text(Self.monthName(month)).tag(month)
                    }
                }
                .frame(width: half, height: SidebarFieldMetrics.height)
            }
        }
        .frame(height: SidebarFieldMetrics.height)
        .onChange(of: store.filterYear) { _, _ in
            store.clampDateFilters()
        }
        .onChange(of: store.filterMonth) { _, _ in
            store.clampDateFilters()
        }
    }

    private func filterMenu<Content: View>(
        _ title: String,
        caption: String,
        selection: Binding<Int>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Menu {
            Picker(title, selection: selection) {
                content()
            }
            .labelsHidden()
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .allowsTightening(true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .font(.system(size: SidebarFieldMetrics.fontSize, weight: .medium))
            .foregroundStyle(Palette.parchment)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .sidebarFieldChrome()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let monthNames = DateFormatter().monthSymbols ?? []

    private static func monthName(_ month: Int) -> String {
        guard month >= 1, month <= monthNames.count else { return "\(month)" }
        return monthNames[month - 1]
    }

    private var datesList: some View {
        ScrollViewReader { proxy in
            List(selection: Bindable(store).selectedDayID) {
                let scale = store.distanceScaleMeters
                // Not keyed by the month's date: that is also the 1st's day,
                // so the list took the section for a row of it and selected
                // (and scrolled to) the header along with the 1st.
                ForEach(store.monthGroups, id: \.month.timeIntervalSinceReferenceDate) { group in
                    Section {
                        ForEach(group.days) { day in
                            dayRow(day, scale: scale)
                        }
                    } header: {
                        Text(TimelineStore.monthTitle(group.month))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .id(store.dateListIdentity)
            .onAppear {
                if store.takeListReveal(.dates) { scrollToSelection(proxy) }
            }
            .onChange(of: store.listReveal) { _, _ in
                if store.takeListReveal(.dates) { scrollToSelection(proxy) }
            }
            .onChange(of: store.selectedDayID) { _, _ in
                store.handleDaySelectionChange()
            }
            .onChange(of: store.dateListIdentity) { _, _ in
                scrollToSelection(proxy)
            }
            .onChange(of: store.filterYear) { _, _ in
                scrollToSelection(proxy)
            }
            .onChange(of: store.filterMonth) { _, _ in
                scrollToSelection(proxy)
            }
        }
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        guard let id = store.selectedDayID else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private func dayRow(_ day: DayRecord, scale: Double) -> some View {
        DayRow(day: day, scaleMeters: scale)
            .tag(day.day)
            .id(day.day)
            .accessibilityIdentifier("day-row")
            .accessibilityValue(Self.dayRowID(day.day))
            .sidebarRowBackground(isSelected: store.selectedDayID == day.day)
            .contentShape(Rectangle())
            .onTapGesture {
                store.select(day: day)
            }
    }

    private static func dayRowID(_ day: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "day-%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct DayRow: View, Equatable {
    let day: DayRecord
    let scaleMeters: Double

    static func == (lhs: DayRow, rhs: DayRow) -> Bool {
        lhs.day.day == rhs.day.day
            && lhs.day.travelMeters == rhs.day.travelMeters
            && lhs.day.visitCount == rhs.day.visitCount
            && lhs.scaleMeters == rhs.scaleMeters
    }

    private let barWidth: CGFloat = 58

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.parchment)
                Text(day.placeCountText)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                distanceBar
                Text(day.distanceText ?? "—")
                    .font(.system(size: 11, weight: .semibold, design: .serif))
                    .foregroundStyle(day.distanceText != nil ? distanceColor : Palette.muted.opacity(0.7))
                    .monospacedDigit()
            }
            .frame(width: barWidth, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("day-row")
        .accessibilityAddTraits(.isButton)
    }

    private var fraction: CGFloat {
        guard scaleMeters > 0, day.distanceText != nil else { return 0 }
        return min(1, CGFloat(day.travelMeters / scaleMeters))
    }

    private var distanceColor: Color {
        Palette.distance(meters: day.travelMeters)
    }

    private var distanceBar: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Palette.rule.opacity(0.55))
                .frame(width: barWidth, height: 5)
            Capsule()
                .fill(distanceColor)
                .frame(width: day.distanceText != nil ? max(4, barWidth * fraction) : 0, height: 5)
        }
        .frame(width: barWidth, height: 5, alignment: .leading)
        .accessibilityHidden(true)
    }
}
