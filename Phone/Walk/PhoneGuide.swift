import AVFoundation
import UIKit
import UserNotifications

/// Plays the recorded narration clips (Resources/Audio) through whatever the iPhone is using:
/// connected headphones of any brand, or the speaker. Lines without a recording yet are read
/// by the iPhone's built-in voice instead (a placeholder until they're recorded; see
/// docs/content-drafts/README.md).
@MainActor
final class AudioGuide: NSObject, GuideVoice, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    var onInterrupted: (@MainActor () -> Void)?
    private var player: AVAudioPlayer?
    private let speech = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    /// The best installed English voice: premium, then enhanced, then the default.
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        return english.first { $0.quality == .premium }
            ?? english.first { $0.quality == .enhanced }
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }()
    private var continuation: CheckedContinuation<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        speech.delegate = self
        let center = NotificationCenter.default
        // A timer, alarm or call takes the audio: iOS pauses the clip, so pause the walk too.
        // Music started by the participant mid-place counts too: the walk pauses until Resume.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            guard type == .began else { return }
            Task { @MainActor in self?.interrupted() }
        })
        // The speed changed (story sheet): the clip playing now speeds up or slows down at once.
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.player?.rate = Float(GuideSpeed.current) }
        })
        // Headphones disconnected: pause rather than carry on out loud.
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.interrupted() }
        })
    }

    private func interrupted() {
        player?.pause()
        if speech.isSpeaking { speech.pauseSpeaking(at: .word) }
        onInterrupted?()
    }

    func play(_ line: Narration) async {
        stop()
        activateSession()
        guard !line.usesIPhoneVoice,
              let url = Bundle.main.url(forResource: line.clip, withExtension: "mp3")
                ?? Bundle.main.url(forResource: line.clip, withExtension: "m4a"),
              let next = try? AVAudioPlayer(contentsOf: url) else {
            await speak(line.text)   // no recording yet: the iPhone voice reads it
            return
        }
        next.delegate = self
        next.enableRate = true
        next.rate = Float(GuideSpeed.current)
        player = next
        await withCheckedContinuation { c in
            continuation = c
            if !next.play() { finish() }   // no audio route: skip the line rather than stall
        }
    }

    private func speak(_ text: String) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        // The iPhone voice's scale isn't linear; a gentle multiplier keeps it understandable.
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                             AVSpeechUtteranceDefaultSpeechRate * Float(0.5 + GuideSpeed.current * 0.5))
        utterance.postUtteranceDelay = 0.1
        self.utterance = utterance
        await withCheckedContinuation { c in
            continuation = c
            speech.speak(utterance)
        }
    }

    func stop() {
        player?.stop()
        player = nil
        utterance = nil
        if speech.isSpeaking || speech.isPaused { speech.stopSpeaking(at: .immediate) }
        finish()
    }

    func pause() {
        player?.pause()
        if speech.isSpeaking { speech.pauseSpeaking(at: .word) }
    }

    func resume() {
        activateSession()   // after an interruption the audio session has to be reactivated
        if speech.isPaused {
            if !speech.continueSpeaking() { finish() }
            return
        }
        guard let player else { return }
        if !player.play() { finish() }   // still can't play: move on rather than stall
    }

    /// Spoken audio that keeps playing with the screen locked or the ringer switch on silent.
    /// Other apps' music pauses while a place is narrated and carries on after (`placeDone`).
    private var holdingAudio = false
    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        if holdingAudio {
            try? session.setActive(true)   // e.g. after an interruption
            return
        }
        holdingAudio = true
        // Taking the audio pauses music. iOS refuses that to an app in the background (phone
        // locked), which used to skip the line silently.
        try? session.setCategory(.playback, mode: .spokenAudio)
        do {
            try session.setActive(true)
            StrollLog.audio.log("took the audio (other music paused)")
            return
        } catch {}
        // In the background: join the audio first (allowed), then take it over, which pauses
        // the music where iOS allows it. If it doesn't, the music is only lowered, so the line
        // still plays.
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            StrollLog.audio.log("in background: joined then took the audio (other music should pause)")
        } catch {
            StrollLog.audio.log("in background: could only lower other music: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// This place is over: give the audio back so paused music (Apple Music, Spotify, podcasts)
    /// can carry on. Apps decide for themselves whether to resume; most music apps do.
    func placeDone() {
        guard holdingAudio else { return }
        holdingAudio = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            StrollLog.audio.log("gave the audio back (other music can resume)")
        } catch {
            StrollLog.audio.log("couldn't give the audio back: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func finish() {
        continuation?.resume()
        continuation = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(finished)
        Task { @MainActor in self.clipEnded(id) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ failed: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(failed)
        Task { @MainActor in self.clipEnded(id) }
    }

    private func clipEnded(_ id: ObjectIdentifier) {
        guard let player, ObjectIdentifier(player) == id else { return }   // an older clip
        finish()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.speechEnded(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.speechEnded(id) }
    }

    private func speechEnded(_ id: ObjectIdentifier) {
        guard let utterance, ObjectIdentifier(utterance) == id else { return }   // an older line
        self.utterance = nil
        finish()
    }
}

/// Watches whether headphones (wired, AirPods or any Bluetooth earbuds) are connected to the
/// phone and tells the session, so Start can ask how to listen when they aren't.
@MainActor
final class HeadphoneWatcher {
    private var observer: NSObjectProtocol?

    static var connected: Bool {
        let headphones: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphones.contains($0.portType) }
    }

    /// Looks again before Stroll says headphones aren't there. Newer AirPods (automatic switching,
    /// ear detection) can be connected while the iPhone still sends sound to the speaker, until
    /// an app takes the audio. So take it for a moment, give iOS time to move it to the
    /// headphones, check, and give it back (music that paused carries on).
    static func recheck() async -> Bool {
        if connected { return true }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio)
        guard (try? audio.setActive(true)) != nil else { return connected }
        for _ in 0..<8 where !connected {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let found = connected
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        StrollLog.audio.log("headphone recheck: \(found ? "found" : "none", privacy: .public)")
        return found
    }

    func watch(_ session: ExploreSession) {
        session.recheckHeadphones = { await HeadphoneWatcher.recheck() }
        session.headphonesChanged(connected: Self.connected)
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak session] _ in
            Task { @MainActor in session?.headphonesChanged(connected: HeadphoneWatcher.connected) }
        }
    }
}

