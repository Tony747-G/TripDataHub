import SwiftUI

struct ExpandableFloatingMenuItem: Identifiable {
    let id: String
    let icon: String
    let label: String
    var isActive: Bool = false
    let action: () -> Void

    init(id: String, icon: String, label: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.icon = icon
        self.label = label
        self.isActive = isActive
        self.action = action
    }
}

/// Bottom-trailing expandable navigation menu shared by the iPhone root screen and
/// the iPad workspace. Items fan out vertically above the toggle button in array
/// order — feature-flagged items are simply included or omitted by the caller, so
/// there is no per-screen index arithmetic to keep in sync.
struct ExpandableFloatingMenu: View {
    @Binding var isExpanded: Bool
    let items: [ExpandableFloatingMenuItem]
    var itemSpacing: CGFloat = 54

    var body: some View {
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                itemButton(item)
                    .offset(y: isExpanded ? yOffset(forIndex: index) : 0)
                    .scaleEffect(isExpanded ? 1 : 0.1)
                    .opacity(isExpanded ? 1 : 0)
                    .animation(
                        .spring(response: 0.4, dampingFraction: 0.72).delay(animationDelay(forIndex: index)),
                        value: isExpanded
                    )
            }

            Button {
                withAnimation(.spring(duration: 0.22)) { isExpanded.toggle() }
            } label: {
                Image(systemName: isExpanded ? "xmark" : "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Close Menu" : "Open Menu")
        }
    }

    private func yOffset(forIndex index: Int) -> CGFloat {
        -CGFloat(items.count - index) * itemSpacing
    }

    private func animationDelay(forIndex index: Int) -> Double {
        isExpanded
            ? Double(index) * 0.045
            : Double(items.count - 1 - index) * 0.03
    }

    private func itemButton(_ item: ExpandableFloatingMenuItem) -> some View {
        Button {
            item.action()
            withAnimation(.spring(duration: 0.22)) { isExpanded = false }
        } label: {
            Image(systemName: item.icon)
                .font(.system(size: 20))
                .foregroundStyle(item.isActive ? Color.accentColor : .secondary)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemFill))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
    }
}

/// A stable navigation host lets the system place phone actions in its vertical bar.
/// Ordinary phones retain their existing floating menu; expanded portrait reserves
/// a narrow rail when the system prefers horizontal bars.
struct PhoneActionNavigation: ViewModifier {
    @Binding var isExpanded: Bool
    let items: [ExpandableFloatingMenuItem]
    let expandedRoster: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            NavigationStack {
                PhoneActionNavigationContent(
                    isExpanded: $isExpanded, items: items, expandedRoster: expandedRoster,
                    content: content
                )
            }
        } else {
            content.overlay(alignment: .bottomTrailing) {
                ExpandableFloatingMenu(isExpanded: $isExpanded, items: items)
                    .padding(.trailing, 14).padding(.bottom, 24)
            }
        }
    }
}

@available(iOS 27.1, *)
private struct PhoneActionNavigationContent<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    @Environment(\.colorScheme) private var colorScheme
    @Binding var isExpanded: Bool
    let items: [ExpandableFloatingMenuItem]
    let expandedRoster: Bool
    let content: Content

    private var railBackground: Color {
        colorScheme == .dark ? .black : Color(.secondarySystemBackground)
    }

    var body: some View {
        content
            // Row backgrounds may bleed through system bar translucency even
            // when their foreground already respects the safe area.
            .clipped()
            .background {
                (verticalEdge != nil ? railBackground : Color(
                    expandedRoster ? .secondarySystemBackground : .systemBackground
                )).ignoresSafeArea()
            }
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if verticalEdge == nil && expandedRoster {
                    GeometryReader { rail in
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(items) { item in
                                    Button(item.label, systemImage: item.icon, action: item.action)
                                        .labelStyle(.iconOnly)
                                        .frame(width: 44, height: 44)
                                        .tint(item.isActive ? Color.accentColor : Color.primary)
                                }
                            }
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: rail.size.height, alignment: .bottom)
                        }
                        .defaultScrollAnchor(.bottom)
                    }
                    .frame(width: 60)
                    .background(Color(.secondarySystemBackground))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if verticalEdge == nil && !expandedRoster {
                    ExpandableFloatingMenu(isExpanded: $isExpanded, items: items)
                        .padding(.trailing, 14).padding(.bottom, 24)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(verticalEdge == nil ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(railBackground, for: .bottomBar)
            .toolbarColorScheme(colorScheme, for: .bottomBar)
            .toolbarBackgroundVisibility(verticalEdge == nil ? .automatic : .visible, for: .bottomBar)
            .toolbar {
                if verticalEdge != nil {
                    ForEach(items) { item in
                        ToolbarItem(placement: .bottomBar) {
                            Button(item.label, systemImage: item.icon, action: item.action)
                                .tint(item.isActive ? Color.accentColor : Color.primary)
                        }
                    }
                }
            }
            .onChange(of: verticalEdge) { _, _ in isExpanded = false }
    }
}
