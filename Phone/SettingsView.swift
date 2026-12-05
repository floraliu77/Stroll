import SwiftUI

/// Settings (was Developer tools, renamed for the beta): how places come up (Real location, or
/// Stroll from anywhere with its neighbourhood), the GPS readout for outdoor walks, the watch,
/// photo credits, and tools for testing: bring up a place now, restart, the welcome screen again.
/// Everything goes through the phone's session, so the watch mirrors it and only the phone speaks.
struct SettingsView: View {
    @EnvironmentObject private var link: PhoneLink
    @EnvironmentObject private var session: ExploreSession
    @EnvironmentObject private var journal: JournalStore
    @EnvironmentObject private var liveLocation: LiveLocationSource
    @EnvironmentObject private var setup: SetupFlow
    @AppStorage(WalkMode.storageKey) private var walkMode: WalkMode = .real
    @AppStorage(WalkMode.anywhereAreaKey) private var anywhereArea = WalkMode.defaultArea
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRestart = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("How places come up", selection: $walkMode) {
                        ForEach(WalkMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)   // always changeable; mid-walk it ends the walk first
                    .labelsHidden()
                    if walkMode == .demo {
                        Picker("Neighbourhood", selection: $anywhereArea) {
                            ForEach(session.content.areas) { Text($0.name).tag($0.id) }
                        }
                    }
                } header: {
                    Text("How places come up").foregroundStyle(Color.devSecondary)
                } footer: {
                    Text(walkModeFooter).foregroundStyle(Color.devSecondary)
                }
                if walkMode == .real {
                    Section {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            gpsRows(now: context.date)
                        }
                    } header: {
                        Text("Location").foregroundStyle(Color.devSecondary)
                    }
                }
                Section {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(link.isReachable ? Color.devGreen : Color.devOrange)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.isReachable ? "Connected" : "Not reachable").font(.headline)
                            Text(watchDetail).font(.subheadline).foregroundStyle(Color.devSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                } header: {
                    Text("Apple Watch").foregroundStyle(Color.devSecondary)
                }
                Section {
                    NavigationLink {
                        PhotoCreditsView(pois: session.content.pois)
                    } label: {
                        Text("Photo credits").foregroundStyle(Color.primary)
                    }
                } header: {
                    Text("About").foregroundStyle(Color.devSecondary)
                } footer: {
                    Text("Who took each photo and its licence. Lists the places by name.")
                        .foregroundStyle(Color.devSecondary)
                }
                Section {
                    NavigationLink {
                        BringUpPlaceView(close: { dismiss() })
                    } label: {
                        Text("Bring up a place now").foregroundStyle(Color.primary)
                    }
                    Button(role: .destructive) { confirmingRestart = true } label: {
                        Text("Restart walk").foregroundStyle(canRestart ? Color.devRed : Color.devSecondary)
                    }
                    .disabled(!canRestart)
                    Button {
                        dismiss()
                        setup.reset()
                    } label: {
                        Text("Show welcome screen again")
                            .foregroundStyle(session.phase == .idle ? Color.devGreen : Color.devSecondary)
                    }
                    .disabled(session.phase != .idle)
                } header: {
                    Text("For testing").foregroundStyle(Color.devSecondary)
                } footer: {
                    Text("Restart walk stops the guide and takes the phone and watch back to Start Exploring. The welcome screen is for testing first launch; iOS only asks for permissions again after Stroll is deleted and reinstalled.")
                        .foregroundStyle(Color.devSecondary)
                }
            }
            .tint(Color.devGreen)   // buttons; the app's green is too dark on the dark-mode sheet
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Restart the walk?", isPresented: $confirmingRestart, titleVisibility: .visible) {
                if isWalking {
                    Button("Restart, keep journal") { restart(clearJournal: false) }
                }
                if !journal.entries.isEmpty {
                    Button("Restart and clear journal", role: .destructive) { restart(clearJournal: true) }
                }
            } message: {
                Text("Clear the journal too when a new participant is starting.")
            }
        }
    }

    private func restart(clearJournal: Bool) {
        session.reset()   // the watch follows the phone back to the start
        if clearJournal { journal.clear() }
        dismiss()
    }

    private var isWalking: Bool { session.phase != .idle }
    /// Something to restart: a walk going (or just ended), or a journal to clear.
    private var canRestart: Bool { isWalking || !journal.entries.isEmpty }

    private var walkModeFooter: String {
        let about = walkMode == .demo
            ? "Hear a neighbourhood's stories from wherever you are. Its places come up one after another, in a random order."
            : "Places come up as you walk near them. Start with Stroll open on your phone; it keeps going with the phone locked."
        return session.phase == .idle ? about : about + " Changing the mode now ends this walk."
    }

    @ViewBuilder
    private func gpsRows(now: Date) -> some View {
        LabeledContent("Status") { Text(statusText).foregroundStyle(Color.devSecondary) }   // the default grey is too faint
        if let fix = liveLocation.lastFix {
            LabeledContent("Accuracy") {
                Text("±\(Int(fix.accuracy.rounded())) m")
                    .foregroundStyle(fix.accuracy <= liveLocation.maxAccuracyMeters ? Color.devGreen : Color.devOrange)
            }
            LabeledContent("Updated") { Text("\(max(0, Int(now.timeIntervalSince(fix.at)))) s ago").foregroundStyle(Color.devSecondary) }
            if let nearest = nearestPlace(to: fix.coordinate) {
                LabeledContent("Nearest place") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(nearest.poi.name).foregroundStyle(Color.primary)
                        Text("\(Int(nearest.meters.rounded())) m away · triggers within \(Int(nearest.poi.triggerRadiusMeters)) m")
                            .font(.caption)
                            .foregroundStyle(nearest.meters <= nearest.poi.triggerRadiusMeters ? Color.devGreen : Color.devSecondary)
                    }
                }
            }
        }
    }

    private var statusText: String {
        switch liveLocation.status {
        case .off: "Starts with Start Exploring"
        case .waiting: "Finding your position…"
        case .weak: "Weak signal: waiting for better accuracy"
        case .tracking: "Tracking"
        case .denied: "Location is off for Stroll. Settings → Stroll → Location → While Using the App"
        }
    }

    private func nearestPlace(to coordinate: StrollContent.Coordinate) -> (poi: StrollContent.POI, meters: Double)? {
        session.content.pois
            .map { (poi: $0, meters: POIDetector.distance(coordinate, $0.coordinate)) }
            .min { $0.meters < $1.meters }
    }

    private var watchDetail: String {
        if link.isReachable { return "Mirrors the phone: buzz, photo and buttons." }
        if link.isWatchAppInstalled { return "Open Stroll on the watch, or tap Start Exploring." }
        return "Install Stroll on the paired Apple Watch."
    }
}

