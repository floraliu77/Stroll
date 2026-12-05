import Foundation

// Runs the phone's exploring session through a fast demo walk on a Mac, with a fake voice
// and buzz, to check the flow without an iPhone. Run: Tools/check-walk-model.sh

@MainActor
final class FakeVoice: GuideVoice {
    var onInterrupted: (@MainActor () -> Void)?
    var spoken: [String] = []
    /// Whether Stroll is holding the audio (music paused): from a line starting until placeDone.
    var holdingAudio = false
    private var pending: CheckedContinuation<Void, Never>?
    private var clip = 0
    private var isPaused = false

    func play(_ line: Narration) async {
        spoken.append(key(line))
        holdingAudio = true
        clip += 1
        let mine = clip
        await withCheckedContinuation { c in
            pending = c
            // Each clip "lasts" 40 ms unless paused or stopped.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 40_000_000)
                while self.isPaused { try? await Task.sleep(nanoseconds: 10_000_000) }
                if self.clip == mine { self.finish() }
            }
        }
    }
    func stop() { finish() }
    func pause() { isPaused = true }
    func resume() { isPaused = false }
    func placeDone() { holdingAudio = false }
    private func finish() { pending?.resume(); pending = nil }
}

@MainActor
final class FakeAlert: ArrivalAlert {
    var arrivals: [String] = []
    func arrived(at poi: StrollContent.POI, category: StrollContent.Category?) { arrivals.append(poi.id) }
}

@MainActor
func waitFor(_ what: String, timeout: Double = 10, _ condition: () -> Bool) async {
    let start = Date()
    while !condition() {
        if Date().timeIntervalSince(start) > timeout { fail("timed out waiting for \(what)") }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}

/// What FakeVoice records for a line: its clip, or its text while it has no recording yet.
func key(_ line: Narration) -> String { line.clip.isEmpty ? "text:" + line.text : line.clip }
func key(_ line: StrollContent.Line) -> String { key(line.narration) }

/// Arrival checkpoints: waits for the place to come up; at a "find" place, waits for the
/// checkpoint line and taps Found it; then waits for the question. `also` adds a condition.
@MainActor
func reachQuestion(_ session: ExploreSession, _ what: String, also: () -> Bool = { true }) async {
    await waitFor(what) { (session.phase == .locating || session.phase == .prompt) && also() }
    if session.phase == .locating {
        await waitFor(what + ": checkpoint") { session.transcript.last?.text == session.content.lines.checkpoint.text }
        session.foundIt()
    }
    await waitFor(what + ": question") { session.phase == .prompt && session.transcript.last?.text == session.poi?.question.text }
}

func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    exit(1)
}

func check(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
    print("ok  \(message)")
}

@MainActor
func runChecks() async {
    let content = StrollContent.shared
    let order = Array(content.demoWalk.order.prefix(4))   // the first four; the full demo runs through all of Oakland
    let voice = FakeVoice()
    let alert = FakeAlert()
    let demo = DemoWalk(stops: order.compactMap { content.poi($0)?.coordinate }, firstSeconds: 0.2, gapSeconds: 0.2...0.3)
    let session = ExploreSession(content: content, voice: voice, alert: alert, source: demo,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))

    // Detector
    let first = content.poi(order[0])!
    check(POIDetector.poi(near: first.coordinate, in: content.pois, excluding: []) == first, "detector finds a POI at its own coordinate")
    check(POIDetector.poi(near: first.coordinate, in: content.pois, excluding: [first.id]) == nil, "detector skips POIs already visited")
    check(POIDetector.poi(near: .init(latitude: 0, longitude: 0), in: content.pois, excluding: []) == nil, "detector finds nothing far away")

    // Start: nothing until the first countdown ends
    session.start()
    check(session.phase == .exploring, "Start Exploring begins exploring")
    check(session.secondsUntilNext != nil, "first arrival is scheduled")
    check(alert.arrivals.isEmpty, "nothing arrives straight away")

    // First POI: buzz, photo, then the prompt (no cue line)
    await waitFor("first arrival") { session.phase == .preview }
    check(alert.arrivals == [order[0]], "first POI in the demo order arrives with a buzz")
    check(first.arrival == .find, "the first demo place has something to find")
    await waitFor("locating") { session.phase == .locating }
    await waitFor("checkpoint") { voice.spoken.last == key(content.lines.checkpoint) }
    check(voice.spoken == [key(first.locate), key(content.lines.checkpoint)], "the locate line, then the checkpoint (no cue, no question yet)")
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(session.phase == .locating, "the guide waits for Found it")
    session.foundIt()
    await waitFor("question spoken") { voice.spoken.last == key(first.question) }
    check(session.phase == .prompt, "Found it plays the question")
    check(session.transcript.map(key) == [key(first.locate), key(first.question)], "transcript shows where it is and the question")

    // Tell me more: reveal + story, transcript grows, then finished
    session.tellMeMore()
    await waitFor("story finished") { session.phase == .finished }
    let storyClips = [key(first.reveal)] + first.story.map(key)
    check(Array(voice.spoken.suffix(storyClips.count)) == storyClips, "reveal and story play in order")
    check(session.transcript.map(key) == [key(first.locate), key(first.question)] + storyClips, "transcript holds locate, question, reveal and story")
    check(session.visits.last?.outcome == .found, "POI recorded as found")
    check(session.secondsUntilNext == nil, "no countdown while the finished story is open")
    try? await Task.sleep(nanoseconds: 500_000_000)
    check(alert.arrivals.count == 1, "nothing new pops up until Keep exploring")

    // Keep exploring starts the countdown to the second POI
    session.keepExploring()
    check(session.phase == .exploring && session.secondsUntilNext != nil, "Keep exploring starts the next countdown")
    await waitFor("second arrival") { alert.arrivals.count == 2 }
    check(alert.arrivals[1] == order[1], "second POI follows the demo order")
    await reachQuestion(session, "second prompt")

    // An interruption (a timer going off) pauses, and Resume carries on
    voice.onInterrupted?()
    check(session.paused, "an audio interruption pauses the walk")
    session.resume()
    check(!session.paused, "Resume carries on after an interruption")

    // Skip
    session.skip()
    check(session.visits.last?.outcome == .skipped, "Skip records the POI as skipped")
    let skipped = content.pois.first { $0.id == order[1] }
    let skipClip = skipped?.skipLine?.audio ?? content.lines.skip.audio   // the place's own voice, if it has one
    await waitFor("skip line") { voice.spoken.last == skipClip }
    await waitFor("back to exploring") { session.phase == .exploring }
    check(session.poi == nil && session.transcript.isEmpty, "the stop closes after skipping")

    // Pause holds the countdown
    session.pause()
    let held = alert.arrivals.count
    try? await Task.sleep(nanoseconds: 500_000_000)
    check(alert.arrivals.count == held, "nothing arrives while paused")
    session.resume()

    // Third POI: leave the story early
    await reachQuestion(session, "third prompt") { alert.arrivals.count == 3 }
    session.tellMeMore()
    await waitFor("story playing") { session.phase == .story }
    session.keepExploring()
    check(session.phase == .exploring, "Keep exploring leaves the story early")
    check(session.visits.last?.outcome == .found, "leaving early still counts as found")

    // Fourth POI: hear the whole story
    await reachQuestion(session, "fourth prompt") { alert.arrivals.count == 4 }
    session.tellMeMore()
    await waitFor("fourth story finished") { session.phase == .finished }
    check(session.everythingVisited, "every POI has come up")

    // Each POI only once; after the last, nothing more until End
    try? await Task.sleep(nanoseconds: 500_000_000)
    check(alert.arrivals.count == order.count && Set(alert.arrivals).count == order.count, "each POI comes up once")

    // End
    session.keepExploring()
    session.end()
    check(session.phase == .ended, "End finishes the session")
    await waitFor("done line") { voice.spoken.last == content.lines.done.audio }
    check(alert.arrivals.count == order.count, "End doesn't buzz")
    session.reset()
    check(session.phase == .idle && session.poi == nil, "reset goes back to the map")

    // A new session starts from the first POI again
    session.start()
    await waitFor("first arrival again") { alert.arrivals.count == order.count + 1 }
    check(alert.arrivals.last == order[0], "a new session starts over")
    session.end()
    session.reset()

    await checkBusyArrivals(content)
    await checkQuietGap(content)
    await checkSkipVoice(content)
    await checkMusicPause(content)
    await checkSourceSwitch(content)
    await checkWatchMirror(content)
    await checkJournal(content)
    await checkSetWalk(content)
    await checkSetWalkDemo(content)
    await checkListening(content)
    await checkArrivalCheckpoints(content)
    await checkAutoContinueAndReadSwitch(content)
    await checkDemoGapAfterEarlyPlace(content)
    await checkAnywhereShuffle(content)
    checkJournalDays(content)
    print("All exploring checks passed.")
}

