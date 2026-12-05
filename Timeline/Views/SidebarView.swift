import SwiftUI

/// The sidebar of the Mac and iPad: one tab's list over a bar to change tabs.
///
/// The iPhone has the system's tab bar instead, around the same
/// `SidebarTabContent`.
struct SidebarView: View {
    @Environment(TimelineStore.self) private var store
    @Binding var importerPresented: Bool

    var body: some View {
        VStack(spacing: 0) {
            LibraryGate(importerPresented: $importerPresented) {
                // Both stay mounted, so each keeps its own scroll position.
                ZStack {
                    ForEach(SidebarTab.allCases) { tab in
                        SidebarTabContent(tab: tab)
                            .opacity(store.tab == tab ? 1 : 0)
                            .allowsHitTesting(store.tab == tab)
                            .accessibilityHidden(store.tab != tab)
                            .zIndex(store.tab == tab ? 1 : 0)
                    }
                }
            }
            Divider().opacity(0.35)
            SidebarTabBar(selection: store.tab) { store.selectTab($0) }
        }
        .foregroundStyle(Palette.parchment)
    }
}

/// One tab's header and list.
struct SidebarTabContent: View {
    @Environment(TimelineStore.self) private var store
    let tab: SidebarTab

    var body: some View {
        Group {
            switch tab {
            case .dates: DatesTabView()
            case .places: PlacesTabView()
            }
        }
        // An import or an edit runs over the list rather than replacing it,
        // which would throw away where it was scrolled to.
        .overlay(alignment: .bottom) {
            if store.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(8)
                    .mapGlassChip()
                    .padding(.bottom, 8)
            }
        }
    }
}

/// Stands in for the lists until there is a library to list.
struct LibraryGate<Content: View>: View {
    @Environment(TimelineStore.self) private var store
    @Binding var importerPresented: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if store.parsed != nil {
            content
        } else if store.isLoading || !store.hasCheckedLibrary {
            loading
        } else {
            emptyLibrary
        }
    }

    private var loading: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(store.isLoading ? "Reading export" : "Opening your library")
                .foregroundStyle(Palette.muted)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bring in a Google Maps Timeline export to see days and places on the map.")
                .font(.callout)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Timeline.json") {
                importerPresented = true
            }
            .timelineGlassButton(prominent: true)
            .tint(Palette.water)
            .accessibilityIdentifier("open-timeline-empty")
            #if os(macOS)
            Button("Open Downloads/Timeline.json") {
                store.tryOpenDownloadsExample()
            }
            .timelineGlassButton()
            .foregroundStyle(Palette.parchment.opacity(0.85))
            #endif
            if let error = store.loadError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Palette.copper)
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Dates / Places, along the bottom of the sidebar.
struct SidebarTabBar: View {
    let selection: SidebarTab
    var onSelect: (SidebarTab) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SidebarTab.allCases) { tab in
                button(tab)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dates or Places")
    }

    private func button(_ tab: SidebarTab) -> some View {
        let selected = selection == tab
        return Button {
            onSelect(tab)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 17, weight: .medium))
                    .frame(height: 20)
                Text(tab.rawValue)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(selected ? Palette.parchment : Palette.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Palette.parchment.opacity(0.14) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tab-\(tab.rawValue.lowercased())")
    }
}

/// The strip above a tab's list: date filters, or the place search.
struct SidebarHeader<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider().opacity(0.35)
        }
    }
}

/// The size and outline shared by the filter menus and the search field.
enum SidebarFieldMetrics {
    #if os(iOS)
    static let height: CGFloat = 36
    static let fontSize: CGFloat = 15
    static let cornerRadius: CGFloat = 8
    static let fillOpacity = 0.10
    #else
    static let height: CGFloat = 28
    static let fontSize: CGFloat = 13
    static let cornerRadius: CGFloat = 6
    static let fillOpacity = 0.08
    #endif
}

extension View {
    func sidebarFieldChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: SidebarFieldMetrics.cornerRadius, style: .continuous)
        return background { shape.fill(Palette.parchment.opacity(SidebarFieldMetrics.fillOpacity)) }
            .overlay { shape.strokeBorder(Palette.parchment.opacity(0.14), lineWidth: 1) }
    }

    /// The room around a row's text in either list. The Mac's highlight
    /// runs close to the edges, so the text keeps more space there.
    func sidebarRowPadding() -> some View {
        #if os(macOS)
        padding(.vertical, 7).padding(.horizontal, 6)
        #else
        padding(.vertical, 4)
        #endif
    }

    /// The highlight behind the selected row of either list. The Mac has
    /// none of its own: the list's accent highlight is enough there.
    func sidebarRowBackground(isSelected: Bool) -> some View {
        #if os(macOS)
        let showsFill = false
        #else
        let showsFill = isSelected
        #endif
        return listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(showsFill ? Palette.parchment.opacity(0.14) : Color.clear)
                .padding(.vertical, 1)
        )
    }
}
