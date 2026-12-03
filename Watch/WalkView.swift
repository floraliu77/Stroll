import SwiftUI

extension Color {
    static let strollGreen = Color(red: 0.184, green: 0.420, blue: 0.310) // brand/green #2F6B4F
}

/// Every watch screen. The watch mirrors the phone's exploring session: it shows what the
/// phone shows and sends taps back, so either device's buttons work.
struct WalkView: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        NavigationStack {
            if mirror.state.askingHowToListen {
                ListenQuestionScreen()
            } else if mirror.state.waitingForHeadphones {
                WaitingForHeadphonesScreen()
            } else if mirror.state.offeringVoice {
                VoiceOfferScreen()
            } else if mirror.state.paused {
                PausedScreen()
            } else {
                switch mirror.state.phase {
                case .idle: StartScreen()
                case .exploring:
                    if mirror.route != nil { NextStopScreen() } else { ExploringScreen() }
                case .preview: PreviewScreen()
                case .locating: LocatingScreen()
                case .prompt: PromptScreen()
                case .story: StoryScreen()
                case .finished: FinishedScreen()
                case .skipping: SkippingScreen()
                case .ended: DoneScreen()
                }
            }
        }
    }
}

// MARK: Screens

private struct StartScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("Stroll").font(.title3.bold())
                Text("Start exploring here or on your iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if mirror.isStarting {
                    ProgressView()
                    Text("Starting…").font(.footnote).foregroundStyle(.secondary)
                } else {
                    PrimaryButton("Start Exploring") { mirror.send(.start) }
                }
                ProblemText()
            }
        }
    }
}

/// Start without headphones: the same choices as on the phone.
private struct ListenQuestionScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "headphones").font(.title3).foregroundStyle(Color.strollGreen)
                Text("Headphones aren't connected")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                PrimaryButton("I'll connect them") { mirror.send(.listenWithHeadphones) }
                SecondaryButton("Read mode") { mirror.send(.listenByReading) }
                SecondaryButton("Play out loud") { mirror.send(.listenOutLoud) }
                SecondaryButton("Cancel") { mirror.send(.cancelStart) }
                ProblemText()
            }
        }
    }
}

private struct WaitingForHeadphonesScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "headphones").font(.title3).foregroundStyle(Color.strollGreen)
                Text("Connect your headphones").font(.headline).multilineTextAlignment(.center)
                Text("Stroll starts as soon as they're connected.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ListeningDots()
                SecondaryButton("Cancel") { mirror.send(.cancelStart) }
                ProblemText()
            }
        }
    }
}

/// Read mode, and headphones just connected.
private struct VoiceOfferScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "headphones").font(.title3).foregroundStyle(Color.strollGreen)
                Text("Headphones connected").font(.headline)
                Text("Hear the rest instead of reading it?")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                PrimaryButton("Turn on voice") { mirror.send(.voiceOn) }
                SecondaryButton("Keep reading") { mirror.send(.keepReading) }
                ProblemText()
            }
        }
    }
}

private struct ExploringScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        SpotScreen {
            Text("Keep exploring").font(.headline)
            if mirror.state.everythingVisited {
                Text("That's everything nearby")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ListeningDots()
            }
            if mirror.state.foundCount > 0 {
                Text("\(mirror.state.foundCount) found")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.strollGreen)
            }
            HStack(spacing: 8) {
                SecondaryButton("Pause") { mirror.send(.pause) }
                SecondaryButton("End") { mirror.send(.end) }
            }
        }
    }
}

/// A set walk between stops: which stop is next, its category and the direction the phone
/// just said, with Pause, End and Skip this stop.
private struct NextStopScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let route = mirror.route, let index = mirror.state.stopIndex {
                    Text("\(route.title) · Stop \(min(index + 1, route.stops.count)) of \(route.stops.count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let stop = mirror.currentStop, let poi = mirror.content.poi(stop.poi),
                   let category = mirror.content.category(poi.category) {
                    Text(mirror.isLastStop ? "Last stop" : "Next stop")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.strollGreen)
                    Label(category.name, systemImage: category.symbol)
                        .font(.headline)
                    if let cue = stop.cue {
                        Text(cue.text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        SecondaryButton("Pause") { mirror.send(.pause) }
                        SecondaryButton("End") { mirror.send(.end) }
                    }
                    SecondaryButton("Skip this stop") { mirror.send(.skipStop) }
                    ProblemText()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// Every screen for a point of interest uses SpotScreen with the photo at the same size, so
// nothing jumps between them, and the photo stays up so people can compare it with what's in
// front of them. Replay and Pause sit on the photo's top corners, away from the main buttons.

private struct PreviewScreen: View {
    var body: some View {
        SpotScreen {
            POIPhoto(controls: [.pause])
        }
    }
}

/// "find" places: where it is, then one large Found it, with Help (once) and Skip below.
private struct LocatingScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        SpotScreen {
            POIPhoto(controls: [.replay, .pause])
            ReadText(lines: mirror.poi.map { [$0.locate.text] } ?? [])
            PrimaryButton("Found it") { mirror.send(.foundIt) }
            if !mirror.state.helpGiven {
                SecondaryButton("Help me find it") { mirror.send(.helpMeFind) }
            }
            SecondaryButton("Skip") { mirror.send(.skip) }
        }
    }
}

private struct PromptScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    /// The question; at "here" and "gone" places, where there was no Found it step, the locate
    /// line above it too.
    private var lines: [String] {
        guard let poi = mirror.poi else { return [] }
        return poi.arrival == .find ? [poi.question.text] : [poi.locate.text, poi.question.text]
    }