/// Taps from the watch drive the same session, and the state sent to the watch follows it.
@MainActor
func checkWatchMirror(_ content: StrollContent) async {
    let voice = FakeVoice()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: FakeAlert(), source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    let a = content.pois[0]
    check(session.mirrorState == .idle, "the watch starts on the start screen")
    session.handle(.start)
    check(session.mirrorState.phase == .exploring, "Start Exploring on the watch starts the phone's session")
    source.onLocation?(a.coordinate)
    await reachQuestion(session, "prompt")
    check(session.mirrorState.poiID == a.id, "the watch is told which POI to show")
    session.handle(.pause)
    check(session.mirrorState.paused, "Pause on the watch pauses the phone")
    session.handle(.resume)
    session.handle(.tellMeMore)
    await waitFor("story") { session.phase == .story }
    check(session.visits.last?.outcome == .found, "Tell me more on the watch records a find")
    session.handle(.keepExploring)
    check(session.mirrorState.phase == .exploring && session.mirrorState.foundCount == 1, "the watch sees the found count")
    session.handle(.end)
    check(session.mirrorState.phase == .ended, "End on the watch ends the session")
    session.handle(.reset)
    check(session.mirrorState.phase == .idle, "Done on the watch goes back to the start")
    // Developer tools: Restart walk in the middle of a story, paused.
    session.handle(.start)
    source.onLocation?(content.pois[1].coordinate)
    await reachQuestion(session, "second prompt")
    session.handle(.tellMeMore)
    session.handle(.pause)
    session.reset()
    check(session.mirrorState.phase == .idle && !session.mirrorState.paused && session.poi == nil,
          "Restart walk mid-story takes the phone and watch back to the start")
    check(session.secondsUntilNext == nil, "nothing is scheduled after Restart walk")
    session.handle(.start)
    check(session.phase == .exploring, "a new walk can start after Restart walk")
    session.handle(.end)
    let data = RemoteCoding.encode(session.mirrorState)!
    check(RemoteCoding.decode(MirrorState.self, from: data) == session.mirrorState, "the watch state survives a JSON round trip")
    check(RemoteCoding.decode(WatchAction.self, from: RemoteCoding.encode(WatchAction.skip)!) == .skip, "watch taps survive a JSON round trip")
}

/// A location source driven by hand, like live GPS.
@MainActor
final class ManualSource: LocationSource {
    var onLocation: (@MainActor (StrollContent.Coordinate) -> Void)?
    var isFinished = false
    var secondsUntilNext: Double? { nil }
    func start() {}
    func stop() {}
    func pause() {}
    func resume() {}
    func participantIsFree() {}
}

