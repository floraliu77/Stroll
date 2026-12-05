import SwiftUI

/// The bottom panel on the Explore map once exploring has started ("Explore – walk in
/// progress"), and the point-of-interest sheet it opens. Functional placeholder styling:
/// to be matched to Figma.
struct ExploringPanel: View {
    @EnvironmentObject private var session: ExploreSession
    @EnvironmentObject private var liveLocation: LiveLocationSource
    @AppStorage(WalkMode.storageKey) private var walkMode: WalkMode = .real
    @State private var confirmingEnd = false
    /// Height of this panel from its top edge to the bottom of the screen: the story sheet slides
    /// down to exactly this, so it covers the panel instead of sinking below it.
    @State private var panelHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 14) {
            if session.phase == .ended {
                ended
            } else {
                exploring
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20)   // no grabber: these panels can't be dragged
        .frame(maxWidth: .infinity)
        // The card runs down behind the floating tab bar, so the map doesn't show through.
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Color.strollPaper)
                .ignoresSafeArea(edges: .bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
        }
        .shadow(color: .black.opacity(0.12), radius: 10, y: -4)
        // While a place's sheet is up, this panel is hidden, so it never shows above the sheet
        // when the sheet is slid down.
        .opacity(session.showsStop ? 0 : 1)
        .allowsHitTesting(!session.showsStop)
        .accessibilityHidden(session.showsStop)
        .sheet(isPresented: .constant(session.showsStop)) {
            StopSheet(collapsedHeight: panelHeight)
                .interactiveDismissDisabled()
        }
        .confirmationDialog("End exploring?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End", role: .destructive) { session.end() }
        } message: {
            Text("You can see what you found in your Journal.")
        }
    }

    private var exploring: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(session.paused ? "Paused" : "Exploring")
                    .font(.title3.bold())
                    .foregroundStyle(Color.strollInk)
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(Color.strollMuted)
                    .multilineTextAlignment(.center)
                if farFromEverything {
                    farAwayNote
                } else if let nearest = nearestText {
                    Label(nearest, systemImage: "location.north.line")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.strollInk)
                        .padding(.top, 2)
                }
                if !session.visits.isEmpty {
                    Text(foundText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.strollGreen)
                }
            }
            HStack(spacing: 12) {
                if session.paused {
                    PanelButton(title: "Resume", symbol: "play.fill", filled: true) { session.resume() }
                } else {
                    PanelButton(title: "Pause", symbol: "pause.fill", filled: false) { session.pause() }
                }
                PanelButton(title: "End", symbol: "stop.fill", filled: false) { confirmingEnd = true }
            }
        }
    }

    private var ended: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("Walk complete")
                    .font(.title3.bold())
                    .foregroundStyle(Color.strollInk)
                Text(session.visits.isEmpty ? "Nothing found this time." : foundText)
                    .font(.subheadline)
                    .foregroundStyle(Color.strollMuted)
            }
            PanelButton(title: "Done", symbol: nil, filled: true) { session.reset() }
        }
    }

    private var statusText: String {
        if session.everythingVisited {
            return "That's every point of interest nearby. Tap End when you're done."
        }
        return "Wander anywhere. Your phone will buzz when you're near a point of interest."
    }

    /// Real location only: how far the nearest place still to come is, e.g. "Nearest place:
    /// 400 ft · about 2 min walk", in the phone's usual units. Updates as the walker moves. (Demo
    /// mode has its own countdown card.)
    private var nearestText: String? {
        guard !session.isDemo, session.phase == .exploring, liveLocation.status == .tracking,
              let fix = liveLocation.lastFix else { return nil }
        let remaining = session.content.pois.filter { !session.arrivedIDs.contains($0.id) }
        guard let meters = remaining.map({ StrollContent.Route.distance(fix.coordinate, $0.coordinate) }).min() else { return nil }
        let distance = Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        let minutes = max(1, Int((meters / StrollContent.Route.metersPerMinute).rounded(.up)))
        return "Nearest place: \(distance) · about \(minutes) min walk"
    }

    /// Real location, and no Stroll place within reach of any neighbourhood (most beta testers
    /// aren't in Pittsburgh or Fremont): nothing would ever come up, so say so and offer Stroll
    /// from anywhere instead.
    private var farFromEverything: Bool {
        guard !session.isDemo, session.phase == .exploring, liveLocation.status == .tracking,
              let fix = liveLocation.lastFix else { return false }
        return session.content.area(near: fix.coordinate) == nil
    }

    private var farAwayNote: some View {
        VStack(spacing: 8) {
            Text("No Stroll places near you yet. Hear a neighbourhood's stories from wherever you are instead.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.strollInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // Switching ends this walk and goes back to the map (the source only changes between
            // walks); Start Exploring then plays the neighbourhood chosen in Settings.
            TextLinkButton(title: "Stroll from anywhere") { walkMode = .demo }
        }
        .padding(.top, 4)
    }

    private var foundText: String {
        let n = session.foundCount
        return n == 1 ? "1 point of interest found" : "\(n) points of interest found"
    }
}