/// Settings → Bring up a place now: every place by neighbourhood. Tap one to start it straight
/// away (once exploring), or open its pin in Maps.
private struct BringUpPlaceView: View {
    @EnvironmentObject private var session: ExploreSession
    /// Closes Settings (the place comes up once it has gone).
    let close: () -> Void

    private var canArrive: Bool { session.phase != .idle && session.phase != .ended }

    var body: some View {
        List {
            ForEach(Array(session.content.areas.enumerated()), id: \.element.id) { index, area in
                Section {
                    ForEach(session.content.pois(in: area)) { poi in poiRow(poi) }
                } header: {
                    Text(area.name).foregroundStyle(Color.devSecondary)
                } footer: {
                    if index == session.content.areas.count - 1 {
                        Text((canArrive
                              ? "Tap a place to start it straight away, even mid-story. Exploring carries on afterwards."
                              : "Tap Start Exploring first to bring a place up.")
                             + " The map button opens the exact spot in Maps.")
                            .foregroundStyle(Color.devSecondary)
                    }
                }
            }
        }
        .tint(Color.devGreen)
        .navigationTitle("Bring up a place")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A place: tap to bring it up now (once exploring), or open its pin in Maps (always).
    private func poiRow(_ poi: StrollContent.POI) -> some View {
        HStack(spacing: 12) {
            Button {
                // Close this sheet first and bring the place up once it has gone: opening the
                // story sheet mid-close cut the close short, and Settings came back later
                // (for example when tapping End).
                close()
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    session.arriveNow(poi.id)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(poi.name).foregroundStyle(Color.primary)
                    // Fixed colours, not .secondary: the rows are disabled until exploring starts,
                    // which dimmed grey text to nearly invisible. ~7:1 contrast in light and dark mode.
                    Text(session.content.category(poi.category)?.name ?? "")
                        .font(.footnote).foregroundStyle(Color.devSecondary)
                    if let address = poi.address {
                        Text(address).font(.footnote).foregroundStyle(Color.devSecondary)
                    }
                }
                // A button centres wrapped lines by default; long names and addresses stay left too.
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)   // two buttons in one row, each with its own tap
            .disabled(!canArrive)
            if let maps = mapsURL(poi) {
                Link(destination: maps) {
                    Image(systemName: "map").font(.body).foregroundStyle(Color.devGreen)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open \(poi.name) in Maps")
            }
        }
    }

    /// Apple Maps with a pin at the place, labelled with its name.
    private func mapsURL(_ poi: StrollContent.POI) -> URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [URLQueryItem(name: "ll", value: "\(poi.coordinate.latitude),\(poi.coordinate.longitude)"),
                             URLQueryItem(name: "q", value: poi.name)]
        return parts?.url
    }

}