/// After a stop, nothing new comes up for the quiet gap. A place still in range when the gap
/// ends comes up then; one the participant walked past is let go. Pausing pauses the gap.
@MainActor
func checkQuietGap(_ content: StrollContent) async {
    let alert = FakeAlert()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: FakeVoice(), alert: alert, source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0.4))
    let a = content.pois[0], b = content.pois[1], c = content.pois[2]
    let farAway = StrollContent.Coordinate(latitude: 0, longitude: 0)
    session.start()
    source.onLocation?(a.coordinate)
    await reachQuestion(session, "prompt")
    session.skip()
    await waitFor("back to exploring") { session.phase == .exploring }
    source.onLocation?(b.coordinate)
    try? await Task.sleep(nanoseconds: 150_000_000)
    check(alert.arrivals == [a.id], "nothing comes up during the quiet gap after a stop")
    await waitFor("arrival after the gap", timeout: 3) { alert.arrivals.count == 2 }
    check(alert.arrivals.last == b.id, "a place still in range comes up when the gap ends")

    await reachQuestion(session, "second prompt")
    session.skip()
    await waitFor("back to exploring again") { session.phase == .exploring }
    source.onLocation?(c.coordinate)
    source.onLocation?(farAway)   // walked on before the gap ended
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(alert.arrivals.count == 2, "a place walked past during the gap is let go")
    source.onLocation?(c.coordinate)
    await waitFor("arrival once back in range") { alert.arrivals.count == 3 }
    check(alert.arrivals.last == c.id, "after the gap, walking up to a place brings it up as usual")

    await reachQuestion(session, "third prompt")
    session.skip()
    await waitFor("exploring after third") { session.phase == .exploring }
    session.pause()
    source.onLocation?(content.pois[3].coordinate)
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(alert.arrivals.count == 3, "the quiet gap doesn't run out while paused")
    session.resume()
    await waitFor("arrival after resuming", timeout: 3) { alert.arrivals.count == 4 }
    check(alert.arrivals.last == content.pois[3].id, "the gap carries on after Resume")
    session.end()
}

/// "Alright, got it. Moving on." after Skip uses the place's own line (its voice) when it has one.
@MainActor
func checkSkipVoice(_ content: StrollContent) async {
    guard let own = content.pois.first(where: { $0.skipLine != nil }),
          let shared = content.pois.first(where: { $0.skipLine == nil }) else {
        print("ok  (every place has its own skip line, or none does: nothing to compare)")
        return
    }
    let voice = FakeVoice()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: FakeAlert(), source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    session.start()
    source.onLocation?(own.coordinate)
    await reachQuestion(session, "own prompt")
    session.skip()
    await waitFor("own skip line") { voice.spoken.last == own.skipLine!.audio }
    check(true, "Skip at a place with its own skip line plays that line")
    await waitFor("exploring") { session.phase == .exploring }
    source.onLocation?(shared.coordinate)
    await reachQuestion(session, "shared prompt")
    session.skip()
    await waitFor("shared skip line") { voice.spoken.last == content.lines.skip.audio }
    check(true, "Skip at a place without one plays the shared line")
    session.end()
}

/// Music stays paused for a whole place (question through story), comes back once the story
/// ends (before Keep exploring is tapped), and after a skip.
@MainActor
func checkMusicPause(_ content: StrollContent) async {
    let first = content.pois[0], second = content.pois[1]
    let voice = FakeVoice()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: FakeAlert(), source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    session.start()
    source.onLocation?(first.coordinate)
    await reachQuestion(session, "prompt")
    await waitFor("question spoken") { voice.spoken.last == key(first.question) }
    try? await Task.sleep(nanoseconds: 100_000_000)   // the question has finished; they're deciding
    check(voice.holdingAudio, "music stays paused while the participant decides on the question")
    session.tellMeMore()
    await waitFor("story finished") { session.phase == .finished }
    check(!voice.holdingAudio, "music comes back when the story ends, before Keep exploring")
    session.keepExploring()
    source.onLocation?(second.coordinate)
    await reachQuestion(session, "second prompt")
    session.skip()
    await waitFor("exploring") { session.phase == .exploring }
    check(!voice.holdingAudio, "music comes back after a skip")
    session.end()
    await waitFor("done line") { !voice.holdingAudio && voice.spoken.last == content.lines.done.audio }
    check(true, "music comes back after the walk-complete line")
}