/// One point of interest: photo, then the prompt, then the story, with the transcript of
/// everything said so far.
///
/// A sheet that can be dragged, like a place in Google Maps: full height to read, half to see
/// the map too, or slid down to a small bar (photo, title, the line being read, and the main
/// buttons) with the map behind it usable. People felt lost listening with the map hidden.
struct StopSheet: View {
    @EnvironmentObject private var session: ExploreSession
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @AccessibilityFocusState private var focusedControl: MainControl?
    private enum MainControl { case foundIt, tellMeMore, pause, keepExploring }
    /// Opens full height, as before; the participant can slide it down.
    @State private var detent: PresentationDetent = .large
    /// The voice's speed, shared with the player (GuideSpeed), remembered between walks.
    @AppStorage(GuideSpeed.key) private var speed: Double = 1
    /// The panel behind the sheet (Exploring, or the walk's next stop): slid down, the sheet is
    /// exactly as tall, so the two never show at once.
    var collapsedHeight: CGFloat = 0
    private var collapsed: PresentationDetent { .height(max(collapsedHeight, 220)) }

    /// One voice at a time: while the guide is talking, VoiceOver doesn't read the transcript
    /// (it's the same words). Paused or finished, everything can be read again.
    private var guideTalking: Bool { voiceOverOn && session.narrating && !session.paused }

    var body: some View {
        Group {
            if detent == collapsed { compact } else { full }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.strollPaper)
        .presentationDetents([collapsed, .medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Half height or less, the map behind can be moved and zoomed.
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(Color.strollPaper)
    }

    /// Slid down: one row with the photo, title and the line being read, then the main buttons.
    /// The room above and below the content row is shared evenly, so the bar looks balanced at
    /// whatever height the panel behind it has.
    private var compact: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 20)
            HStack(alignment: .center, spacing: 14) {
                if let poi = session.poi {
                    Image(poi.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    header
                    Text(title)
                        .font(.title3.bold())
                        .foregroundStyle(Color.strollInk)
                        .lineLimit(1)
                    if let line = currentLine {
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(Color.strollMuted)
                            .lineLimit(2)
                            .accessibilityHidden(guideTalking)
                    }
                }
            }
            Spacer(minLength: 16)
            compactControls
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)   // below the grabber
        .padding(.bottom, 8)
    }

    /// The place's name once the story starts; before that, it stays unnamed, as in the full sheet.
    private var title: String {
        if let poi = session.poi, [.story, .finished].contains(session.phase) { return poi.name }
        return "Something to notice nearby"
    }

    private var currentLine: String? {
        if let index = session.speaking, lines.indices.contains(index) { return lines[index].text }
        return lines.last?.text
    }