/// Every place's photo with its photographer, licence and source (Wikimedia Commons). CC BY and
/// CC BY-SA photos must be credited wherever the app is shared, e.g. TestFlight beta testers.
struct PhotoCreditsView: View {
    let pois: [StrollContent.POI]

    var body: some View {
        List {
            Section {
                ForEach(pois.sorted { $0.name < $1.name }) { poi in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(poi.name).font(.headline).foregroundStyle(Color.primary)
                        Text("Photo: \(poi.photoCredit.author)").font(.subheadline).foregroundStyle(Color.devSecondary)
                        HStack(spacing: 16) {
                            if let licence = URL(string: poi.photoCredit.licenseUrl), !poi.photoCredit.licenseUrl.isEmpty {
                                Link(poi.photoCredit.license, destination: licence)
                            } else {
                                Text(poi.photoCredit.license).foregroundStyle(Color.devSecondary)
                            }
                            if let source = URL(string: poi.photoCredit.source) {
                                Link("Source", destination: source)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.devGreen)
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("Photos from Wikimedia Commons. Each is used under the licence shown; tap it to read the licence, or Source for the original photo. Photos may be cropped or resized.")
                    .foregroundStyle(Color.devSecondary)
            }
        }
        .tint(Color.devGreen)
        .navigationTitle("Photo credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings colours: readable first (looks don't matter here). Each passes WCAG AA
/// (4.5:1) on the sheet's backgrounds in light mode (#FFFFFF, #F2F2F7) and dark mode
/// (#000000, #1C1C1E, #2C2C2E). Checked Nov 16, 2026: green 4.9 / 7.7, red 5.4 / 4.9,
/// orange 5.0 / 7.8, secondary 7.9 / 8.3. The system's grey (3.1) and red (3.2) fail in light
/// mode, and the app's green fails in dark mode (2.5), so they aren't used here.
private extension Color {
    static let devGreen = Color(light: 0x007949, dark: 0x5ED69A)
    static let devRed = Color(light: 0xC4141B, dark: 0xFF6961)
    static let devOrange = Color(light: 0xA35200, dark: 0xFFB340)
    static let devSecondary = Color(light: 0x4A4A50, dark: 0xC7C7CC)

    init(light: UInt32, dark: UInt32) {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}