    var body: some View {
        SpotScreen {
            POIPhoto(controls: [.replay, .pause])
            ReadText(lines: lines)
            PrimaryButton("Tell me more") { mirror.send(.tellMeMore) }
            SecondaryButton("Skip") { mirror.send(.skip) }
        }
    }
}

private struct StoryScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        SpotScreen {
            POIPhoto(controls: [.replay, .pause])
            if mirror.state.reading { ReadText(lines: mirror.storyText) } else { ListeningDots() }
            if !mirror.state.reading { SpeedButtons() }
            if mirror.state.canContinueListening {
                PrimaryButton("Continue listening") { mirror.send(.continueListening) }
            }
            SecondaryButton(mirror.continueTitle) { mirror.send(.keepExploring) }
            ListenReadButton()
        }
    }
}

/// The Listen / Read switch, as on the phone.
private struct ListenReadButton: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        if mirror.state.confirmingOutLoud {
            // Listen with no headphones: nothing plays until they say so, as on the phone.
            Text("Headphones aren't connected").font(.footnote).multilineTextAlignment(.center)
            PrimaryButton("Play out loud") { mirror.send(.playOutLoud) }
            SecondaryButton("Keep reading") { mirror.send(.keepReadingInstead) }
        } else {
            SecondaryButton(mirror.state.reading ? "Listen instead" : "Read instead") {
                mirror.send(mirror.state.reading ? .voiceOn : .readMode)
            }
        }
    }
}

/// 0.75× | 1× | 1.25×, the current one highlighted: one tap changes the phone's voice speed.
private struct SpeedButtons: View {
    @EnvironmentObject private var mirror: MirrorModel
    private let options: [(Double, String, WatchAction)] = [(0.75, "0.75×", .speedSlow), (1, "1×", .speedNormal), (1.25, "1.25×", .speedFast)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { speed, label, action in
                let on = mirror.state.speed == speed
                Button { mirror.send(action) } label: {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(on ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(on ? Color.green : Color.white.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Voice speed \(label)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct FinishedScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        SpotScreen {
            POIPhoto(controls: [.replay])
            ReadText(lines: mirror.storyText)
            if mirror.state.canContinueListening {
                PrimaryButton("Continue listening") { mirror.send(.continueListening) }
                SecondaryButton(mirror.continueTitle) { mirror.send(.keepExploring) }
            } else {
                PrimaryButton(mirror.continueTitle) { mirror.send(.keepExploring) }
            }
            ListenReadButton()
        }
    }
}

private struct SkippingScreen: View {
    var body: some View {
        SpotScreen {
            POIPhoto()
            Text("Skipped").font(.headline)
            Text("Onward").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct DoneScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Walk complete").font(.headline)
                Text("Check your phone").font(.footnote).foregroundStyle(.secondary)
                PrimaryButton("Done") { mirror.send(.reset) }
                ProblemText()
            }
        }
    }
}

private struct PausedScreen: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            Text("Paused").font(.headline)
            PrimaryButton("Resume", symbol: "play.fill") { mirror.send(.resume) }
            ProblemText()
        }
    }
}

// MARK: Building blocks

/// The layout for exploring and every point-of-interest screen: the category, then the
/// content (scrolls if it doesn't fit).
private struct SpotScreen<Content: View>: View {
    @EnvironmentObject private var mirror: MirrorModel
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let category = mirror.category {
                    Label(category.name, systemImage: category.symbol)
                        .font(.footnote.weight(.semibold))
                        .labelStyle(GreenIconLabelStyle())
                }
                VStack(spacing: 6) {
                    content
                    ProblemText()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The current point of interest's photo, the same size on every screen, with Replay
/// (top left) and Pause (top right) on it.
private struct POIPhoto: View {
    enum Control { case replay, pause }

    @EnvironmentObject private var mirror: MirrorModel
    var controls: [Control] = []

    var body: some View {
        if let poi = mirror.poi {
            FillPhoto(name: poi.image, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(poi.altText.map { "Photo: \($0)" } ?? "Photo of a point of interest")
                .overlay(alignment: .topLeading) {
                    if controls.contains(.replay), !mirror.state.reading {
                        PhotoButton("Replay", symbol: "arrow.counterclockwise") { mirror.send(.replay) }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if controls.contains(.pause), !mirror.state.reading {
                        PhotoButton("Pause", symbol: "pause.fill") { mirror.send(.pause) }
                    }
                }
        }
    }
}

/// Read mode: the whole text at once, under the photo. The screen scrolls (photo included),
/// so people read at their own speed. Shows nothing with the voice on.
private struct ReadText: View {
    @EnvironmentObject private var mirror: MirrorModel
    let lines: [String]

    var body: some View {
        if mirror.state.reading, !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Shown when a tap couldn't reach the phone.
private struct ProblemText: View {
    @EnvironmentObject private var mirror: MirrorModel

    var body: some View {
        if let problem = mirror.problem {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

/// A small round icon button on a corner of the photo.
private struct PhotoButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .padding(4)
        .accessibilityLabel(title)
    }
}

private struct PrimaryButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
        .font(.body.weight(.bold))
        .foregroundStyle(Color.white)
        .tint(.strollGreen)
        .buttonStyle(.borderedProminent)
        .controlSize(.small)   // shorter, so Skip shows under Tell me more without scrolling
    }
}

private struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .font(.body.weight(.bold))
            .buttonStyle(.bordered)
            .controlSize(.small)
    }
}

private struct GreenIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(Color.strollGreen)
            configuration.title
        }
    }
}

/// Three green dots that blink in turn while narration plays.
struct ListeningDots: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.strollGreen)
                        .frame(width: 6, height: 6)
                        .opacity(i == step ? 1 : 0.3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