    @ViewBuilder private var compactControls: some View {
        HStack(spacing: 10) {
            switch session.phase {
            case .preview:
                EmptyView()   // still opening: no Pause yet (as in the full sheet)
            case .locating:   // Help me find it is in the half and full sheet: two buttons fit here
                playPauseButton(size: 44)
                PanelButton(title: "Found it", symbol: nil, filled: true) { session.foundIt() }
                PanelButton(title: "Skip", symbol: nil, filled: false) { session.skip() }
            case .prompt:
                playPauseButton(size: 44)
                PanelButton(title: "Tell me more", symbol: nil, filled: true) { session.tellMeMore() }
                PanelButton(title: "Skip", symbol: nil, filled: false) { session.skip() }
            case .story:
                playPauseButton(size: 44)
                PanelButton(title: continueTitle, symbol: nil, filled: false) { session.keepExploring() }
            case .finished:
                PanelButton(title: continueTitle, symbol: nil, filled: true) { session.keepExploring() }
            default:
                EmptyView()
            }
        }
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            listeningControls
            if let poi = session.poi {
                // At half height the photo makes way for the text and buttons (the small bar and
                // the full sheet both show it).
                if detent == .large {
                    FillPhoto(name: poi.image, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel(poi.altText.map { "Photo: \($0)" } ?? "Photo of a point of interest")
                }
                if [.story, .finished].contains(session.phase) {
                    Text(poi.name)
                        .font(.title2.bold())
                        .foregroundStyle(Color.strollInk)
                }
            }
            transcript
                .accessibilityHidden(guideTalking)
                .layoutPriority(-1)   // the transcript scrolls, so it gives up room first, never the header
            controls
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)   // clear of the grabber at every height, so the category never touches the edge
        .padding(.bottom, 24)
        // The buttons change with each phase. Without this, VoiceOver jumps to whatever is
        // left, often a long line of text, and reads it over the guide. Landing on the main
        // button only says its short name ("Keep exploring" also signals the story is over).
        .onChange(of: session.paused) { _, paused in
            guard voiceOverOn else { return }
            AccessibilityNotification.Announcement(paused ? "Paused" : "Resumed").post()
        }
        .onChange(of: session.phase) { _, phase in
            guard voiceOverOn else { return }
            switch phase {
            case .locating: focusedControl = .foundIt
            case .prompt: focusedControl = .tellMeMore
            case .story: focusedControl = .pause   // not Keep exploring: a stray tap would skip the story
            case .finished: focusedControl = .keepExploring
            default: break
            }
        }
    }

