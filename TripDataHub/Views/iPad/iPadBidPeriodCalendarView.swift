import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Main View

enum BidPeriodCalendarPresentationStyle {
    case iPad
    case iPhone
}

/// A viewport anchor survives row-height changes; raw scroll offsets do not.
struct CalendarViewportAnchor: Equatable {
    let bidPeriodID: String
    let weekIndex: Int
    let fraction: CGFloat

    func restoredOffset(rowOrigin: CGFloat, rowHeight: CGFloat, maximumOffset: CGFloat) -> CGFloat {
        min(max(0, rowOrigin + min(max(fraction, 0), 1) * rowHeight), max(0, maximumOffset))
    }
}

@MainActor
final class CalendarPresentationOwner: ObservableObject {
    // Keep one presentation across adaptive remounts without forwarding per-scroll
    // publications into the workspace and its sibling Timeline. Calendar observes it.
    let state = CalendarPresentationState()
}

@MainActor
final class CalendarPresentationState: ObservableObject {
    @Published var centeredBidPeriod: CalendarBidPeriod?
    @Published var headerBidPeriod: CalendarBidPeriod?
    @Published var scrollPosition = ScrollPosition(edge: .top)
    @Published private(set) var layoutGeneration = UUID()
    @Published private(set) var navigationGeneration = UUID()
    private(set) var viewportSize: CGSize = .zero
    private(set) var activeInstanceID: UUID?
    private(set) var domicile: String?
    @Published var anchor: CalendarViewportAnchor?
    @Published var pendingRestoration: CalendarViewportAnchor?
    @Published var requestedBidPeriodID: String?
    @Published var navigationIssued = false
    @Published var restorationIssuedOffset: CGFloat?
    @Published fileprivate var eventPanelSelection: CalendarEventPanelSelection?

    func activate(_ instanceID: UUID, domicile: String) {
        if let previous = self.domicile, previous != domicile {
            centeredBidPeriod = nil
            headerBidPeriod = nil
            anchor = nil
            pendingRestoration = nil
            requestedBidPeriodID = nil
            eventPanelSelection = nil
        }
        self.domicile = domicile
        activeInstanceID = instanceID
        navigationIssued = false
        restorationIssuedOffset = nil
        if requestedBidPeriodID == nil { pendingRestoration = anchor }
        layoutGeneration = UUID()
    }

    func deactivate(_ instanceID: UUID) {
        guard activeInstanceID == instanceID else { return }
        if requestedBidPeriodID == nil, pendingRestoration == nil { pendingRestoration = anchor }
        activeInstanceID = nil
    }

    func resize(to size: CGSize, instanceID: UUID) {
        guard activeInstanceID == instanceID, viewportSize != size else { return }
        if requestedBidPeriodID == nil, pendingRestoration == nil { pendingRestoration = anchor }
        viewportSize = size
        navigationIssued = false
        restorationIssuedOffset = nil
        layoutGeneration = UUID()
    }

    func navigate(to id: String) {
        anchor = nil
        pendingRestoration = nil
        requestedBidPeriodID = id
        navigationIssued = false
        restorationIssuedOffset = nil
        layoutGeneration = UUID()
        navigationGeneration = UUID()
    }

    func cancelCommandsForUserInteraction() {
        guard pendingRestoration != nil || requestedBidPeriodID != nil
                || navigationIssued || restorationIssuedOffset != nil else { return }
        pendingRestoration = nil
        requestedBidPeriodID = nil
        navigationIssued = false
        restorationIssuedOffset = nil
    }
}

private struct CalendarScrollExtent: Equatable {
    let measuredViewport: CGSize
    let contentHeight: CGFloat
    let contentOffset: CGFloat
    let maximumOffset: CGFloat
}