/// Developer tools switches between the demo walk and real location, only before a walk.
@MainActor
func checkSourceSwitch(_ content: StrollContent) async {
    let alert = FakeAlert()
    let first = ManualSource(), second = ManualSource()
    let session = ExploreSession(content: content, voice: FakeVoice(), alert: alert, source: first,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    check(session.useSource(second), "the location source can change before a walk")
    check(first.onLocation == nil, "the old source no longer feeds the walk")
    session.start()
    check(!session.useSource(first), "the location source can't change during a walk")
    second.onLocation?(content.pois[0].coordinate)
    await waitFor("arrival from the new source") { alert.arrivals.count == 1 }
    check(alert.arrivals == [content.pois[0].id], "the new source brings up places")
    session.end()
    session.reset()
    check(session.useSource(first), "the source can change again after the walk")
}

/// A location that comes in mid-story waits, then arrives once the participant is free.
@MainActor
func checkBusyArrivals(_ content: StrollContent) async {
    let voice = FakeVoice()
    let alert = FakeAlert()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: alert, source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    let a = content.pois[0], b = content.pois[1]
    session.start()
    source.onLocation?(a.coordinate)
    await reachQuestion(session, "prompt")
    session.tellMeMore()
    await waitFor("story") { session.phase == .story }
    source.onLocation?(b.coordinate)
    check(alert.arrivals == [a.id], "a location mid-story doesn't interrupt it")
    await waitFor("story finished") { session.phase == .finished }
    check(alert.arrivals == [a.id], "it still waits while the finished story is open")
    session.keepExploring()
    await waitFor("waiting arrival") { alert.arrivals.count == 2 }
    check(alert.arrivals == [a.id, b.id], "it arrives after Keep exploring")
    source.onLocation?(a.coordinate)
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(alert.arrivals.count == 2, "returning to a visited POI doesn't buzz again")
    session.end()
}

await runChecks()

/// The Journal fills in live from the walk and survives a restart.
@MainActor
func checkJournal(_ content: StrollContent) async {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("stroll-journal-check-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let journal = JournalStore(url: file)
    check(journal.entries.isEmpty, "a new journal is empty")

    let source = ManualSource()
    let session = ExploreSession(content: content, voice: FakeVoice(), alert: FakeAlert(), source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    session.onVisit = { journal.add(poiID: $0.poiID, outcome: $0.outcome, at: $0.at, walkID: $0.walkID, tripID: $0.tripID) }
    let a = content.pois[0], b = content.pois[1]
    session.start()
    source.onLocation?(a.coordinate)
    await reachQuestion(session, "prompt")
    session.tellMeMore()
    check(journal.entries.first?.poiID == a.id && journal.entries.first?.outcome == .found, "Tell me more adds a find to the journal straight away")
    session.keepExploring()
    source.onLocation?(b.coordinate)
    await reachQuestion(session, "second prompt")
    session.skip()
    check(journal.entries.map(\.poiID) == [b.id, a.id], "the journal lists the newest first")
    check(journal.entries.first?.outcome == .skipped, "Skip adds a skipped entry")
    check(journal.entries.allSatisfy { $0.walkID == nil } && journal.items.count == 2,
          "finds while exploring freely each get their own journal card")
    session.end()

    // Two walks of the same route, and a free find in between: each walk is one card.
    let walkFile = FileManager.default.temporaryDirectory.appendingPathComponent("stroll-journal-walks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: walkFile) }
    let walks = JournalStore(url: walkFile)
    let first = UUID(), second = UUID(), t = Date()
    walks.add(poiID: a.id, outcome: .found, at: t, walkID: "oakland", tripID: first)
    walks.add(poiID: b.id, outcome: .skipped, at: t + 1, walkID: "oakland", tripID: first)
    walks.add(poiID: a.id, outcome: .found, at: t + 2)
    walks.add(poiID: a.id, outcome: .found, at: t + 3, walkID: "oakland", tripID: second)
    let items = walks.items
    check(items.count == 3, "the journal shows two walks and one free find (3 cards, not 4)")
    if case .walk(let trip, _, let found) = items[0] { check(trip == second && found.count == 1, "the newest walk comes first") }
    else { check(false, "the newest walk comes first") }
    if case .place = items[1] { check(true, "the free find sits between the walks") } else { check(false, "the free find sits between the walks") }
    if case .walk(_, _, let found) = items[2] { check(found.map(\.poiID) == [a.id, b.id], "a walk's finds are in the order they were found") }
    else { check(false, "a walk's finds are in the order they were found") }
    check(JournalStore(url: walkFile).items == items, "walk cards are still there after reopening the app")

    // One entry per place outside walks; inside walks a place can show again.
    let onceFile = FileManager.default.temporaryDirectory.appendingPathComponent("stroll-journal-once-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: onceFile) }
    let once = JournalStore(url: onceFile)
    once.add(poiID: a.id, outcome: .found, at: t)
    once.add(poiID: b.id, outcome: .found, at: t + 1)
    once.add(poiID: a.id, outcome: .skipped, at: t + 2)   // came up again in a later session
    check(once.entries.filter { $0.tripID == nil && $0.poiID == a.id }.count == 1, "a place found twice outside walks has one journal entry")
    check(once.entries.first?.poiID == a.id, "finding it again moves it to the top")
    check(once.entries.first?.outcome == .found, "explored once stays explored, even if skipped later")
    once.add(poiID: a.id, outcome: .found, at: t + 3, walkID: "oakland", tripID: first)
    once.add(poiID: a.id, outcome: .found, at: t + 4, walkID: "oakland", tripID: second)
    check(once.entries.filter { $0.poiID == a.id }.count == 3, "inside walks the same place can appear again (one per walk)")

    // A journal saved with duplicates (before this fix) is cleaned up when the app opens.
    let oldFile = FileManager.default.temporaryDirectory.appendingPathComponent("stroll-journal-old-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: oldFile) }
    let dupes = [JournalStore.Entry(id: UUID(), poiID: a.id, outcome: .skipped, at: t + 2),
                 JournalStore.Entry(id: UUID(), poiID: b.id, outcome: .found, at: t + 1),
                 JournalStore.Entry(id: UUID(), poiID: a.id, outcome: .found, at: t)]
    try? JSONEncoder().encode(dupes).write(to: oldFile)
    let cleaned = JournalStore(url: oldFile).entries
    check(cleaned.map(\.poiID) == [a.id, b.id] && cleaned[0].outcome == .found, "duplicates saved before the fix are merged when the app opens")

    let reopened = JournalStore(url: file)
    check(reopened.entries == journal.entries, "the journal is still there after reopening the app")
    reopened.clear()
    check(JournalStore(url: file).entries.isEmpty, "Clear empties the saved journal")
}

/// A set walk: only the route's stops come up, in order, with a direction before each. Skipping
/// a stop or walking to a later one moves on; the walk ends by itself after the last stop.
@MainActor
func checkSetWalk(_ content: StrollContent) async {
    let route = content.route("oakland")!
    let stops = route.stops.map { content.poi($0.poi)! }
    let offRoute = content.pois.first { poi in !route.stops.contains { $0.poi == poi.id } }!
    let voice = FakeVoice()
    let alert = FakeAlert()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: alert, source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 5))

    session.start(walk: route)
    check(session.route?.id == route.id && session.stopIndex == 0, "a set walk starts at its first stop")
    await waitFor("first direction") { voice.spoken.contains(route.stops[0].cue!.audio) }
    check(true, "the direction to the first stop is spoken")
    await waitFor("music back after the direction") { !voice.holdingAudio }
    check(true, "music comes back after a direction")
    check(session.mirrorState.walkID == route.id && session.mirrorState.stopIndex == 0, "the watch is told the walk and stop")

    source.onLocation?(offRoute.coordinate)
    source.onLocation?(stops[1].coordinate)
    try? await Task.sleep(nanoseconds: 50_000_000)
    // stops[1] is a later stop, so it does come up (jumping ahead); the off-route place never does.
    await waitFor("arrival") { alert.arrivals.count == 1 }
    check(!alert.arrivals.contains(offRoute.id), "places off the route don't come up on a set walk")
    check(alert.arrivals == [stops[1].id] && session.stopIndex == 1, "walking to a later stop first jumps ahead to it")
    await reachQuestion(session, "prompt")
    session.tellMeMore()
    check(session.foundStop(1) && !session.foundStop(0), "the stop heard is marked found, the one passed isn't")
    await waitFor("story finished") { session.phase == .finished }
    let spokenBefore = voice.spoken.count
    session.keepExploring()
    check(session.phase == .exploring && session.stopIndex == 2, "Continue walk moves on to the next stop")
    await waitFor("next direction") { voice.spoken.count > spokenBefore }
    check(voice.spoken.last == route.stops[2].cue!.audio, "the next stop's direction plays straight away (no quiet gap)")
    source.onLocation?(stops[0].coordinate)
    try? await Task.sleep(nanoseconds: 100_000_000)
    check(alert.arrivals.count == 1, "a stop already passed doesn't come up")

    session.skipStop()
    check(session.stopIndex == 3, "Skip this stop moves on without going there")
    await waitFor("last direction") { voice.spoken.last == route.stops[3].cue!.audio }
    check(true, "skipping a stop plays the next direction")
    check(session.visits.count == 1, "a skipped-over stop isn't added to the Journal")
    check(session.visits.allSatisfy { $0.walkID == route.id && $0.tripID != nil && $0.tripID == session.tripID },
          "finds on a set walk are tagged with the walk (one journal card per walk)")

    source.onLocation?(stops[3].coordinate)
    await reachQuestion(session, "last prompt")
    session.skip()
    await waitFor("walk ended") { session.phase == .ended }
    check(session.route?.id == route.id, "the walk ends by itself after the last stop")
    await waitFor("done line") { voice.spoken.last == content.lines.done.audio }
    check(true, "the walk-complete line plays")
    session.reset()
    check(session.route == nil && session.stopIndex == 0 && session.mirrorState.phase == .idle && session.mirrorState.walkID == nil, "Done goes back to the start, out of the set walk")

    // From the watch
    session.start(walk: route)
    session.handle(.skipStop)
    check(session.stopIndex == 1, "Skip this stop on the watch moves the phone on")
    session.handle(.skipStop); session.handle(.skipStop); session.handle(.skipStop)
    check(session.phase == .ended, "skipping the last stop ends the walk")
    session.reset()
    session.start()
    check(session.route == nil, "exploring freely after a set walk isn't on a route")
    source.onLocation?(offRoute.coordinate)
    await waitFor("free arrival") { alert.arrivals.last == offRoute.id }
    check(true, "exploring freely still brings up any place")
    session.end()
    let data = RemoteCoding.encode(MirrorState(phase: .exploring, poiID: nil, paused: false, foundCount: 0, everythingVisited: false, walkID: route.id, stopIndex: 2))!
    check(RemoteCoding.decode(MirrorState.self, from: data)?.stopIndex == 2, "the walk progress survives a JSON round trip")

    // Distance and time
    check(route.meters > 0 && route.minutes > 0, "a set walk has a distance and a time")
    check(route.minutesLeft(from: 0, in: content) <= route.minutes, "time left at the start is no more than the whole walk")
    check(route.minutesLeft(from: 3, in: content) < route.minutesLeft(from: 1, in: content), "time left goes down as the walk goes on")
}

/// The demo walk follows a set walk's stops, and keeps going after a skipped stop.
@MainActor
func checkSetWalkDemo(_ content: StrollContent) async {
    let route = content.route("oakland")!
    let alert = FakeAlert()
    let demo = DemoWalk(stops: content.demoWalk.order.compactMap { content.poi($0)?.coordinate }, firstSeconds: 0.1, gapSeconds: 0.1...0.15,
                        walkGapSeconds: 0.12)
    let session = ExploreSession(content: content, voice: FakeVoice(), alert: alert, source: demo,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 5))
    session.start(walk: route)
    session.skipStop()   // before the first stop comes up
    await waitFor("demo arrival") { alert.arrivals.count == 1 }
    check(alert.arrivals == [route.stops[1].poi], "the demo walk goes on to the next stop after a skip")

    // On a set walk the next stop comes a fixed time after Continue walk, not a random one.
    let steady = DemoWalk(stops: [], firstSeconds: 1, gapSeconds: 50...60, walkGapSeconds: 30)
    steady.follow(route.stops.compactMap { content.poi($0.poi)?.coordinate })
    steady.start()
    steady.participantIsFree()
    steady.onLocation = { _ in }
    try? await Task.sleep(nanoseconds: 1_200_000_000)   // the first stop arrives
    steady.participantIsFree()
    check(steady.secondsUntilNext == 30, "demo walk: each next stop on a set walk comes exactly 30 s after Continue walk")
    steady.stop()
    session.end()
    session.reset()
}

/// No headphones: Start asks how to listen (MJ's ethics audit). Read mode shows the story as
/// text with no sound; headphones connecting offers the voice; the watch can answer too.
@MainActor
func checkListening(_ content: StrollContent) async {
    let voice = FakeVoice()
    let source = ManualSource()
    let alert = FakeAlert()
    let session = ExploreSession(content: content, voice: voice, alert: alert, source: source,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    let poi = content.pois[0]

    // With headphones, Start starts straight away.
    session.requestStart()
    check(session.phase == .exploring && session.listenQuestion == nil, "with headphones, Start starts without asking")
    session.end(); session.reset()

    // Without: it asks, and Cancel leaves everything as it was.
    session.headphonesChanged(connected: false)
    session.requestStart()
    check(session.phase == .idle && session.listenQuestion != nil, "without headphones, Start asks how to listen first")
    check(session.mirrorState.askingHowToListen, "the watch shows the question too")
    session.answer(.cancel)
    check(session.phase == .idle && session.listenQuestion == nil, "Cancel doesn't start")

    // "I'll connect them": waits, then starts by itself (with the voice).
    session.requestStart()
    session.answer(.connectHeadphones)
    check(session.phase == .idle && session.waitingForHeadphones != nil, "I'll connect them waits for headphones")
    session.headphonesChanged(connected: true)
    check(session.phase == .exploring && !session.reading, "connecting the headphones starts exploring by itself")
    session.end(); session.reset()

    // Play out loud: starts with the voice.
    session.headphonesChanged(connected: false)
    session.requestStart()
    session.answer(.outLoud)
    check(session.phase == .exploring && !session.reading, "Play out loud starts with the voice")
    session.end(); session.reset()

    // Read mode, chosen on the watch: no sound, lines shown one at a time.
    let spokenBefore = voice.spoken.count
    session.requestStart()
    session.handle(.listenByReading)
    check(session.phase == .exploring && session.reading, "Read mode (from the watch) starts with no sound")
    source.onLocation?(poi.coordinate)
    await reachQuestion(session, "prompt shown")
    check(session.transcript.map(\.text) == [poi.locate.text, poi.question.text], "Read mode shows where it is and the question")
    check(alert.arrivals.last == poi.id, "Read mode still buzzes")
    check(session.mirrorState.reading, "the watch knows it's Read mode")
    session.tellMeMore()
    await waitFor("whole story shown", timeout: 1) { session.phase == .finished }
    check(session.transcript.count == session.introLines.count + 1 + poi.story.count, "Read mode shows the whole story at once, with no timing")
    check(session.speaking == nil, "nothing is highlighted as being read")
    check(voice.spoken.count == spokenBefore, "nothing is played in Read mode")

    // Headphones connect: offer the voice; yes turns it on (Replay now plays out loud).
    session.headphonesChanged(connected: true)
    check(session.offeringVoice && session.mirrorState.offeringVoice, "headphones connecting in Read mode offers the voice")
    session.handle(.voiceOn)
    check(!session.reading && !session.offeringVoice, "Turn on voice leaves Read mode")
    session.replay()
    await waitFor("voice back on") { voice.spoken.count > spokenBefore }
    check(true, "after Turn on voice, the guide speaks")
    session.end(); session.reset()
    check(!session.reading, "Read mode ends with the walk")
}


/// Arrival checkpoints (Mara's plan, docs/plans/arrival-checkpoints.md): "find" places wait for
/// Found it, with Help once, a nudge and then giving up; "here" pauses; "gone" asks straight away.
@MainActor
func checkArrivalCheckpoints(_ content: StrollContent) async {
    let quick = ExploreSession.Timing(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0,
                                      nudgeAfter: 0.3, giveUpAfter: 0.3, herePause: 0.3)
    let withHelp = content.pois.first { $0.arrival == .find && $0.findHelp != nil }!
    let noHelp = content.pois.first { $0.arrival == .find && $0.findHelp == nil }!
    let here = content.pois.first { $0.arrival == .here }!
    let gone = content.pois.first { $0.arrival == .gone }!
    let lines = content.lines

    // Help me find it: the help line, the checkpoint again, offered once; Found it after it.
    var voice = FakeVoice()
    var alert = FakeAlert()
    var source = ManualSource()
    var session = ExploreSession(content: content, voice: voice, alert: alert, source: source, timing: quick)
    session.start()
    source.onLocation?(withHelp.coordinate)
    await waitFor("locating") { session.phase == .locating && voice.spoken.last == key(lines.checkpoint) }
    check(session.canHelp && !session.mirrorState.helpGiven, "Help me find it is offered at a place with a help line")
    session.handle(.helpMeFind)
    await waitFor("help, then the checkpoint again") {
        Array(voice.spoken.suffix(2)) == [key(withHelp.findHelp!), key(lines.checkpoint)]
    }
    check(!session.canHelp && session.mirrorState.helpGiven, "Help is offered only once")
    await waitFor("nudge after help") { voice.spoken.last == key(lines.nudgeNoHelp) || voice.spoken.last == key(lines.nudge) }
    check(voice.spoken.last == key(lines.nudgeNoHelp), "after the clue, the nudge doesn't offer another one")
    session.handle(.foundIt)
    await waitFor("question after help") { voice.spoken.last == key(withHelp.question) }
    check(session.transcript.map(key) == [key(withHelp.locate), key(withHelp.findHelp!), key(withHelp.question)],
          "the transcript keeps the help line above the question")
    session.tellMeMore()
    await waitFor("story") { session.phase == .finished }
    check(session.transcript.prefix(3).map(key) == [key(withHelp.locate), key(withHelp.findHelp!), key(withHelp.question)],
          "the story shows locate, help and question above it")
    session.end(); session.reset()

    // No help line: no Help button. No tap: the nudge, then give up, saved as skipped.
    session.start()
    source.onLocation?(noHelp.coordinate)
    await waitFor("locating, no help") { session.phase == .locating }
    check(!session.canHelp && session.mirrorState.helpGiven, "no Help button where there's no help line")
    await waitFor("nudge") { voice.spoken.last == key(lines.nudgeNoHelp) }
    check(session.phase == .locating, "the nudge keeps waiting, and doesn't offer a clue where there's none")
    await waitFor("give up") { voice.spoken.last == key(lines.giveUp) }
    await waitFor("back to exploring after giving up") { session.phase == .exploring }
    check(session.visits.last?.poiID == noHelp.id && session.visits.last?.outcome == .skipped, "giving up saves the place as skipped")
    session.end(); session.reset()

    // Pause stops the wait: no nudge while paused.
    session.start()
    source.onLocation?(withHelp.coordinate)
    await waitFor("locating again") { session.phase == .locating && voice.spoken.last == key(lines.checkpoint) }
    session.pause()
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(voice.spoken.last == key(lines.checkpoint) && session.phase == .locating, "no nudge or give-up while paused")
    session.resume()
    await waitFor("nudge after resuming") { voice.spoken.last == key(lines.nudge) }
    check(true, "with the clue still unused, the nudge offers it")
    check(true, "the wait carries on after Resume")
    session.skip()
    await waitFor("skip while locating") { session.phase == .exploring }
    check(session.visits.last?.outcome == .skipped, "Skip works while waiting for Found it")
    session.end(); session.reset()

    // "here": locate, a pause, then the question with no tap.
    voice = FakeVoice(); alert = FakeAlert(); source = ManualSource()
    session = ExploreSession(content: content, voice: voice, alert: alert, source: source, timing: quick)
    session.start()
    source.onLocation?(here.coordinate)
    await waitFor("here: locate") { voice.spoken.last == key(here.locate) }
    check(session.phase == .prompt, "\"here\" places skip the checkpoint")
    let locatedAt = Date()
    await waitFor("here: question") { voice.spoken.last == key(here.question) }
    check(Date().timeIntervalSince(locatedAt) >= 0.25, "\"here\" pauses before the question")
    session.end(); session.reset()

    // "gone": locate, then the question straight away.
    session.start()
    source.onLocation?(gone.coordinate)
    await waitFor("gone: question") { voice.spoken.last == key(gone.question) }
    check(Array(voice.spoken.suffix(2)) == [key(gone.locate), key(gone.question)], "\"gone\" asks straight after the locate line")
    session.end(); session.reset()

    // Read mode: no timers at the checkpoint.
    session.start(reading: true)
    source.onLocation?(noHelp.coordinate)
    await waitFor("read: locating") { session.phase == .locating }
    try? await Task.sleep(nanoseconds: 900_000_000)
    check(session.phase == .locating && session.transcript.last?.text == lines.checkpoint.text,
          "Read mode waits for Found it with no nudge or give-up")
    session.foundIt()
    await waitFor("read: question") { session.phase == .prompt }
    check(session.transcript.map(\.text) == [noHelp.locate.text, noHelp.question.text], "Read mode shows the question after Found it")
    session.end(); session.reset()

    // Set walk: giving up moves on to the next stop.
    let route = content.route("oakland")!
    let firstStop = content.poi(route.stops[0].poi)!
    session.start(walk: route)
    source.onLocation?(firstStop.coordinate)
    await waitFor("walk: locating") { session.phase == .locating }
    await waitFor("walk: give up") { session.phase == .exploring && session.stopIndex == 1 }
    check(!session.foundStop(0), "a stop given up on isn't counted as found, and the walk moves on")
    session.end(); session.reset()
}


/// After the story, Stroll moves on by itself if nobody taps (silently); the Listen / Read
/// switch works mid-place.
@MainActor
func checkAutoContinueAndReadSwitch(_ content: StrollContent) async {
    let quick = ExploreSession.Timing(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0,
                                      nudgeAfter: 5, giveUpAfter: 5, herePause: 0.05, autoContinueAfter: 0.4)
    let voice = FakeVoice()
    let source = ManualSource()
    let session = ExploreSession(content: content, voice: voice, alert: FakeAlert(), source: source, timing: quick)
    let gone = content.pois.first { $0.arrival == .gone }!
    session.start()
    source.onLocation?(gone.coordinate)
    await reachQuestion(session, "question")
    session.tellMeMore()
    await waitFor("finished") { session.phase == .finished }
    let spokenAtEnd = voice.spoken.count
    await waitFor("auto-continue", timeout: 3) { session.phase == .exploring }
    check(voice.spoken.count == spokenAtEnd, "with no tap after the story, Stroll moves on by itself, silently")
    check(session.visits.last?.outcome == .found, "a place left by auto-continue still counts as found")
    session.end(); session.reset()

    // Read switch mid-story: the rest shows at once, no more sound; Listen brings the voice back.
    session.start()
    source.onLocation?(gone.coordinate)
    await reachQuestion(session, "question again")
    session.tellMeMore()
    await waitFor("story playing") { session.phase == .story && session.speaking != nil }
    session.handle(.readMode)
    await waitFor("story shown at once", timeout: 1) { session.phase == .finished }
    check(session.reading && session.mirrorState.reading, "Read switches to text mid-story, and the watch follows")
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(session.phase == .finished, "no auto-continue in Read mode")
    let before = voice.spoken.count
    session.handle(.voiceOn)
    check(!session.reading, "Listen switches the voice back on")
    await waitFor("story played on") { session.phase == .finished && voice.spoken.count > before }
    check(!session.canContinueListening, "back on Listen, the story plays on by itself from where Read started")

    // Read from the start, then Listen at the question: it speaks from the beginning.
    session.end(); session.reset()
    session.start(reading: true)
    source.onLocation?(gone.coordinate)
    await waitFor("question shown in Read mode") { session.phase == .prompt && session.transcript.count == 2 }
    let silent = voice.spoken.count
    session.handle(.voiceOn)
    await waitFor("speaks from the beginning") { voice.spoken.count >= silent + 2 }
    check(Array(voice.spoken.suffix(2)) == [key(gone.locate), key(gone.question)], "Listen at the question plays the locate line, then the question")
    session.end(); session.reset()

    // Read from the start, then Listen once the story is up: nothing to pick up from, so the story
    // plays from the reveal (it used to stay silent; Build 8, Christopher Lyman Magee Memorial).
    session.start(reading: true)
    source.onLocation?(gone.coordinate)
    await waitFor("question in Read mode") { session.phase == .prompt && session.transcript.count == 2 }
    session.tellMeMore()
    await waitFor("story shown in Read mode") { session.phase == .finished }
    let readOnly = voice.spoken.count
    session.handle(.voiceOn)
    await waitFor("story plays after Listen", timeout: 2) { voice.spoken.count > readOnly }
    check(voice.spoken[readOnly] == key(gone.reveal), "Listen after a story read from the start plays it from the reveal")
    session.end(); session.reset()

    // Listen with no headphones asks first: nothing plays until Play out loud.
    session.start()
    source.onLocation?(gone.coordinate)
    await reachQuestion(session, "question, no headphones")
    session.tellMeMore()
    await waitFor("story playing again") { session.phase == .story && session.speaking != nil }
    session.useReadMode()
    await waitFor("shown at once") { session.phase == .finished }
    session.headphonesChanged(connected: false)
    let quiet = voice.spoken.count
    session.handle(.voiceOn)
    check(session.reading && session.confirmingOutLoud && session.mirrorState.confirmingOutLoud,
          "Listen without headphones asks first, on the phone and the watch")
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(voice.spoken.count == quiet, "nothing plays until Play out loud")
    session.handle(.keepReadingInstead)
    check(session.reading && !session.confirmingOutLoud, "Keep reading stays in Read mode")
    session.chooseListen()
    session.handle(.playOutLoud)
    await waitFor("plays out loud after confirming") { voice.spoken.count > quiet }
    check(!session.reading, "Play out loud switches to Listen and plays on")
    session.headphonesChanged(connected: true)
    session.end(); session.reset()

    // Speed: the watch sets it, and is told which one is on.
    let saved = UserDefaults.standard.object(forKey: GuideSpeed.key)
    session.handle(.speedFast)
    check(GuideSpeed.current == 1.25 && session.mirrorState.speed == 1.25, "the watch can set the voice speed")
    session.handle(.speedNormal)
    check(GuideSpeed.current == 1, "back to 1×")
    if let saved { UserDefaults.standard.set(saved, forKey: GuideSpeed.key) } else { UserDefaults.standard.removeObject(forKey: GuideSpeed.key) }
}


/// Demo mode: a place brought up early from Developer tools stops the countdown, so the next
/// place comes a full gap after it's skipped, not straight away (testing, Build 8).
@MainActor
func checkDemoGapAfterEarlyPlace(_ content: StrollContent) async {
    let order = content.demoWalk.order
    let demo = DemoWalk(stops: order.compactMap { content.poi($0)?.coordinate }, firstSeconds: 0.6, gapSeconds: 0.6...0.6)
    let alert = FakeAlert()
    let session = ExploreSession(content: content, voice: FakeVoice(), alert: alert, source: demo,
                                 timing: .init(preview: 0.05, betweenLines: 0.01, quietAfterStop: 0))
    session.start()
    try? await Task.sleep(nanoseconds: 200_000_000)
    let early = content.pois.first { !order.prefix(3).contains($0.id) }!
    session.arriveNow(early.id)
    check(demo.secondsUntilNext == nil, "bringing up a place stops the demo countdown")
    try? await Task.sleep(nanoseconds: 700_000_000)   // past where the old countdown would have run out
    await waitFor("place open") { [.locating, .prompt].contains(session.phase) }
    session.skip()
    await waitFor("exploring after skip", timeout: 3) { session.phase == .exploring }
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(alert.arrivals == [early.id], "the next demo place doesn't come straight after skipping")
    await waitFor("next demo place after a full gap", timeout: 3) { alert.arrivals.count == 2 }
    check(alert.arrivals.last == order.first, "then the demo carries on with its own list")
    session.end()
}

/// Stroll from anywhere: a neighbourhood's places, each once, in a new random order each time;
/// a set walk's stops stay in order.
@MainActor
func checkAnywhereShuffle(_ content: StrollContent) async {
    let area = content.areas.first { content.pois(in: $0).count >= 6 }!
    let places = content.pois(in: area).map(\.coordinate)
    func playThrough(_ walk: DemoWalk, count: Int) async -> [StrollContent.Coordinate] {
        var heard: [StrollContent.Coordinate] = []
        walk.onLocation = { heard.append($0) }
        walk.start()
        for n in 0..<count {
            walk.participantIsFree()
            await waitFor("place \(n + 1)", timeout: 2) { heard.count == n + 1 }
        }
        walk.stop()
        return heard
    }
    let anywhere = DemoWalk(stops: places, firstSeconds: 0.01, gapSeconds: 0.01...0.01, walkGapSeconds: 0.01, shuffled: true)
    let first = await playThrough(anywhere, count: places.count)
    let second = await playThrough(anywhere, count: places.count)
    func key(_ c: StrollContent.Coordinate) -> String { "\(c.latitude),\(c.longitude)" }
    check(Set(first.map(key)) == Set(places.map(key)) && first.count == places.count,
          "Stroll from anywhere plays every place in the neighbourhood once")
    check(first.map(key) != places.map(key) || second.map(key) != places.map(key),
          "Stroll from anywhere shuffles the neighbourhood's places")
    let walkStops = Array(places.prefix(3))
    anywhere.follow(walkStops)
    let onWalk = await playThrough(anywhere, count: 3)
    check(onWalk.map(key) == walkStops.map(key), "a set walk's stops stay in order")
}

/// The Journal groups its cards by day (date titles), newest day first.
@MainActor
func checkJournalDays(_ content: StrollContent) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("journal-days-\(UUID().uuidString).json")
    let journal = JournalStore(url: url)
    let today = Date(), yesterday = Date().addingTimeInterval(-86_400)
    let a = content.pois[0].id, b = content.pois[1].id, c = content.pois[2].id
    journal.add(poiID: a, outcome: .found, at: yesterday)
    journal.add(poiID: b, outcome: .found, at: today)
    journal.add(poiID: c, outcome: .skipped, at: today.addingTimeInterval(1))
    let days = journal.days()
    check(days.count == 2, "the Journal groups cards into one section per day")
    check(days.first?.items.count == 2 && days.last?.items.count == 1, "today's two cards, then yesterday's one")
    check(days.first.map { Calendar.current.isDateInToday($0.start) } == true, "the newest day comes first")
    try? FileManager.default.removeItem(at: url)
}