    /// Listen or Read, and the voice's speed (0.75× | 1× | 1.25×, like podcast apps): global
    /// settings, changed right here. Switching to Read mid-place stops the voice and shows the
    /// rest as text; back to Listen, Continue listening picks up where Read started. Without
    /// headphones, Listen asks first (Play out loud / Keep reading), so nothing plays by surprise.
    @ViewBuilder private var listeningControls: some View {
        HStack(spacing: 10) {
            QuietSegmented(label: "How to follow", options: [("listen", "Listen"), ("read", "Read")],
                           selected: session.reading ? "read" : "listen") { choice in
                choice == "read" ? session.useReadMode() : session.chooseListen()
            }
            if !session.reading {
                QuietSegmented(label: "Voice speed", options: GuideSpeed.choices.map { ($0, GuideSpeed.label($0)) },
                               selected: GuideSpeed.choices.contains(speed) ? speed : 1) { session.setSpeed($0) }
            }
        }
        if session.confirmingOutLoud {
            VStack(spacing: 10) {
                Label("Headphones aren't connected", systemImage: "headphones")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.strollInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    PanelButton(title: "Play out loud", symbol: "play.fill", filled: true) { session.confirmOutLoud() }
                    PanelButton(title: "Keep reading", symbol: nil, filled: false) { session.cancelOutLoud() }
                }
            }
            .padding(14)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var header: some View {
        HStack {
            if let category = session.category {
                Label(category.name, systemImage: category.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.category(category.id))
            }
            Spacer()
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.phase == .preview {
                        Text("Something to notice nearby…")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.strollInk)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        TranscriptLine(text: line.text,
                                       isSpeaking: index == session.speaking,
                                       isDark: index == session.speaking || session.phase == .finished || session.reading)
                            .id(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: session.speaking) { _, index in
                guard let index else { return }
                // Keep the line being read in view at the bottom; scroll up for what's been
                // said and down for what's coming.
                withAnimation { proxy.scrollTo(index, anchor: .bottom) }
            }
        }
    }

    /// Once the story starts, every line is shown at once (the line being read is dark, the
    /// rest grey), so people can read ahead. Before that only what's been said, so the
    /// question doesn't give away its answer.
    private var lines: [Narration] {
        guard let poi = session.poi, session.phase == .story || session.phase == .finished else {
            return session.transcript
        }
        return session.introLines + [poi.reveal.narration] + poi.story.map(\.narration)
    }

    /// The buttons, by importance (Flora's mockup, after testing Build 8): the voice's Replay and
    /// Play / Pause as round icons like a media player, then the one filled main action. Skip is a
    /// quiet text button, except while the Help me find it link shows: then Skip is an outlined
    /// pill, so the two don't look alike.
    @ViewBuilder private var controls: some View {
        VStack(spacing: 10) {
            switch session.phase {
            case .preview:
                // The place is still opening (photo and buzz): no Pause yet. Tapped right then, it
                // paused before the first line, so the text showed with no voice (testing).
                EmptyView()
            case .locating:
                player()
                PanelButton(title: "Found it", symbol: nil, filled: true) { session.foundIt() }
                    .accessibilityFocused($focusedControl, equals: .foundIt)
                // A pill while the Help me find it link shows, so the two don't look alike; a text
                // button once Help is used, when it's the only one left (Flora, testing).
                if session.canHelp {
                    PanelButton(title: "Skip", symbol: nil, filled: false) { session.skip() }
                    TextLinkButton(title: "Help me find it") { session.helpMeFind() }
                } else {
                    TextLinkButton(title: "Skip") { session.skip() }
                }
            case .prompt:
                player()
                PanelButton(title: "Tell me more", symbol: nil, filled: true) { session.tellMeMore() }
                    .accessibilityFocused($focusedControl, equals: .tellMeMore)
                TextLinkButton(title: "Skip") { session.skip() }
            case .story:
                continueListeningButton
                player()
                PanelButton(title: continueTitle, symbol: nil, filled: false) { session.keepExploring() }
            case .finished:
                continueListeningButton
                PanelButton(title: continueTitle, symbol: nil, filled: true) { session.keepExploring() }
                    .accessibilityFocused($focusedControl, equals: .keepExploring)
                player(playPause: false)
            default:
                EmptyView()
            }
        }
    }

    /// After Read → Listen: play on from where Read started.
    @ViewBuilder private var continueListeningButton: some View {
        if session.canContinueListening {
            PanelButton(title: "Continue listening", symbol: "play.fill", filled: true) { session.continueListening() }
        }
    }

    /// Keep exploring, or on a set walk Continue walk (Finish walk at the last stop).
    private var continueTitle: String {
        guard let route = session.route else { return "Keep exploring" }
        return session.stopIndex >= route.stops.count - 1 ? "Finish walk" : "Continue walk"
    }

    /// The voice's controls, like a media player: Play / Pause large in the centre, Replay as a
    /// plain icon to its left. None in Read mode: there's no sound to control.
    @ViewBuilder private func player(replay: Bool = true, playPause: Bool = true) -> some View {
        if session.reading {
            EmptyView()
        } else if !playPause {   // after the story: only Replay, centred
            RoundIconButton(symbol: "arrow.counterclockwise", label: "Replay", size: 44, bordered: false) { session.replay() }
                .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 28) {
                Group {
                    if replay {
                        RoundIconButton(symbol: "arrow.counterclockwise", label: "Replay", size: 44, bordered: false) { session.replay() }
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 44, height: 44)
                playPauseButton(size: 64)
                Color.clear.frame(width: 44, height: 44)   // balances Replay, so Play / Pause stays centred
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Pause while the guide is going, Resume (▶) while paused. The icon is the state, so there's
    /// no separate Paused label; VoiceOver announces the change (see `full`).
    @ViewBuilder private func playPauseButton(size: CGFloat) -> some View {
        if session.reading {
            EmptyView()   // Read mode: no sound to pause
        } else if session.paused {
                // Paused: filled like a main button, so it's clear this is the one to tap.
                RoundIconButton(symbol: "play.fill", label: "Resume", size: size, filled: true) { session.resume() }
            } else {
                RoundIconButton(symbol: "pause.fill", label: "Pause", size: size) { session.pause() }
                    .accessibilityFocused($focusedControl, equals: .pause)
        }
    }
}

private struct TranscriptLine: View {
    let text: String
    let isSpeaking: Bool
    var isDark = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(isSpeaking ? Color.strollGreen : .clear)
                .frame(width: 3)
            Text(text)
                .font(.body)
                .foregroundStyle(isDark ? Color.strollInk : Color.strollMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A round icon button: Play / Pause outlined, Replay as just the icon. The circle is `size` across, never less
/// than 44 pt to tap; VoiceOver reads `label`.
struct RoundIconButton: View {
    let symbol: String
    let label: String
    let size: CGFloat
    /// false: just the icon (Replay, beside the larger Play / Pause).
    var bordered = true
    /// Green with a white icon, like a main button (Resume while paused).
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: bordered ? size * 0.4 : size * 0.5, weight: .semibold))
                .foregroundStyle(filled ? .white : Color.strollGreen)
                .frame(width: size, height: size)
                .background(filled ? Color.strollGreen : bordered ? .white : .clear, in: Circle())
                .overlay(Circle().stroke(bordered ? Color.strollGreen : .clear, lineWidth: size > 56 ? 2 : 1.5))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A green, underlined text button for optional actions (Help me find it), below the main ones.
/// Green on the beige sheet is 5.7 : 1; the underline means it doesn't rely on colour alone.
struct TextLinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))   // 17 pt by default, like the pill buttons; grows with Larger Text
                .underline()
                .foregroundStyle(Color.strollGreen)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PanelButton: View {
    let title: String
    let symbol: String?
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(filled ? .white : Color.strollGreen)
            .background(filled ? Color.strollGreen : .white, in: Capsule())
            .overlay(Capsule().stroke(filled ? .clear : Color.strollGreen, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}


/// A segmented control that stays readable on the beige sheet in light and dark mode (the
/// system one switched to dark colours, white on light grey, in dark mode). Style A from the
/// mockup: a soft beige track, the chosen option a white pill with dark text (14.8 : 1), the
/// others dark grey (7.6 : 1, AAA). Every option stays tappable; none is disabled. Switches
/// instantly, with no sliding or fading.
struct QuietSegmented<Value: Hashable>: View {
    let label: String
    let options: [(Value, String)]
    let selected: Value
    let choose: (Value) -> Void

    private static var track: Color { Color(hex: 0xE6E0D4) }
    private static var others: Color { Color(hex: 0x3E423E) }   // 7.6 : 1 on the track (WCAG AAA)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selected
                Button { if !on { choose(value) } } label: {
                    Text(title)
                        .font(.subheadline.weight(on ? .bold : .regular))   // the weight, not an outline, marks the choice
                        .foregroundStyle(on ? Color.strollInk : Self.others)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 8).fill(.white)
                                    .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Self.track, in: RoundedRectangle(cornerRadius: 10))
        .transaction { $0.animation = nil; $0.disablesAnimations = true }   // an instant switch
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}