/// The phone's buzz, plus a notification when Stroll isn't on screen.
@MainActor
struct PhoneArrivalAlert: ArrivalAlert {
    func arrived(at poi: StrollContent.POI, category: StrollContent.Category?) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        guard UIApplication.shared.applicationState != .active else { return }
        ExploreNotifications.post(id: ExploreNotifications.arrivalID, after: nil, category: category)
    }
}

/// Local notifications for exploring. While Stroll is in the background, iOS pauses it during
/// the quiet gaps between points of interest, so a reminder is scheduled for when the next one
/// is due; opening Stroll then plays it.
enum ExploreNotifications {
    static let arrivalID = "stroll.arrival"
    static let upcomingID = "stroll.upcoming"

    /// Setup asks for this on its Notifications screen. Starting a set walk asks again, which only
    /// shows the iOS prompt if the participant tapped "Not now" there.
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Call when the app moves to the background.
    @MainActor
    static func scheduleReminder(for session: ExploreSession) {
        guard let seconds = session.secondsUntilNext else { return }
        post(id: upcomingID, after: max(1, seconds), category: nil)
    }

    /// Call when the app comes back to the foreground.
    static func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [upcomingID])
    }

    static func post(id: String, after seconds: Double?, category: StrollContent.Category?) {
        let content = UNMutableNotificationContent()
        content.title = "Something to notice nearby"
        content.body = category.map { "\($0.name). Open Stroll to listen." } ?? "Open Stroll to listen."
        content.sound = .default
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

extension ExploreSession {
    /// The session the app uses: demo walk, narration on the phone, phone buzz.
    static func live() -> ExploreSession {
        let content = StrollContent.shared
        return ExploreSession(content: content, voice: AudioGuide(), alert: PhoneArrivalAlert(), source: DemoWalk(content: content))
    }
}