struct IPadBidPeriodCalendarView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTripID: String?
    @Binding var selectedBidPeriodID: String?
    let presentationStyle: BidPeriodCalendarPresentationStyle
    private let previousBidPeriodCount: Int
    private let emphasizesDarkBoundaries: Bool
    @ObservedObject private var presentationState: CalendarPresentationState
    private let onOpenDetail: ((RosterDetailSelection) -> Void)?
    @State private var instanceID = UUID()
    @State private var latestRows: [IPadVisibleBidPeriod] = []
    @State private var scrollExtent: CalendarScrollExtent?
    @State private var scrollPhase: ScrollPhase = .idle
    @AppStorage("pilot_qualification") private var pilotQualificationRawValue = PilotQualification.captain.rawValue
    @AppStorage("bid_transition_timeline_enabled") private var bidTransitionTimelineEnabled = true
    @AppStorage(ProfileStorageKeys.faaMedicalExpiryDate) private var faaMedicalExpiryDate = ""
    @AppStorage(ProfileStorageKeys.passportExpiryDate) private var passportExpiryDate = ""
    @AppStorage(ProfileStorageKeys.chinaVisaExpiryDate) private var chinaVisaExpiryDate = ""
    @AppStorage(OperationalSettings.crewBaseKey) private var crewDomicileRawValue = OperationalSettings.defaultCrewBase.rawValue

    private var currentBidPeriod: CalendarBidPeriod? {
        get { presentationState.centeredBidPeriod }
        nonmutating set { presentationState.centeredBidPeriod = newValue }
    }
    private var headerBidPeriod: CalendarBidPeriod? {
        get { presentationState.headerBidPeriod }
        nonmutating set { presentationState.headerBidPeriod = newValue }
    }
    @State private var scrollTrigger = UUID()
    // Layout cache: keyed by BP.id. Populated by refreshCalendarLayouts().
    // selectedTripID changes do NOT invalidate the cache.
    @State private var bpLayoutCache: [String: CalendarBPLayout] = [:]
    @State private var cachedWindowKey: String?
    @State private var cachedWindowSections: [IPadBidPeriodGridSection] = []
    @State private var cachedAllTrips: [CalendarTrip] = []
    @State private var dayLayerCache: [String: IPadCalendarDayLayerData] = [:]
    @State private var selectedManualOperationalEvent: ManualOperationalEvent?
    @State private var selectedManualPersonalEvent: ManualPersonalEvent?
    @State private var selectedDay: CalendarDaySelection?
    private var selectedEventPanel: CalendarEventPanelSelection? {
        get { presentationState.eventPanelSelection }
        nonmutating set { presentationState.eventPanelSelection = newValue }
    }

    init(
        selectedTripID: Binding<String?>,
        selectedBidPeriodID: Binding<String?>,
        presentationState: CalendarPresentationState,
        presentationStyle: BidPeriodCalendarPresentationStyle = .iPad,
        previousBidPeriodCount: Int = 1,
        emphasizesDarkBoundaries: Bool = false,
        onOpenDetail: ((RosterDetailSelection) -> Void)? = nil
    ) {
        _selectedTripID = selectedTripID
        _selectedBidPeriodID = selectedBidPeriodID
        self.presentationState = presentationState
        self.presentationStyle = presentationStyle
        self.previousBidPeriodCount = previousBidPeriodCount
        self.emphasizesDarkBoundaries = emphasizesDarkBoundaries
        self.onOpenDetail = onOpenDetail
    }

    // BP date range labels (e.g. "May 17 – Jul 11, 2026") must render the BP's UTC calendar
    // dates verbatim. Without an explicit UTC timezone, the device's local timezone shifts the
    // formatter output (e.g. ANC at UTC-8 turns May 17 00:00 UTC into May 16 16:00 AKDT, so the
    // label would show "May 16"). Pinning to UTC keeps the label consistent with the BP grid.
    private static let dateRangeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "MMM d"
        return f
    }()

    private static let yearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy"
        return f
    }()

    private var initialCalendarDate: Date {
#if DEBUG
        if NativeLayoutUITestFixture.isEnabled { return NativeLayoutUITestFixture.referenceDate }
#endif
        return Date()
    }

    // MARK: Derived data

    // allTrips is cached in cachedAllTrips via refreshCalendarLayouts().
    // Kept as a private helper only for on-demand fallback in the body.
    private var allTrips: [CalendarTrip] { cachedAllTrips }

    private var domicile: String {
        (CrewBase(rawValue: crewDomicileRawValue) ?? OperationalSettings.defaultCrewBase).rawValue
    }

    private var pilotQualification: PilotQualification {
        PilotQualification(rawValue: pilotQualificationRawValue) ?? .captain
    }

    private var usesCompactPhoneLayout: Bool {
        presentationStyle == .iPhone
    }

    private var gridDays: [IPadCalendarGridDay] {
        guard let bp = currentBidPeriod else { return [] }
        return iPadCalendarGrid(for: bp, domicile: domicile)
    }

    /// Renders the active BP with cached surrounding sections. iPhone keeps
    /// BP -2...BP +2; regular defaults to BP -1...BP +2, expanded Duo uses -3...+2.
    /// BP26-07 (4-week BP) renders only its real 4 weeks.
    private var calendarWindowKey: String {
        "\(currentBidPeriod?.id ?? "")|\(domicile)|\(usesCompactPhoneLayout)|\(previousBidPeriodCount)"
    }

    private var displayedBidPeriodSections: [IPadBidPeriodGridSection] {
        if cachedWindowKey == calendarWindowKey { return cachedWindowSections }
        return makeBidPeriodSections()
    }

    private func makeBidPeriodSections() -> [IPadBidPeriodGridSection] {
        guard let currentBidPeriod else { return [] }
        let previousCount = usesCompactPhoneLayout ? 2 : previousBidPeriodCount
        return bidPeriodWindow(
            centeredOn: currentBidPeriod,
            previousCount: previousCount,
            nextCount: 2,
            domicile: domicile
        ).map { bp in
            IPadBidPeriodGridSection(bidPeriod: bp, rowRange: 0..<activeRowCount(for: bp))
        }
    }

    private func activeRowCount(for bidPeriod: CalendarBidPeriod) -> Int {
        max(1, min(8, Int(ceil(Double(bidPeriod.days.count) / 7.0))))
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            headerView
            dowHeaderView
            // Row height is derived from the calendar viewport so that the active
            // 8-week BP fills the visible grid area without scrolling on iPad Pro
            // 11-inch landscape. Cached surrounding BPs remain reachable by scrolling.
            GeometryReader { geo in
                let rowHeight = usesCompactPhoneLayout
                    ? 90
                    : max(72, geo.size.height / 8)
                gridScrollView(rowHeight: rowHeight, viewportSize: geo.size)
            }
            .background(Color(.systemBackground))
        }
        .background(Color(.secondarySystemBackground).ignoresSafeArea())
        .onAppear {
            presentationState.activate(instanceID, domicile: domicile)
            if currentBidPeriod == nil { loadBidPeriod(for: initialCalendarDate) }
            refreshCalendarLayouts()
            if presentationState.anchor == nil, let id = currentBidPeriod?.id {
                presentationState.navigate(to: id)
            }
        }
        .onDisappear { presentationState.deactivate(instanceID) }
        .onChange(of: viewModel.scheduleDataRevision) { _, _ in refreshCalendarLayouts() }
        .onChange(of: viewModel.manualOperationalEvents) { _, _ in refreshCalendarLayouts() }
        .onChange(of: viewModel.manualPersonalEvents) { _, _ in refreshCalendarLayouts() }
        .onChange(of: pilotQualificationRawValue) { _, _ in refreshCalendarLayouts() }
        .onChange(of: bidTransitionTimelineEnabled) { _, _ in refreshCalendarLayouts() }
        .onChange(of: faaMedicalExpiryDate) { _, _ in refreshCalendarLayouts() }
        .onChange(of: passportExpiryDate) { _, _ in refreshCalendarLayouts() }
        .onChange(of: chinaVisaExpiryDate) { _, _ in refreshCalendarLayouts() }
        .onChange(of: domicile) { _, _ in
            guard presentationState.activeInstanceID == instanceID else { return }
            presentationState.activate(instanceID, domicile: domicile)
            loadBidPeriod(for: initialCalendarDate)
            if let id = currentBidPeriod?.id { presentationState.navigate(to: id) }
            // The active BP can remain equal across domiciles, so its onChange
            // may not fire. Rebuild timezone-dependent grids and event layers.
            refreshCalendarLayouts()
        }
        .onChange(of: currentBidPeriod) { _, bp in
            guard presentationState.activeInstanceID == instanceID else { return }
            selectedBidPeriodID = bp?.id
            headerBidPeriod = bp
            refreshCalendarLayouts()
            if let id = bp?.id { presentationState.navigate(to: id) }
        }
        .onChange(of: previousBidPeriodCount) { _, _ in refreshCalendarLayouts() }
        .sheet(item: $selectedManualOperationalEvent) { event in
            ManualEventDetailSheet(operationalEvent: event)
                .environmentObject(viewModel)
        }
        .sheet(item: Binding(
            get: { usesCompactPhoneLayout ? nil : selectedManualPersonalEvent },
            set: { selectedManualPersonalEvent = $0 }
        )) { event in
            ManualEventDetailSheet(personalEvent: event)
                .environmentObject(viewModel)
        }
        .sheet(item: $selectedDay) { selection in
            CalendarDayDetailView(
                selection: selection,
                trips: trips(on: selection.day),
                operationalEvents: operationalEvents(on: selection.day),
                personalEvents: personalEvents(on: selection.day),
                personalIndicators: (dayLayerCache[selection.day.displayDateKey]?.personalChips ?? [])
                    .filter { $0.manualPersonalEventID == nil },
                bidEvents: dayLayerCache[selection.day.displayDateKey]?.bidEventChips ?? [],
                financialIndicator: dayLayerCache[selection.day.displayDateKey]?.financialIndicator,
                onTripTap: showTripFromDayDetail,
                onOperationalEventTap: showOperationalEventFromDayDetail,
                onPersonalEventTap: showPersonalEventFromDayDetail
            )
            .environmentObject(viewModel)
        }
        // Centered wide panel for the day-cell event stack. Rendered at the calendar
        // level (not inside the cell) so titles get the full screen width to breathe.
        .overlay {
            if usesCompactPhoneLayout, let event = selectedManualPersonalEvent {
                CalendarPersonalEventPopup(event: event) {
                    selectedManualPersonalEvent = nil
                }
                .environmentObject(viewModel)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if let panel = selectedEventPanel {
                CalendarEventListPanel(
                    selection: panel,
                    onManualPersonalEventTap: { eventID in
                        selectedEventPanel = nil
                        showManualPersonalEvent(id: eventID)
                    },
                    onDismiss: { selectedEventPanel = nil }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: selectedEventPanel?.id)
        .animation(.easeOut(duration: 0.16), value: selectedManualPersonalEvent?.id)
    }

    // MARK: Header

    private var headerView: some View {
        Group {
            if usesCompactPhoneLayout {
                compactHeaderView
            } else {
                regularHeaderView
            }
        }
    }

    private var regularHeaderView: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    regularHeaderTitle
                    regularHeaderRange
                }
                VStack(alignment: .leading, spacing: 1) {
                    regularHeaderTitle
                    regularHeaderRange
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    navigateToPreviousBP()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                        Text(previousBPLabel)
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(currentBidPeriod == nil)
                .accessibilityLabel("Previous Bid Period")
                .accessibilityValue(previousBPLabel)

                Button("Today") {
                    loadBidPeriod(for: initialCalendarDate)
                    scrollTrigger = UUID()
                }
                .buttonStyle(.borderedProminent)
                .font(.system(size: 12, weight: .medium))

                Button {
                    navigateToNextBP()
                } label: {
                    HStack(spacing: 4) {
                        Text(nextBPLabel)
                            .font(.system(size: 12, weight: .bold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(currentBidPeriod == nil)
                .accessibilityLabel("Next Bid Period")
                .accessibilityValue(nextBPLabel)
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var regularHeaderTitle: some View {
        Text(activeHeaderBidPeriod?.id ?? "—")
            .font(.system(size: 18, weight: .bold, design: .monospaced))
            .foregroundStyle(.primary)
    }

    private var regularHeaderRange: some View {
        Text(bidPeriodRangeLabel)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private var compactHeaderView: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(activeHeaderBidPeriod?.id ?? "—")
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                Text(bidPeriodRangeLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .allowsHitTesting(false)

            HStack(spacing: 8) {
                Button {
                    navigateToPreviousBP()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
                .disabled(currentBidPeriod == nil)
                .accessibilityLabel("Previous Bid Period")

                Spacer()

                Button("Today") {
                    loadBidPeriod(for: initialCalendarDate)
                    scrollTrigger = UUID()
                }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderedProminent)

                Button {
                    navigateToNextBP()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
                .disabled(currentBidPeriod == nil)
                .accessibilityLabel("Next Bid Period")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: Day-of-Week Header

    private static let dowLabels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private var dowHeaderView: some View {
        HStack(spacing: 0) {
            ForEach(Self.dowLabels, id: \.self) { label in
                Text(label)
                    .font(.system(size: usesCompactPhoneLayout ? 10 : 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
        }
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: Grid

    private enum Boundary {
        case date, week, payPeriod, bidPeriod

        var darkColor: Color {
            switch self {
            case .date: return Color(white: 0.42)
            case .week: return Color(white: 0.46)
            case .payPeriod: return Color(white: 0.58)
            case .bidPeriod: return Color(white: 0.70)
            }
        }
    }

    private var usesEmphasizedBoundaries: Bool {
        emphasizesDarkBoundaries && colorScheme == .dark
    }

    private func boundaryColor(_ boundary: Boundary) -> Color {
        usesEmphasizedBoundaries ? boundary.darkColor : Color(.separator)
    }

    // Overlay the existing Divider so its native measured dimensions do not change.
    private func calendarDivider(_ boundary: Boundary) -> some View {
        Divider().overlay {
            if usesEmphasizedBoundaries {
                boundary.darkColor.allowsHitTesting(false)
            }
        }
    }

    private func gridScrollView(rowHeight: CGFloat, viewportSize: CGSize) -> some View {
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                // Trip bars are geometry overlays spanning multiple day columns.
                // Keep rows eager so every overlay gets a stable parent width and
                // scrollTo can always materialize the requested BP anchor.
                VStack(spacing: 0) {
                    Rectangle().fill(boundaryColor(.week)).frame(height: 1)
                    ForEach(Array(displayedBidPeriodSections.enumerated()), id: \.element.id) { sectionIndex, section in
                        let bp = section.bidPeriod
                        let layout = bpLayoutCache[bp.id]
                        let grid = layout?.grid ?? iPadCalendarGrid(for: bp, domicile: domicile)
                        let segsByDay: [Int: [CalendarSegment]] = layout?.segmentsByDayIndex ?? {
                            let days = grid.map(\.calendarDay)
                            let trips = visibleTrips(in: bp, trips: allTrips)
                            let events = visibleManualOperationalEvents(in: bp, events: viewModel.manualOperationalEvents)
                            return segmentsByDayIndex(for: trips, manualOperationalEvents: events, days: days)
                        }()
                        let tripsByID = layout?.tripsByID ?? {
                            let trips = visibleTrips(in: bp, trips: allTrips)
                            return Dictionary(uniqueKeysWithValues: trips.map { ($0.id, $0) })
                        }()
                        let manualEventsBySegmentID = layout?.manualOperationalEventsBySegmentID ?? {
                            let events = visibleManualOperationalEvents(in: bp, events: viewModel.manualOperationalEvents)
                            return Dictionary(uniqueKeysWithValues: events.map { (manualOperationalSegmentID(for: $0), $0) })
                        }()
                        // Retain the existing four-point BP boundary geometry.
                        if sectionIndex > 0 {
                            Rectangle()
                                .fill(boundaryColor(.bidPeriod))
                                .frame(height: 4)
                        }
                        // VStack (not lazy) guarantees this anchor is always
                        // materialized, so proxy.scrollTo(bp.id) reliably lands
                        // at the top of this BP section.
                        Color.clear.frame(height: 0).id("calendar.bp.\(bp.id)")
                        ForEach(Array(section.rowRange), id: \.self) { row in
                            rowView(
                                bidPeriod: bp,
                                gridDays: grid,
                                segmentsByDayIndex: segsByDay,
                                tripsByID: tripsByID,
                                manualOperationalEventsBySegmentID: manualEventsBySegmentID,
                                cachedWeek: layout?.weeks[row],
                                weekIndex: row,
                                rowHeight: rowHeight
                            )
                            .background(CalendarRowMeasurement(
                                bidPeriodID: bp.id, weekIndex: row,
                                viewport: viewportSize, windowID: currentBidPeriod?.id ?? "", domicile: domicile
                            ))
                        if row < section.rowRange.upperBound - 1 {
                            let isPayPeriodBoundary = hasPayPeriodBoundary(after: row, in: grid)
                            let payPeriodDividerHeight = usesCompactPhoneLayout ? 3.0 : 5.0
                            calendarDivider(isPayPeriodBoundary ? .payPeriod : .week)
                                .frame(height: isPayPeriodBoundary ? payPeriodDividerHeight : 1)
                                .background(isPayPeriodBoundary ? boundaryColor(.payPeriod) : Color.clear)
                        }
                    }
                        Rectangle().fill(boundaryColor(.week)).frame(height: 1)
                    }
                }
                .coordinateSpace(name: "ipadCalendarContent")
            }
            .accessibilityIdentifier("roster.calendar.scroll")
#if DEBUG
            .modifier(NativeCalendarQAMetadata(value: qaViewportValue))
#endif
            .scrollPosition(Binding(
                get: { presentationState.scrollPosition },
                set: { position in
                    guard presentationState.activeInstanceID == instanceID else { return }
                    presentationState.scrollPosition = position
                }
            ))
            .coordinateSpace(name: "ipadCalendarScroll")
            .onAppear { presentationState.resize(to: viewportSize, instanceID: instanceID) }
            .onChange(of: viewportSize) { _, size in
                presentationState.resize(to: size, instanceID: instanceID)
            }
            .onChange(of: presentationState.layoutGeneration) { _, _ in
                presentationState.resize(to: viewportSize, instanceID: instanceID)
                updateViewport(latestRows, viewportSize: viewportSize, proxy: proxy)
            }
            .onScrollGeometryChange(for: CalendarScrollExtent.self) { geometry in
                CalendarScrollExtent(
                    measuredViewport: geometry.containerSize, contentHeight: geometry.contentSize.height,
                    contentOffset: geometry.contentOffset.y,
                    // ScrollPosition.scrollTo(y:) clamps to actual content, rather than the
                    // extra inset space. Row anchors use that same content-point convention.
                    maximumOffset: max(0, geometry.contentSize.height - geometry.containerSize.height)
                )
            } action: { _, extent in
                // Initial geometry can arrive before the parent's onAppear activates us.
                // Retain it locally; only updateViewport may mutate the shared presentation.
                scrollExtent = extent
            }
            .onScrollPhaseChange { _, phase in
                scrollPhase = phase
                guard presentationState.activeInstanceID == instanceID else { return }
                if phase == .tracking || phase == .interacting {
                    presentationState.cancelCommandsForUserInteraction()
                }
            }
            .onPreferenceChange(IPadVisibleBidPeriodPreferenceKey.self) { values in
                latestRows = values
                updateViewport(values, viewportSize: viewportSize, proxy: proxy)
            }
            .onChange(of: scrollExtent) { _, _ in
                updateViewport(latestRows, viewportSize: viewportSize, proxy: proxy)
            }
            .onChange(of: presentationState.navigationGeneration) { _, _ in
                updateViewport(latestRows, viewportSize: viewportSize, proxy: proxy)
            }
            .onChange(of: scrollTrigger) { _, _ in
                guard presentationState.activeInstanceID == instanceID else { return }
                if let id = currentBidPeriod?.id { presentationState.navigate(to: id) }
            }
        }
    }

    private func updateViewport(_ rows: [IPadVisibleBidPeriod], viewportSize: CGSize, proxy: ScrollViewProxy) {
        guard presentationState.activeInstanceID == instanceID,
              presentationState.viewportSize == viewportSize,
              !rows.isEmpty,
              rows.allSatisfy({
                  $0.viewport == viewportSize
                      && $0.windowID == currentBidPeriod?.id && $0.domicile == domicile
              }),
              let extent = scrollExtent,
              abs(extent.measuredViewport.width - viewportSize.width) <= 1,
              abs(extent.measuredViewport.height - viewportSize.height) <= 1 else { return }
        // Reused rows can retain captured render metadata after their native frames change.
        // Validate the complete physical layout against current native scroll geometry instead.
        let expectedRows = displayedBidPeriodSections.reduce(into: [String: Set<Int>]()) {
            $0[$1.id] = Set($1.rowRange)
        }
        let measuredRows = Dictionary(grouping: rows, by: \.id).mapValues { Set($0.map(\.weekIndex)) }
        let expectedHeight = usesCompactPhoneLayout ? 90 : max(72, viewportSize.height / 8)
        let measuredContentEnd = (rows.map { $0.contentMinY + $0.height }.max() ?? 0) + 1
        guard rows.count == expectedRows.values.reduce(0, { $0 + $1.count }),
              measuredRows == expectedRows,
              abs(extent.contentHeight - measuredContentEnd) <= 2,
              rows.allSatisfy({
                  abs($0.height - expectedHeight) <= 1
                      && abs(($0.contentMinY - $0.minY) - extent.contentOffset) <= 1
              }) else { return }
        let isUserInteracting = scrollPhase == .tracking || scrollPhase == .interacting
        if isUserInteracting { presentationState.cancelCommandsForUserInteraction() }
        if let requested = presentationState.requestedBidPeriodID {
            guard let first = rows.first(where: { $0.id == requested && $0.weekIndex == 0 }) else { return }
            if abs(first.minY) <= 2 {
                presentationState.requestedBidPeriodID = nil
                presentationState.navigationIssued = false
            } else {
                if !presentationState.navigationIssued {
                    presentationState.navigationIssued = true
                    proxy.scrollTo("calendar.bp.\(requested)", anchor: .top)
                }
                return
            }
        }
        if let anchor = presentationState.pendingRestoration, !isUserInteracting {
            guard let row = rows.first(where: { $0.id == anchor.bidPeriodID && $0.weekIndex == anchor.weekIndex }) else { return }
            let target = anchor.restoredOffset(rowOrigin: row.contentMinY, rowHeight: row.height, maximumOffset: extent.maximumOffset)
            if abs(extent.contentOffset - target) <= 2 {
                presentationState.pendingRestoration = nil
                presentationState.restorationIssuedOffset = nil
            } else {
                if presentationState.restorationIssuedOffset.map({ abs($0 - target) > 0.5 }) ?? true {
                    presentationState.restorationIssuedOffset = target
                    presentationState.scrollPosition.scrollTo(y: target)
                }
                return
            }
        }
        let visible = rows.filter { $0.minY <= 2 }.max { $0.minY < $1.minY }
            ?? rows.min { abs($0.minY) < abs($1.minY) }
        guard let visible else { return }
        let anchor = CalendarViewportAnchor(
            bidPeriodID: visible.id, weekIndex: visible.weekIndex,
            fraction: visible.height > 0 ? min(max(-visible.minY / visible.height, 0), 1) : 0
        )
        if presentationState.anchor != anchor { presentationState.anchor = anchor }
        if let bp = displayedBidPeriodSections.map(\.bidPeriod).first(where: { $0.id == visible.id }) {
            if headerBidPeriod?.id != bp.id { headerBidPeriod = bp }
            if selectedBidPeriodID != bp.id { selectedBidPeriodID = bp.id }
        }
    }

#if DEBUG
    private var qaViewportValue: String {
        let anchor = presentationState.anchor
        let values: [String: Any] = [
            "centerBP": currentBidPeriod?.id ?? "", "visibleBP": headerBidPeriod?.id ?? "",
            "anchorBP": anchor?.bidPeriodID ?? "", "week": anchor?.weekIndex ?? -1,
            "fraction": anchor?.fraction ?? 0, "selectedTrip": selectedTripID ?? "",
            "restoring": presentationState.pendingRestoration != nil,
            "navigationPending": presentationState.requestedBidPeriodID != nil,
            "navigationIssued": presentationState.navigationIssued,
            "request": presentationState.requestedBidPeriodID ?? "",
            "rows": latestRows.count,
            "ownerActive": presentationState.activeInstanceID == instanceID,
            "rowViewportMatches": !latestRows.isEmpty && latestRows.allSatisfy { $0.viewport == presentationState.viewportSize },
            "requestedMinY": latestRows.first { $0.id == presentationState.requestedBidPeriodID && $0.weekIndex == 0 }?.minY ?? -9999,
            "nativeViewportMatches": scrollExtent.map {
                abs($0.measuredViewport.width - presentationState.viewportSize.width) <= 1
                    && abs($0.measuredViewport.height - presentationState.viewportSize.height) <= 1
            } ?? false,
            "restorationIssuedOffset": presentationState.restorationIssuedOffset ?? -9999,
            "maximumOffset": scrollExtent?.maximumOffset ?? -9999,
            "currentOffset": scrollExtent?.contentOffset ?? -9999,
            "rowDerivedOffset": latestRows.first.map { $0.contentMinY - $0.minY } ?? -9999,
            "maximumRowOffsetDifference": latestRows.map { abs(($0.contentMinY - $0.minY) - (scrollExtent?.contentOffset ?? -9999)) }.max() ?? -9999,
            "extentContentHeight": scrollExtent?.contentHeight ?? -9999,
            "rowsContentEnd": (latestRows.map { $0.contentMinY + $0.height }.max() ?? 0) + 1,
            "measuredWidth": scrollExtent?.measuredViewport.width ?? -9999,
            "measuredHeight": scrollExtent?.measuredViewport.height ?? -9999,
            "anchorRowMinY": latestRows.first { $0.id == presentationState.pendingRestoration?.bidPeriodID && $0.weekIndex == presentationState.pendingRestoration?.weekIndex }?.minY ?? -9999,
            "anchorRowContentY": latestRows.first { $0.id == presentationState.pendingRestoration?.bidPeriodID && $0.weekIndex == presentationState.pendingRestoration?.weekIndex }?.contentMinY ?? -9999,
            "anchorRowHeight": latestRows.first { $0.id == presentationState.pendingRestoration?.bidPeriodID && $0.weekIndex == presentationState.pendingRestoration?.weekIndex }?.height ?? -9999
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
#endif

    private func segmentsByDayIndex(
        for trips: [CalendarTrip],
        manualOperationalEvents: [ManualOperationalEvent],
        days: [CalendarDay]
    ) -> [Int: [CalendarSegment]] {
        guard !days.isEmpty else { return [:] }
        let tripSegments = trips.flatMap { buildSegments(trip: $0, days: days) }
        let manualSegments = manualOperationalEvents.flatMap { buildSegments(event: $0, days: days) }
        let allSegments = tripSegments + manualSegments
        let withLanes = assignLanes(to: allSegments)
        return Dictionary(grouping: withLanes, by: \.dayIndex)
    }

    private func rowView(
        bidPeriod: CalendarBidPeriod,
        gridDays: [IPadCalendarGridDay],
        segmentsByDayIndex: [Int: [CalendarSegment]],
        tripsByID: [String: CalendarTrip],
        manualOperationalEventsBySegmentID: [String: ManualOperationalEvent],
        cachedWeek: CalendarWeekLayout?,
        weekIndex: Int,
        rowHeight: CGFloat
    ) -> some View {
        let prepared = cachedWeek ?? makeCalendarWeekLayout(
            gridDays: gridDays, segmentsByDayIndex: segmentsByDayIndex, weekIndex: weekIndex
        )
        let rowDays = prepared.days
        let spans = prepared.spans

        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        if col < rowDays.count {
                            let layerData = dayLayerCache[rowDays[col].calendarDay.displayDateKey]
                                ?? dayLayerData(for: rowDays[col], in: bidPeriod)
                            CalendarDayCell(
                                gridDay: rowDays[col],
                                payPeriodLabel: layerData.payPeriodLabel,
                                financialIndicator: layerData.financialIndicator,
                                personalChips: layerData.personalChips,
                                bidEventChips: layerData.bidEventChips,
                                onManualPersonalEventTap: showManualPersonalEvent,
                                onDayTap: usesCompactPhoneLayout ? { selectedDay = CalendarDaySelection(day: rowDays[col].calendarDay) } : nil,
                                onEventStackTap: { chips in
                                    selectedEventPanel = CalendarEventPanelSelection(
                                        day: rowDays[col].calendarDay,
                                        chips: chips
                                    )
                                },
                                usesCompactPhoneLayout: usesCompactPhoneLayout
                            )
                                .frame(maxWidth: .infinity)
                            if col < 6 { calendarDivider(.date) }
                        }
                    }
                }

                let contentFrame = CGRect(
                    x: 0,
                    y: CalendarDayCell.metrics.dateHeaderHeight + CalendarDayCell.metrics.barTopPadding,
                    width: geo.size.width,
                    height: geo.size.height - CalendarDayCell.metrics.dateHeaderHeight - CalendarDayCell.metrics.barTopPadding
                )

                ForEach(spans) { span in
                    if let trip = tripsByID[span.tripID] {
                        let x = contentFrame.minX + span.startRowFraction * contentFrame.width + CalendarDayCell.metrics.layerHorizontalInset
                        let width = max(
                            (span.endRowFraction - span.startRowFraction) * contentFrame.width - CalendarDayCell.metrics.layerHorizontalInset * 2,
                            1
                        )
                        let y = contentFrame.minY + CGFloat(span.lane) * (CalendarDayCell.metrics.laneHeight + CalendarDayCell.metrics.laneSpacing)
                        IPadTripBarSpanView(
                            label: tripBarLabel(for: trip),
                            isSelected: selectedTripID == span.tripID,
                            regressedRanges: span.regressedRanges,
                            hasRegression: span.hasRegression,
                            labelFontSize: usesCompactPhoneLayout ? 10 : 12
                        ) {
                            selectedTripID = selectedTripID == span.tripID ? nil : span.tripID
                        }
                        .accessibilityIdentifier("calendar.trip.\(trip.id)")
                        .frame(width: width, height: CalendarDayCell.metrics.laneHeight)
                        .offset(x: x, y: y)
                    } else if let event = manualOperationalEventsBySegmentID[span.tripID] {
                        let x = contentFrame.minX + span.startRowFraction * contentFrame.width + CalendarDayCell.metrics.layerHorizontalInset
                        let width = max(
                            (span.endRowFraction - span.startRowFraction) * contentFrame.width - CalendarDayCell.metrics.layerHorizontalInset * 2,
                            1
                        )
                        let y = contentFrame.minY + CGFloat(span.lane) * (CalendarDayCell.metrics.laneHeight + CalendarDayCell.metrics.laneSpacing)
                        IPadTripBarSpanView(
                            label: event.code.rawValue,
                            isSelected: false,
                            regressedRanges: [],
                            hasRegression: false,
                            labelFontSize: usesCompactPhoneLayout ? 10 : 12
                        ) {
                            showManualOperationalEvent(event)
                        }
                        .accessibilityIdentifier("calendar.manual-operational.\(event.id)")
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                                showManualOperationalEvent(event)
                            }
                        )
                        .frame(width: width, height: CalendarDayCell.metrics.laneHeight)
                        .offset(x: x, y: y)
                    }
                }
            }
        }
        .frame(height: rowHeight)
    }

    private func hasPayPeriodBoundary(after row: Int, in gridDays: [IPadCalendarGridDay]) -> Bool {
        let lastIndex = row * 7 + 6
        let nextIndex = lastIndex + 1
        guard gridDays.indices.contains(lastIndex),
              gridDays.indices.contains(nextIndex) else {
            return false
        }
        let current = gridDays[lastIndex]
        let next = gridDays[nextIndex]
        guard current.isOverflow == next.isOverflow else {
            return false
        }
        return current.calendarDay.payPeriodIndex != next.calendarDay.payPeriodIndex
    }

    private func payPeriodLabel(for gridDay: IPadCalendarGridDay, in bidPeriod: CalendarBidPeriod) -> String? {
        guard !gridDay.isOverflow else { return nil }
        let index = gridDay.calendarDay.payPeriodIndex
        guard bidPeriod.days.contains(where: { $0.payPeriodIndex == index }) else { return nil }
        return resolvePayPeriodLabel(
            for: gridDay.calendarDay.dayStartUTC.addingTimeInterval(12 * 60 * 60),
            domicile: domicile
        )
    }

    private func financialIndicator(for gridDay: IPadCalendarGridDay) -> IPadCalendarFinancialIndicator? {
        guard !gridDay.isOverflow else { return nil }
        return IPadCalendarCycleData.financialIndicator(for: gridDay.calendarDay.displayDateKey)
    }

    private func bidEventChips(for gridDay: IPadCalendarGridDay) -> [IPadCalendarEventChip] {
        guard !gridDay.isOverflow, bidTransitionTimelineEnabled else { return [] }
        let dateKey = gridDay.calendarDay.displayDateKey
        return IPadCalendarCycleData.bidEventChips(for: dateKey, qualification: pilotQualification)
    }

    private func dayLayerData(for gridDay: IPadCalendarGridDay, in bidPeriod: CalendarBidPeriod) -> IPadCalendarDayLayerData {
        guard !gridDay.isOverflow else { return .empty }
        let dateKey = gridDay.calendarDay.displayDateKey
        return IPadCalendarDayLayerData(
            payPeriodLabel: payPeriodLabel(for: gridDay, in: bidPeriod),
            financialIndicator: IPadCalendarCycleData.financialIndicator(for: dateKey),
            personalChips: personalExpiryChips(for: dateKey) + manualPersonalChips(for: gridDay.calendarDay),
            bidEventChips: bidTransitionTimelineEnabled
                ? IPadCalendarCycleData.bidEventChips(for: dateKey, qualification: pilotQualification)
                : []
        )
    }

    private func personalExpiryChips(for dateKey: String) -> [IPadCalendarEventChip] {
        [
            personalExpiryChip(
                storedDateKey: faaMedicalExpiryDate,
                dateKey: dateKey,
                title: "FAA Medical Expiry Date",
                compactTitle: "MEDICAL EXP"
            ),
            personalExpiryChip(
                storedDateKey: passportExpiryDate,
                dateKey: dateKey,
                title: "Passport Expiry Date",
                compactTitle: "PPT"
            ),
            personalExpiryChip(
                storedDateKey: chinaVisaExpiryDate,
                dateKey: dateKey,
                title: "China Visa Expiry Date",
                compactTitle: "VISA"
            )
        ]
        .compactMap { $0 }
    }

    private func personalExpiryChip(
        storedDateKey: String,
        dateKey: String,
        title: String,
        compactTitle: String
    ) -> IPadCalendarEventChip? {
        guard !storedDateKey.isEmpty, storedDateKey == dateKey else { return nil }
        let daysRemaining = IPadCalendarCycleData.daysFromToday(to: storedDateKey)
        return IPadCalendarEventChip(
            id: "personal-\(compactTitle)-\(storedDateKey)",
            title: title,
            compactTitle: compactTitle,
            layer: .personal(IPadCalendarCycleData.personalWarningState(daysRemaining: daysRemaining))
        )
    }

    private func manualPersonalChips(for day: CalendarDay) -> [IPadCalendarEventChip] {
        manualPersonalStackItems(for: day, events: viewModel.manualPersonalEvents)
            .map { item in
                IPadCalendarEventChip(
                    id: item.id,
                    title: item.title,
                    compactTitle: item.compactTitle,
                    layer: .personal(.normal),
                    manualPersonalEventID: item.manualPersonalEventID
                )
            }
    }

    private func showManualPersonalEvent(id: UUID) {
        guard let event = viewModel.manualPersonalEvents.first(where: { $0.id == id }) else { return }
        showManualPersonalEvent(event)
    }

    private func showManualPersonalEvent(_ event: ManualPersonalEvent) {
        if let onOpenDetail { onOpenDetail(.personal(event)) }
        else { selectedManualPersonalEvent = event }
    }

    private func showManualOperationalEvent(_ event: ManualOperationalEvent) {
        if let onOpenDetail { onOpenDetail(.operational(event)) }
        else { selectedManualOperationalEvent = event }
    }

    private func trips(on day: CalendarDay) -> [CalendarTrip] {
        cachedAllTrips.filter { $0.startUTC < day.dayEndUTC && $0.endUTC > day.dayStartUTC }
    }

    private func operationalEvents(on day: CalendarDay) -> [ManualOperationalEvent] {
        viewModel.manualOperationalEvents
            .filter { $0.startUTC < day.dayEndUTC && $0.endUTC > day.dayStartUTC }
            .sorted { $0.startUTC < $1.startUTC }
    }

    private func personalEvents(on day: CalendarDay) -> [ManualPersonalEvent] {
        viewModel.manualPersonalEvents
            .filter { $0.startUTC < day.dayEndUTC && $0.endUTC > day.dayStartUTC }
            .sorted { $0.startUTC < $1.startUTC }
    }

    private func showTripFromDayDetail(_ tripID: String) {
        selectedDay = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            selectedTripID = tripID
        }
    }

    private func showOperationalEventFromDayDetail(_ event: ManualOperationalEvent) {
        selectedDay = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            showManualOperationalEvent(event)
        }
    }

    private func showPersonalEventFromDayDetail(_ event: ManualPersonalEvent) {
        selectedDay = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            showManualPersonalEvent(event)
        }
    }

    // MARK: Navigation helpers

    private var bidPeriodRangeLabel: String {
        guard let bp = activeHeaderBidPeriod else { return "" }
        // `startDateUTC` / `endDateUTC` are operational 03:00 ANC boundaries. The
        // header describes the visible 4/8-week calendar grid, so use the first
        // and last rendered UTC date cells instead of the exclusive boundary.
        let startDateUTC = bp.days.first?.dayStartUTC ?? bp.startDateUTC
        let endDateUTC = bp.days.last?.dayStartUTC ?? bp.endDateUTC
        let start = Self.dateRangeFormatter.string(from: startDateUTC)
        let end = Self.dateRangeFormatter.string(from: endDateUTC)
        let year = Self.yearFormatter.string(from: endDateUTC)
        return "\(start) – \(end), \(year)"
    }

    private var previousBPLabel: String {
        guard let bp = activeHeaderBidPeriod,
              let prev = bidPeriod(for: bp.startDateUTC.addingTimeInterval(-1), domicile: domicile) else {
            return "Prev"
        }
        return prev.id
    }

    private var nextBPLabel: String {
        guard let bp = activeHeaderBidPeriod,
              let next = bidPeriod(for: bp.endDateUTC, domicile: domicile) else {
            return "Next"
        }
        return next.id
    }

    private func loadBidPeriod(for date: Date) {
        guard presentationState.activeInstanceID == instanceID else { return }
        currentBidPeriod = bidPeriod(for: date, domicile: domicile)
        headerBidPeriod = currentBidPeriod
        // refreshCalendarLayouts fires via onChange(of: currentBidPeriod)
    }

    /// Rebuilds layout cache for all displayed BP sections.
    /// Called on schedule change, BP navigation, or initial load.
    /// selectedTripID changes do NOT call this — segments are independent of selection.
    private func refreshCalendarLayouts() {
        // Scroll geometry updates reuse the same bounded iPad window instead of
        // regenerating every BP's calendar days on each measurement/frame.
        cachedWindowSections = makeBidPeriodSections()
        cachedWindowKey = calendarWindowKey
        let trips = normalizeCalendarTrips(from: viewModel.crewAccessSchedules)
        cachedAllTrips = trips
        var cache: [String: CalendarBPLayout] = [:]
        for section in displayedBidPeriodSections {
            let bp = section.bidPeriod
            let grid = iPadCalendarGrid(for: bp, domicile: domicile)
            let days = grid.map(\.calendarDay)
            let bpTrips = visibleTrips(in: bp, trips: trips)
            let bpManualEvents = visibleManualOperationalEvents(in: bp, events: viewModel.manualOperationalEvents)
            let segs = segmentsByDayIndex(for: bpTrips, manualOperationalEvents: bpManualEvents, days: days)
            let byID = Dictionary(uniqueKeysWithValues: bpTrips.map { ($0.id, $0) })
            let manualByID = Dictionary(uniqueKeysWithValues: bpManualEvents.map { (manualOperationalSegmentID(for: $0), $0) })
            cache[bp.id] = CalendarBPLayout(
                grid: grid,
                segmentsByDayIndex: segs,
                tripsByID: byID,
                manualOperationalEventsBySegmentID: manualByID,
                weeks: Dictionary(uniqueKeysWithValues: section.rowRange.map { week in
                    (week, makeCalendarWeekLayout(gridDays: grid, segmentsByDayIndex: segs, weekIndex: week))
                })
            )
        }
        bpLayoutCache = cache
        dayLayerCache = buildDayLayerCache(from: cache)
        if presentationState.activeInstanceID == instanceID, let panel = selectedEventPanel {
            let layer = dayLayerCache[panel.day.displayDateKey]
            let available = (layer?.personalChips ?? []) + (layer?.bidEventChips ?? [])
            let chips = panel.chips.compactMap { previous in available.first { $0.id == previous.id } }
            selectedEventPanel = chips.isEmpty ? nil : CalendarEventPanelSelection(day: panel.day, chips: chips)
        }
    }

    private func buildDayLayerCache(from layoutCache: [String: CalendarBPLayout]) -> [String: IPadCalendarDayLayerData] {
        var cache: [String: IPadCalendarDayLayerData] = [:]
        for section in displayedBidPeriodSections {
            let bp = section.bidPeriod
            let grid = layoutCache[bp.id]?.grid ?? iPadCalendarGrid(for: bp, domicile: domicile)
            for gridDay in grid where !gridDay.isOverflow {
                cache[gridDay.calendarDay.displayDateKey] = dayLayerData(for: gridDay, in: bp)
            }
        }
        return cache
    }

    private func navigateToPreviousBP() {
        guard presentationState.activeInstanceID == instanceID else { return }
        guard let bp = activeHeaderBidPeriod,
              let prev = bidPeriod(for: bp.startDateUTC.addingTimeInterval(-1), domicile: domicile) else { return }
        currentBidPeriod = prev
        headerBidPeriod = prev
    }

    private func navigateToNextBP() {
        guard presentationState.activeInstanceID == instanceID else { return }
        guard let bp = activeHeaderBidPeriod,
              let next = bidPeriod(for: bp.endDateUTC, domicile: domicile) else { return }
        currentBidPeriod = next
        headerBidPeriod = next
    }

    private var activeHeaderBidPeriod: CalendarBidPeriod? {
        headerBidPeriod ?? currentBidPeriod
    }
}

private struct IPadVisibleBidPeriod: Equatable {
    let id: String
    let weekIndex: Int
    let minY: CGFloat
    let contentMinY: CGFloat
    let height: CGFloat
    let viewport: CGSize
    let windowID: String
    let domicile: String
}

/// Native frames are checked against the active ScrollGeometry sample before use.
private struct CalendarRowMeasurement: View {
    let bidPeriodID: String
    let weekIndex: Int
    let viewport: CGSize
    let windowID: String
    let domicile: String

    var body: some View {
        GeometryReader { geometry in
            Color.clear.preference(
                key: IPadVisibleBidPeriodPreferenceKey.self,
                value: [IPadVisibleBidPeriod(
                    id: bidPeriodID, weekIndex: weekIndex,
                    minY: geometry.frame(in: .named("ipadCalendarScroll")).minY,
                    contentMinY: geometry.frame(in: .named("ipadCalendarContent")).minY,
                    height: geometry.size.height, viewport: viewport,
                    windowID: windowID, domicile: domicile
                )]
            )
        }
    }
}

private struct IPadBidPeriodGridSection: Identifiable {
    let bidPeriod: CalendarBidPeriod
    let rowRange: Range<Int>

    var id: String { bidPeriod.id }
}

private struct IPadVisibleBidPeriodPreferenceKey: PreferenceKey {
    static var defaultValue: [IPadVisibleBidPeriod] = []

    static func reduce(value: inout [IPadVisibleBidPeriod], nextValue: () -> [IPadVisibleBidPeriod]) {
        value.append(contentsOf: nextValue())
    }
}

private struct IPadRowTripSpan: Identifiable {
    let id: String
    let tripID: String
    let lane: Int
    let startRowFraction: Double
    let endRowFraction: Double
    let regressedRanges: [ClosedRange<Double>]
    /// True when any segment of this span has a local-time regression.
    /// Used to paint the trailing portion of the bar orange when the
    /// normalised regressedRanges collapse to zero width (a known edge case
    /// where arrival == span end, making both bounds equal after clamping).
    let hasRegression: Bool
}

private enum IPadCalendarFinancialIndicator {
    case smallCheck
    case bigCheck
}

private struct IPadCalendarDayLayerData {
    let payPeriodLabel: String?
    let financialIndicator: IPadCalendarFinancialIndicator?
    let personalChips: [IPadCalendarEventChip]
    let bidEventChips: [IPadCalendarEventChip]

    static let empty = IPadCalendarDayLayerData(
        payPeriodLabel: nil,
        financialIndicator: nil,
        personalChips: [],
        bidEventChips: []
    )
}

private struct IPadCalendarEventChip: Identifiable, Equatable {
    enum Layer: Equatable {
        case bid
        case personal(IPadCalendarPersonalWarningState)
        case operational
    }

    let id: String
    let title: String
    let compactTitle: String
    let layer: Layer
    var manualPersonalEventID: UUID? = nil
}

private enum IPadCalendarPersonalWarningState: Equatable {
    case normal
    case yellow
    case orange
    case red
    case expired
}

private enum IPadCalendarCycleData {
    static func financialIndicator(for dateKey: String) -> IPadCalendarFinancialIndicator? {
#if DEBUG
        if NativeLayoutUITestFixture.hidesCompanyCalendarEvents { return nil }
#endif
        guard let event = BidPeriodCalendarEventService.financialEvents(on: dateKey).first else {
            return nil
        }
        switch event.kind {
        case .payDay:
            return .smallCheck
        case .enhancedPayDay:
            return .bigCheck
        default:
            return nil
        }
    }

    static func bidEventChips(for dateKey: String, qualification: PilotQualification) -> [IPadCalendarEventChip] {
#if DEBUG
        if NativeLayoutUITestFixture.hidesCompanyCalendarEvents { return [] }
#endif
        return BidPeriodCalendarEventService.bidEvents(on: dateKey, qualification: qualification).map { event in
            IPadCalendarEventChip(
                id: event.id,
                title: event.title,
                compactTitle: event.compactTitle,
                layer: .bid
            )
        }
    }

    static func daysFromToday(to dateKey: String) -> Int? {
        guard let target = date(from: dateKey) else { return nil }
        let todayKey = dateFormatter.string(from: Date())
        guard let today = date(from: todayKey) else { return nil }
        return calendar.dateComponents([.day], from: today, to: target).day
    }

    static func personalWarningState(daysRemaining: Int?) -> IPadCalendarPersonalWarningState {
        guard let daysRemaining else { return .normal }
        if daysRemaining < 0 { return .expired }
        if daysRemaining < 30 { return .red }
        if daysRemaining < 60 { return .orange }
        if daysRemaining <= 90 { return .yellow }
        return .normal
    }

    private static func date(from key: String) -> Date? {
        dateFormatter.date(from: key)
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private func rowTripSpans(
    from rowSegments: [CalendarSegment],
    gridDays: [IPadCalendarGridDay]
) -> [IPadRowTripSpan] {
    let dayByIndex = Dictionary(uniqueKeysWithValues: gridDays.map { ($0.calendarDay.index, $0.calendarDay) })
    let sorted = rowSegments.sorted { lhs, rhs in
        if lhs.tripID != rhs.tripID { return lhs.tripID < rhs.tripID }
        if lhs.lane != rhs.lane { return lhs.lane < rhs.lane }
        if lhs.dayIndex != rhs.dayIndex { return lhs.dayIndex < rhs.dayIndex }
        return lhs.startFraction < rhs.startFraction
    }

    var spans: [IPadRowTripSpan] = []
    var current: (tripID: String, lane: Int, startDay: CalendarDay, endDay: CalendarDay, start: Double, end: Double, ranges: [ClosedRange<Double>], hasRegression: Bool)?

    func rowFraction(day: CalendarDay, fraction: Double) -> Double {
        (Double(day.weekdayIndex) + fraction) / 7
    }

    func appendCurrent() {
        guard let current else { return }
        let start = rowFraction(day: current.startDay, fraction: current.start)
        let end = rowFraction(day: current.endDay, fraction: current.end)
        guard end > start else { return }
        let normalizedRanges = current.ranges.compactMap { range -> ClosedRange<Double>? in
            let lower = (range.lowerBound - start) / (end - start)
            let upper = (range.upperBound - start) / (end - start)
            let clampedLower = min(max(lower, 0), 1)
            let clampedUpper = min(max(upper, 0), 1)
            guard clampedUpper > clampedLower else { return nil }
            return clampedLower...clampedUpper
        }
        spans.append(IPadRowTripSpan(
            id: "\(current.tripID)-\(current.lane)-\(current.startDay.index)-\(current.endDay.index)",
            tripID: current.tripID,
            lane: current.lane,
            startRowFraction: start,
            endRowFraction: end,
            regressedRanges: normalizedRanges,
            hasRegression: current.hasRegression
        ))
    }

    for segment in sorted {
        guard let day = dayByIndex[segment.dayIndex] else { continue }
        let segmentRanges: [ClosedRange<Double>] = segment.regressedRange.map {
            rowFraction(day: day, fraction: $0.lowerBound)...rowFraction(day: day, fraction: $0.upperBound)
        }.map { [$0] } ?? []

        let segmentHasRegression = segment.hasLocalTimeRegression

        if let existing = current,
           existing.tripID == segment.tripID,
           existing.lane == segment.lane,
           existing.endDay.index + 1 == day.index,
           abs(existing.end - 1) < 0.000001,
           abs(segment.startFraction) < 0.000001 {
            current = (
                existing.tripID,
                existing.lane,
                existing.startDay,
                day,
                existing.start,
                segment.endFraction,
                existing.ranges + segmentRanges,
                existing.hasRegression || segmentHasRegression
            )
        } else {
            appendCurrent()
            current = (
                segment.tripID,
                segment.lane,
                day,
                day,
                segment.startFraction,
                segment.endFraction,
                segmentRanges,
                segmentHasRegression
            )
        }
    }

    appendCurrent()
    return spans.sorted { lhs, rhs in
        if lhs.lane != rhs.lane { return lhs.lane < rhs.lane }
        if lhs.startRowFraction != rhs.startRowFraction { return lhs.startRowFraction < rhs.startRowFraction }
        return lhs.tripID < rhs.tripID
    }
}

// MARK: - Day Cell

private struct CalendarDayCell: View {
    @Environment(\.colorScheme) private var colorScheme

    let gridDay: IPadCalendarGridDay
    let payPeriodLabel: String?
    let financialIndicator: IPadCalendarFinancialIndicator?
    let personalChips: [IPadCalendarEventChip]
    let bidEventChips: [IPadCalendarEventChip]
    let onManualPersonalEventTap: (UUID) -> Void
    let onDayTap: (() -> Void)?
    /// Invoked when the event stack is tapped. The panel itself is rendered by the
    /// calendar view, centered on screen — a day cell is far too narrow to show
    /// full event titles.
    let onEventStackTap: (([IPadCalendarEventChip]) -> Void)?
    let usesCompactPhoneLayout: Bool

    @State private var isShowingPayPeriodPopover = false

    struct Metrics {
        let dateHeaderHeight: CGFloat = 28
        let laneHeight: CGFloat = 18
        let laneSpacing: CGFloat = 1
        let barTopPadding: CGFloat = 7
        let layerHorizontalInset: CGFloat = 5
        let eventStackBottomPadding: CGFloat = 2.5
    }

    static let metrics = Metrics()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "d"
        return f
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "MMM"
        return f
    }()

    // Shared static calendar: these properties run for every visible day cell, and
    // per-access Calendar(identifier:) construction was measurable in open latency.
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private var dayDate: Date { gridDay.calendarDay.dayStartUTC }
    private var isToday: Bool {
        let cell = Self.utcCalendar.dateComponents([.year, .month, .day], from: dayDate)
        let local = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return cell.year == local.year && cell.month == local.month && cell.day == local.day
    }
    private var isSunday: Bool { gridDay.calendarDay.weekdayIndex == 0 }
    private var isSaturday: Bool { gridDay.calendarDay.weekdayIndex == 6 }
    private var isFirstOfMonth: Bool {
        Self.utcCalendar.component(.day, from: dayDate) == 1
    }
    private var isPayPeriodStart: Bool {
        !gridDay.isOverflow && gridDay.calendarDay.index % 28 == 0
    }
    private var eventStackChips: [IPadCalendarEventChip] {
        bidEventChips + personalChips
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            cellBackground

            HStack(alignment: .firstTextBaseline, spacing: usesCompactPhoneLayout ? 0 : 3) {
                Group {
                    if isToday {
                        Text(Self.dayFormatter.string(from: dayDate))
                            .font(.system(size: usesCompactPhoneLayout ? 14 : 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(
                                width: usesCompactPhoneLayout ? 20 : 26,
                                height: usesCompactPhoneLayout ? 22 : 26
                            )
                            .background(Circle().fill(Color.accentColor))
                    } else {
                        Text(Self.dayFormatter.string(from: dayDate))
                            .font(.system(
                                size: usesCompactPhoneLayout ? 14 : 16,
                                weight: gridDay.isOverflow ? .light : .semibold
                            ))
                            .foregroundStyle(gridDay.isOverflow ? .tertiary : .primary)
                            .frame(
                                width: usesCompactPhoneLayout ? 20 : 26,
                                height: usesCompactPhoneLayout ? 22 : 26
                            )
                    }
                }
                if isFirstOfMonth || gridDay.calendarDay.index == 0 {
                    Text(Self.monthFormatter.string(from: dayDate).uppercased())
                        .font(.system(size: usesCompactPhoneLayout ? 7.5 : 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.leading, usesCompactPhoneLayout ? 2 : 5)
            .padding(.top, 3)
            .contentShape(Rectangle())
            .onTapGesture {
                onDayTap?()
            }

            if let financialIndicator {
                financialBadge(financialIndicator)
                    .padding(.top, 5)
                    .padding(.trailing, usesCompactPhoneLayout ? 3 : 6)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
            }

            if !eventStackChips.isEmpty {
                eventStack
                    .padding(.horizontal, Self.metrics.layerHorizontalInset)
                    .padding(.bottom, Self.metrics.eventStackBottomPadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .zIndex(3)
            }
        }
        .opacity(gridDay.isOverflow ? 0.35 : 1)
    }

    @ViewBuilder
    private var cellBackground: some View {
        if isSunday {
            Color.red.opacity(0.10)
        } else if isSaturday {
            Color.blue.opacity(0.08)
        } else {
            Color.clear
        }
    }

    private func payPeriodRibbon(label: String) -> some View {
        Button {
            isShowingPayPeriodPopover = true
        } label: {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: payPeriodRibbonColors,
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pay Period starts: \(label)")
        .popover(isPresented: $isShowingPayPeriodPopover, arrowEdge: .leading) {
            Text(label)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var payPeriodRibbonColors: [Color] {
        if colorScheme == .light {
            [
                Color(hex: "#301506").opacity(0.92),
                Color(hex: "#301506").opacity(0.36),
                Color(hex: "#301506").opacity(0.02)
            ]
        } else {
            [
                Color(hex: "#FCB900"),
                Color(hex: "#301504")
            ]
        }
    }

    private func financialBadge(_ indicator: IPadCalendarFinancialIndicator) -> some View {
        let isBigCheck = indicator == .bigCheck
        return Image(systemName: isBigCheck ? "dollarsign.circle.fill" : "dollarsign.circle")
            .font(.system(
                size: usesCompactPhoneLayout ? (isBigCheck ? 10 : 9) : (isBigCheck ? 15 : 13),
                weight: isBigCheck ? .semibold : .medium
            ))
            .foregroundStyle(isBigCheck ? Color(hex: "#FCB900") : Color(hex: "#B8871B"))
            .shadow(color: isBigCheck ? Color(hex: "#FCB900").opacity(0.28) : .clear, radius: 4)
            .accessibilityLabel(isBigCheck ? "Big check payday" : "Small check payday")
    }

    private var personalStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(personalChips) { chip in
                personalChipView(chip)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func personalChipView(_ chip: IPadCalendarEventChip) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(eventColor(for: chip.layer))
                .frame(width: 5, height: 5)
            Text(chip.compactTitle)
                .font(.system(size: usesCompactPhoneLayout ? 9 : 10, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(eventForegroundColor(for: chip.layer))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(eventFillColor(for: chip.layer))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(eventColor(for: chip.layer).opacity(0.28), lineWidth: 0.7)
        )
        .accessibilityLabel(chip.title)
    }

    private var eventStack: some View {
        Button {
            if eventStackChips.count == 1,
               let eventID = eventStackChips.first?.manualPersonalEventID {
                onManualPersonalEventTap(eventID)
            } else {
                onEventStackTap?(eventStackChips)
            }
        } label: {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color(.separator).opacity(0.35))
                    .frame(height: 0.7)

                HStack(spacing: 5) {
                    if let chip = eventStackChips.first {
                        eventChipView(chip)
                    }

                    if eventStackChips.count > 1 {
                        Text("+\(eventStackChips.count - 1)")
                            .font(.system(size: usesCompactPhoneLayout ? 9 : 11, weight: .bold, design: .rounded))
                            .foregroundStyle(eventForegroundColor(for: eventStackChips.first?.layer ?? .bid))
                            .frame(height: 15)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .center)
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, alignment: .bottom)
            .background(Color(.secondarySystemBackground).opacity(0.74))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(eventStackChips.map(\.title).joined(separator: ", "))
    }

    private func eventChipView(_ chip: IPadCalendarEventChip) -> some View {
        Text(chip.compactTitle)
            .font(.system(size: usesCompactPhoneLayout ? 9 : 10, weight: .bold, design: .rounded))
            .foregroundStyle(eventForegroundColor(for: chip.layer))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: 15)
    }

    private func eventColor(for layer: IPadCalendarEventChip.Layer) -> Color {
        calendarEventColor(for: layer)
    }

    private func eventFillColor(for layer: IPadCalendarEventChip.Layer) -> Color {
        calendarEventFillColor(for: layer)
    }

    private func eventForegroundColor(for layer: IPadCalendarEventChip.Layer) -> Color {
        calendarEventForegroundColor(for: layer, colorScheme: colorScheme)
    }
}

// Shared by CalendarDayCell chips and the centered event list panel.
private func calendarEventColor(for layer: IPadCalendarEventChip.Layer) -> Color {
    switch layer {
    case .bid:
        return Color(hex: "#B8871B")
    case .personal(let state):
        switch state {
        case .normal:
            return .teal
        case .yellow:
            return .yellow
        case .orange:
            return .orange
        case .red, .expired:
            return .red
        }
    case .operational:
        return .cyan
    }
}

private func calendarEventFillColor(for layer: IPadCalendarEventChip.Layer) -> Color {
    switch layer {
    case .personal(.expired):
        return .red.opacity(0.24)
    case .bid, .personal(_), .operational:
        return calendarEventColor(for: layer).opacity(0.14)
    }
}

private func calendarEventForegroundColor(for layer: IPadCalendarEventChip.Layer, colorScheme: ColorScheme) -> Color {
    switch layer {
    case .personal(.expired):
        return .red
    case .bid:
        return colorScheme == .dark ? Color(hex: "#FFB500") : Color(hex: "#301506")
    case .personal(_), .operational:
        return calendarEventColor(for: layer)
    }
}

private struct CalendarDaySelection: Identifiable {
    let day: CalendarDay
    var id: String { day.displayDateKey }
}

private struct CalendarEventPanelSelection: Identifiable {
    let day: CalendarDay
    let chips: [IPadCalendarEventChip]
    var id: String { day.displayDateKey }
}

/// iPhone calendar presentation for a manual personal event. This mirrors the
/// centered trip timeline popup instead of taking over the screen as a sheet.
private struct CalendarPersonalEventPopup: View {
    let event: ManualPersonalEvent
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

            ManualEventDetailSheet(
                personalEvent: event,
                onDismiss: onDismiss
            )
            .frame(maxWidth: 460, maxHeight: 360)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.systemBackground))
                    .shadow(color: .black.opacity(0.24), radius: 20, y: 8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
        }
    }
}

/// Wide, screen-centered list of a day's event chips. The in-cell stack only has
/// the day-column width, which truncates every title; tapping it opens this panel.
private struct CalendarEventListPanel: View {
    @Environment(\.colorScheme) private var colorScheme

    let selection: CalendarEventPanelSelection
    let onManualPersonalEventTap: (UUID) -> Void
    let onDismiss: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, MMM d, yyyy"
        return formatter
    }()

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(Self.dateFormatter.string(from: selection.day.dayStartUTC))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                .padding(.bottom, 10)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(selection.chips) { chip in
                        if let eventID = chip.manualPersonalEventID {
                            Button {
                                onManualPersonalEventTap(eventID)
                            } label: {
                                row(chip, showsChevron: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            row(chip, showsChevron: false)
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 420, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.systemBackground))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
            )
            .padding(.horizontal, 32)
        }
    }

    private func row(_ chip: IPadCalendarEventChip, showsChevron: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(calendarEventColor(for: chip.layer))
                .frame(width: 9, height: 9)
            Text(chip.title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(calendarEventForegroundColor(for: chip.layer, colorScheme: colorScheme))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct CalendarDayDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let selection: CalendarDaySelection
    let trips: [CalendarTrip]
    let operationalEvents: [ManualOperationalEvent]
    let personalEvents: [ManualPersonalEvent]
    let personalIndicators: [IPadCalendarEventChip]
    let bidEvents: [IPadCalendarEventChip]
    let financialIndicator: IPadCalendarFinancialIndicator?
    let onTripTap: (String) -> Void
    let onOperationalEventTap: (ManualOperationalEvent) -> Void
    let onPersonalEventTap: (ManualPersonalEvent) -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            List {
                if trips.isEmpty,
                   operationalEvents.isEmpty,
                   personalEvents.isEmpty,
                   personalIndicators.isEmpty,
                   bidEvents.isEmpty,
                   financialIndicator == nil {
                    ContentUnavailableView(
                        "No Events",
                        systemImage: "calendar",
                        description: Text("Nothing is scheduled for this day.")
                    )
                }

                if !trips.isEmpty {
                    Section("Flights") {
                        ForEach(trips, id: \.id) { trip in
                            Button {
                                onTripTap(trip.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Trip \(trip.pairing)")
                                        .font(.headline)
                                    Text(tripBarLabel(for: trip))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    ForEach(legs(on: selection.day, in: trip), id: \.id) { leg in
                                        Text(legSummary(leg))
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !operationalEvents.isEmpty {
                    Section("Operational") {
                        ForEach(operationalEvents) { event in
                            Button {
                                onOperationalEventTap(event)
                            } label: {
                                Label(event.code.rawValue, systemImage: "airplane.circle.fill")
                            }
                        }
                    }
                }

                if !personalEvents.isEmpty || !personalIndicators.isEmpty {
                    Section("Personal") {
                        ForEach(personalEvents) { event in
                            Button {
                                onPersonalEventTap(event)
                            } label: {
                                Label(event.code.rawValue, systemImage: "person.crop.circle")
                            }
                        }
                        ForEach(personalIndicators) { indicator in
                            Label(indicator.title, systemImage: "person.crop.circle")
                        }
                    }
                }

                if !bidEvents.isEmpty {
                    Section("Bid") {
                        ForEach(bidEvents) { event in
                            Label(event.title, systemImage: "doc.text")
                        }
                    }
                }

                if let financialIndicator {
                    Section("Financial") {
                        Label(
                            financialIndicator == .bigCheck ? "+Pay Day" : "Pay Day",
                            systemImage: "dollarsign.circle.fill"
                        )
                    }
                }
            }
            .navigationTitle(Self.dateFormatter.string(from: selection.day.dayStartUTC))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func legs(on day: CalendarDay, in trip: CalendarTrip) -> [TripLeg] {
        trip.legs.filter { leg in
            guard let departure = LegConnectionTextBuilder.parseUTC(leg.depUTC),
                  let arrival = LegConnectionTextBuilder.parseUTC(leg.arrUTC) else {
                return false
            }
            return departure < day.dayEndUTC && arrival > day.dayStartUTC
        }
    }

    private func legSummary(_ leg: TripLeg) -> String {
        // displayFlightNumberText is the canonical flight label (handles DH/CML
        // prefixes and airline-code normalization consistently with Timeline).
        "\(leg.displayFlightNumberText)  \(leg.depAirport)-\(leg.arrAirport)  \(leg.depLocal)-\(leg.arrLocal)"
    }
}

// MARK: - Layout cache type

/// Pre-computed layout for one Bid Period. Independent of selectedTripID.
private struct CalendarBPLayout {
    let grid: [IPadCalendarGridDay]
    let segmentsByDayIndex: [Int: [CalendarSegment]]
    let tripsByID: [String: CalendarTrip]
    let manualOperationalEventsBySegmentID: [String: ManualOperationalEvent]
    let weeks: [Int: CalendarWeekLayout]
}

/// Normalized spans are independent of the viewport and selection. Pixel sizes
/// and selected highlighting are still resolved by the live row view.
private struct CalendarWeekLayout {
    let days: [IPadCalendarGridDay]
    let spans: [IPadRowTripSpan]
}

private func makeCalendarWeekLayout(
    gridDays: [IPadCalendarGridDay],
    segmentsByDayIndex: [Int: [CalendarSegment]],
    weekIndex: Int
) -> CalendarWeekLayout {
    let days = (0..<7).compactMap { column -> IPadCalendarGridDay? in
        let index = weekIndex * 7 + column
        return gridDays.indices.contains(index) ? gridDays[index] : nil
    }
    let segments = days.flatMap { day -> [CalendarSegment] in
        guard !day.isOverflow else { return [] }
        return segmentsByDayIndex[day.calendarDay.index] ?? []
    }
    return CalendarWeekLayout(days: days, spans: rowTripSpans(from: segments, gridDays: days))
}

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)

        let red: Double
        let green: Double
        let blue: Double
        switch cleaned.count {
        case 6:
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        default:
            red = 0
            green = 0
            blue = 0
        }

        self.init(red: red, green: green, blue: blue)
    }
}

#if canImport(UIKit)
enum BidPeriodPDFExportRenderer {
    enum ExportError: LocalizedError {
        case bidPeriodUnavailable
        case rendererUnavailable

        var errorDescription: String? {
            switch self {
            case .bidPeriodUnavailable:
                return "The current bid period could not be resolved."
            case .rendererUnavailable:
                return "The PDF renderer could not create output."
            }
        }
    }

    @MainActor
    static func renderPDF(
        selectedBidPeriodID: String?,
        crewAccessSchedules: [PayPeriodSchedule],
        manualOperationalEvents: [ManualOperationalEvent],
        manualPersonalEvents: [ManualPersonalEvent],
        crewDomicile: CrewBase,
        pilotQualification: PilotQualification,
        includeBidLayer: Bool,
        includePersonalLayer: Bool,
        faaMedicalExpiryDate: String,
        passportExpiryDate: String,
        chinaVisaExpiryDate: String
    ) throws -> URL {
        let domicile = crewDomicile.rawValue
        let resolvedBidPeriod = selectedBidPeriodID.flatMap { bidPeriod(identifier: $0, domicile: domicile) }
            ?? bidPeriod(for: Date(), domicile: domicile)
        guard let bidPeriod = resolvedBidPeriod else {
            throw ExportError.bidPeriodUnavailable
        }

        let pageSize = CGSize(width: 612, height: 792)
        let content = BidPeriodPDFExportView(
            bidPeriod: bidPeriod,
            crewAccessSchedules: crewAccessSchedules,
            manualOperationalEvents: manualOperationalEvents,
            manualPersonalEvents: manualPersonalEvents,
            crewDomicile: crewDomicile,
            pilotQualification: pilotQualification,
            includeBidLayer: includeBidLayer,
            includePersonalLayer: includePersonalLayer,
            faaMedicalExpiryDate: faaMedicalExpiryDate,
            passportExpiryDate: passportExpiryDate,
            chinaVisaExpiryDate: chinaVisaExpiryDate,
            generatedAt: Date()
        )
        .frame(width: pageSize.width, height: pageSize.height)
        .environment(\.colorScheme, .light)

        let imageRenderer = ImageRenderer(content: content)
        imageRenderer.proposedSize = ProposedViewSize(width: pageSize.width, height: pageSize.height)
        imageRenderer.scale = 2

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripDataHub_\(bidPeriod.id)_Calendar.pdf")
        try? FileManager.default.removeItem(at: url)

        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let pdfContext = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw ExportError.rendererUnavailable
        }

        pdfContext.beginPDFPage(nil)
        imageRenderer.render { _, renderInContext in
            renderInContext(pdfContext)
        }
        pdfContext.endPDFPage()
        pdfContext.closePDF()

        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ExportError.rendererUnavailable
        }
        return url
    }
}

private struct BidPeriodPDFExportView: View {
    let bidPeriod: CalendarBidPeriod
    let crewAccessSchedules: [PayPeriodSchedule]
    let manualOperationalEvents: [ManualOperationalEvent]
    let manualPersonalEvents: [ManualPersonalEvent]
    let crewDomicile: CrewBase
    let pilotQualification: PilotQualification
    let includeBidLayer: Bool
    let includePersonalLayer: Bool
    let faaMedicalExpiryDate: String
    let passportExpiryDate: String
    let chinaVisaExpiryDate: String
    let generatedAt: Date

    private let pageMargin: CGFloat = 24
    private let weekdayLabels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private var gridDays: [IPadCalendarGridDay] {
        iPadCalendarGrid(for: bidPeriod, domicile: crewDomicile.rawValue)
    }

    private var calendarTrips: [CalendarTrip] {
        normalizeCalendarTrips(from: crewAccessSchedules)
    }

    private var tripsByID: [String: CalendarTrip] {
        Dictionary(uniqueKeysWithValues: visibleTrips(in: bidPeriod, trips: calendarTrips).map { ($0.id, $0) })
    }

    private var manualOperationalEventsBySegmentID: [String: ManualOperationalEvent] {
        Dictionary(uniqueKeysWithValues: visibleManualOperationalEvents(in: bidPeriod, events: manualOperationalEvents).map {
            (manualOperationalSegmentID(for: $0), $0)
        })
    }

    private var segmentsByDayIndex: [Int: [CalendarSegment]] {
        let days = gridDays.map(\.calendarDay)
        let tripSegments = visibleTrips(in: bidPeriod, trips: calendarTrips)
            .flatMap { printSegments(trip: $0, days: days) }
        let manualSegments = visibleManualOperationalEvents(in: bidPeriod, events: manualOperationalEvents)
            .flatMap { buildSegments(event: $0, days: days) }
        return Dictionary(grouping: assignLanes(to: tripSegments + manualSegments), by: \.dayIndex)
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            weekdayHeader
            calendarGrid
        }
        .padding(pageMargin)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TripDataHub")
                    .font(.system(size: 18, weight: .bold))
                Text("\(bidPeriod.id) Calendar")
                    .font(.system(size: 12, weight: .semibold))
                Text(bidPeriodRangeText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.72))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text("Crew Domicile: \(crewDomicile.rawValue)")
                    .font(.system(size: 11, weight: .semibold))
                Text("Generated \(generatedAtText)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.66))
                Text("Operational > Bid > Personal")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.58))
            }
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(weekdayLabels, id: \.self) { label in
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.62))
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .background(Color.black.opacity(0.04))
                    .overlay(Rectangle().stroke(Color.black.opacity(0.16), lineWidth: 0.5))
            }
        }
    }

    private var calendarGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<8, id: \.self) { row in
                exportRow(row)
                .frame(maxHeight: .infinity)
            }
        }
        .overlay(Rectangle().stroke(Color.black.opacity(0.28), lineWidth: 0.8))
    }

    private func exportRow(_ row: Int) -> some View {
        let rowDays = (0..<7).compactMap { column -> IPadCalendarGridDay? in
            let index = row * 7 + column
            guard gridDays.indices.contains(index) else { return nil }
            return gridDays[index]
        }
        let rowSegments = rowDays.flatMap { gridDay -> [CalendarSegment] in
            guard !gridDay.isOverflow else { return [] }
            return segmentsByDayIndex[gridDay.calendarDay.index] ?? []
        }
        let spans = rowTripSpans(from: rowSegments, gridDays: rowDays)

        return GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(rowDays.enumerated()), id: \.offset) { _, gridDay in
                        exportDayCell(gridDay)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                let contentFrame = CGRect(
                    x: 0,
                    y: 24,
                    width: geometry.size.width,
                    height: max(geometry.size.height - 40, 1)
                )

                ForEach(spans) { span in
                    let x = contentFrame.minX + CGFloat(span.startRowFraction) * contentFrame.width + 3
                    let width = max(
                        CGFloat(span.endRowFraction - span.startRowFraction) * contentFrame.width - 6,
                        1
                    )
                    let y = contentFrame.minY + CGFloat(span.lane) * 12
                    exportOperationalSpan(span)
                        .frame(width: width, height: 10)
                        .offset(x: x, y: y)
                }

                if row == 4 {
                    Rectangle()
                        .fill(Color.black.opacity(0.30))
                        .frame(height: 1.25)
                        .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        }
    }

    private func exportDayCell(_ gridDay: IPadCalendarGridDay) -> some View {
        let day = gridDay.calendarDay
        let stackItems = gridDay.isOverflow ? [] : stackChips(for: day)
        let financial = gridDay.isOverflow ? nil : IPadCalendarCycleData.financialIndicator(for: day.displayDateKey)

        return ZStack(alignment: .topLeading) {
            dayBackground(for: day)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top) {
                    Text(dayNumberText(for: day))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(gridDay.isOverflow ? Color.black.opacity(0.36) : Color.black)
                    if shouldShowMonth(for: day) {
                        Text(monthText(for: day))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.58))
                    }
                    Spacer(minLength: 2)
                    if let financial {
                        Image(systemName: financial == .bigCheck ? "dollarsign.circle.fill" : "dollarsign.circle")
                            .font(.system(size: financial == .bigCheck ? 11 : 10, weight: .bold))
                            .foregroundStyle(Color(hex: "#8A6410"))
                    }
                }
                .frame(height: 13)

                Color.clear.frame(maxHeight: .infinity)

                if !stackItems.isEmpty {
                    stackList(stackItems)
                } else {
                    Color.clear.frame(height: 12)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 4)
            .padding(.vertical, 3)
        }
        .opacity(gridDay.isOverflow ? 0.35 : 1)
        .overlay(Rectangle().stroke(Color.black.opacity(0.16), lineWidth: 0.5))
    }

    private func exportOperationalSpan(_ span: IPadRowTripSpan) -> some View {
        Text(operationalLabel(for: span.tripID))
            .font(.system(size: 7.5, weight: .bold))
            .foregroundStyle(Color(hex: "#06263D"))
            .lineLimit(1)
            .minimumScaleFactor(0.62)
            .frame(maxWidth: .infinity, minHeight: 10, alignment: .center)
            .padding(.horizontal, 3)
            .background(
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(operationFillColor(for: span.tripID))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .stroke(Color(hex: "#0C5D85").opacity(0.45), lineWidth: 0.4)
            )
    }

    private func stackList(_ chips: [IPadCalendarEventChip]) -> some View {
        VStack(spacing: 1) {
            ForEach(chips) { chip in
                stackBar(chip)
            }
        }
    }

    private func stackBar(_ chip: IPadCalendarEventChip) -> some View {
        Text(chip.compactTitle)
            .font(.system(size: 6.6, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.56)
            .foregroundStyle(stackTextColor(for: chip))
            .frame(maxWidth: .infinity, minHeight: 8, alignment: .center)
            .background(Color.black.opacity(0.035))
            .overlay(Rectangle().stroke(Color.black.opacity(0.13), lineWidth: 0.35))
    }

    private func stackTextColor(for chip: IPadCalendarEventChip) -> Color {
        if case .bid = chip.layer {
            return Color(hex: "#301506")
        }
        return Color.teal.opacity(0.92)
    }

    private func stackBar(_ summary: (title: String, overflow: Int, isBid: Bool)) -> some View {
        HStack(spacing: 3) {
            Text(summary.title)
                .font(.system(size: 7.2, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if summary.overflow > 0 {
                Text("+\(summary.overflow)")
                    .font(.system(size: 7.2, weight: .bold))
            }
        }
        .foregroundStyle(summary.isBid ? Color(hex: "#301506") : Color.teal.opacity(0.92))
        .frame(maxWidth: .infinity, minHeight: 12, alignment: .center)
        .background(Color.black.opacity(0.035))
        .overlay(Rectangle().stroke(Color.black.opacity(0.13), lineWidth: 0.4))
    }

    private func printSegments(trip: CalendarTrip, days: [CalendarDay]) -> [CalendarSegment] {
        guard let firstDay = days.first else { return [] }
        let secondsPerDay: TimeInterval = 86_400
        let rawStart = Int((trip.startUTC.timeIntervalSince(firstDay.dayStartUTC) / secondsPerDay).rounded(.down))
        let rawEnd = Int((trip.endUTC.timeIntervalSince(firstDay.dayStartUTC) / secondsPerDay).rounded(.down))

        guard rawEnd >= 0, rawStart < days.count else { return [] }
        let startDayIndex = max(0, rawStart)
        let endDayIndex = min(days.count - 1, rawEnd)
        guard startDayIndex <= endDayIndex else { return [] }
        let isCarryIn = rawStart < 0
        let isCarryOut = rawEnd >= days.count

        return (startDayIndex...endDayIndex).compactMap { dayIndex in
            guard let day = days.first(where: { $0.index == dayIndex }) else { return nil }
            let isFirstDay = dayIndex == startDayIndex
            let isLastDay = dayIndex == endDayIndex
            let start = isFirstDay && !isCarryIn ? fractionWithinPrintDay(trip.startUTC, day: day) : 0
            let end = isLastDay && !isCarryOut ? fractionWithinPrintDay(trip.endUTC, day: day) : 1
            let normalizedStart = min(max(start, 0), 1)
            let normalizedEnd = min(max(end, 0), 1)
            guard normalizedEnd > normalizedStart else { return nil }
            let segmentStartUTC = isFirstDay && !isCarryIn ? trip.startUTC : day.dayStartUTC
            return CalendarSegment(
                tripID: trip.id,
                weekIndex: day.weekIndex,
                dayIndex: dayIndex,
                segmentStartUTC: segmentStartUTC,
                startFraction: normalizedStart,
                endFraction: normalizedEnd,
                lane: 0,
                hasLocalTimeRegression: false,
                regressedRange: nil
            )
        }
    }

    private func fractionWithinPrintDay(_ utcDate: Date, day: CalendarDay) -> Double {
        let duration = day.dayEndUTC.timeIntervalSince(day.dayStartUTC)
        guard duration > 0 else { return 0 }
        return utcDate.timeIntervalSince(day.dayStartUTC) / duration
    }

    private func dayBackground(for day: CalendarDay) -> Color {
        if day.weekdayIndex == 0 {
            return Color.red.opacity(0.055)
        }
        if day.weekdayIndex == 6 {
            return Color.blue.opacity(0.045)
        }
        return Color.white
    }

    private func operationFillColor(for segmentID: String) -> Color {
        if manualOperationalEventsBySegmentID[segmentID] != nil {
            return Color.cyan.opacity(0.34)
        }
        return Color.blue.opacity(0.30)
    }

    private func operationalLabel(for segmentID: String) -> String {
        if let event = manualOperationalEventsBySegmentID[segmentID] {
            return event.code.rawValue
        }
        if let trip = tripsByID[segmentID] {
            return tripBarLabel(for: trip)
        }
        return segmentID
    }

    private func stackChips(for day: CalendarDay) -> [IPadCalendarEventChip] {
        let bidChips = includeBidLayer
            ? IPadCalendarCycleData.bidEventChips(for: day.displayDateKey, qualification: pilotQualification)
            : []
        let personalChips = includePersonalLayer
            ? personalExpiryChips(for: day.displayDateKey) + manualPersonalChips(for: day)
            : []
        return bidChips + personalChips
    }

    private func stackSummary(for chips: [IPadCalendarEventChip]) -> (title: String, overflow: Int, isBid: Bool)? {
        guard let representative = chips.first else { return nil }
        let isBid: Bool
        if case .bid = representative.layer {
            isBid = true
        } else {
            isBid = false
        }
        return (representative.compactTitle, max(chips.count - 1, 0), isBid)
    }

    private func personalExpiryChips(for dateKey: String) -> [IPadCalendarEventChip] {
        [
            personalExpiryChip(storedDateKey: faaMedicalExpiryDate, dateKey: dateKey, title: "FAA Medical Expiry Date", compactTitle: "MEDICAL EXP"),
            personalExpiryChip(storedDateKey: passportExpiryDate, dateKey: dateKey, title: "Passport Expiry Date", compactTitle: "PPT"),
            personalExpiryChip(storedDateKey: chinaVisaExpiryDate, dateKey: dateKey, title: "China Visa Expiry Date", compactTitle: "VISA")
        ]
        .compactMap { $0 }
    }

    private func personalExpiryChip(
        storedDateKey: String,
        dateKey: String,
        title: String,
        compactTitle: String
    ) -> IPadCalendarEventChip? {
        guard !storedDateKey.isEmpty, storedDateKey == dateKey else { return nil }
        let daysRemaining = IPadCalendarCycleData.daysFromToday(to: storedDateKey)
        return IPadCalendarEventChip(
            id: "pdf-personal-\(compactTitle)-\(storedDateKey)",
            title: title,
            compactTitle: compactTitle,
            layer: .personal(IPadCalendarCycleData.personalWarningState(daysRemaining: daysRemaining))
        )
    }

    private func manualPersonalChips(for day: CalendarDay) -> [IPadCalendarEventChip] {
        manualPersonalStackItems(for: day, events: manualPersonalEvents)
            .map { item in
                IPadCalendarEventChip(
                    id: item.id,
                    title: item.title,
                    compactTitle: item.compactTitle,
                    layer: .personal(.normal),
                    manualPersonalEventID: item.manualPersonalEventID
                )
            }
    }

    private var bidPeriodRangeText: String {
        guard let first = bidPeriod.days.first, let last = bidPeriod.days.last else {
            return ""
        }
        return "\(monthDayText(for: first)) - \(monthDayYearText(for: last))"
    }

    private var generatedAtText: String {
        Self.generatedFormatter.string(from: generatedAt)
    }

    private func shouldShowMonth(for day: CalendarDay) -> Bool {
        day.index == 0 || day.displayDateKey.hasSuffix("-01")
    }

    private func dayNumberText(for day: CalendarDay) -> String {
        String(Int(day.displayDateKey.suffix(2)) ?? 0)
    }

    private func monthText(for day: CalendarDay) -> String {
        guard let date = Self.dateKeyFormatter.date(from: day.displayDateKey) else { return "" }
        return Self.monthFormatter.string(from: date).uppercased()
    }

    private func monthDayText(for day: CalendarDay) -> String {
        guard let date = Self.dateKeyFormatter.date(from: day.displayDateKey) else { return day.displayDateKey }
        return Self.monthDayFormatter.string(from: date)
    }

    private func monthDayYearText(for day: CalendarDay) -> String {
        guard let date = Self.dateKeyFormatter.date(from: day.displayDateKey) else { return day.displayDateKey }
        return Self.monthDayYearFormatter.string(from: date)
    }

    private static let dateKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM"
        return formatter
    }()

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let monthDayYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private static let generatedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
#endif

#Preview {
    IPadBidPeriodCalendarView(
        selectedTripID: .constant(nil),
        selectedBidPeriodID: .constant(nil),
        presentationState: CalendarPresentationState()
    )
    .environmentObject(AppViewModel.shared)
    .frame(height: 600)
}
