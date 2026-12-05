import Foundation

/// Finds the point of interest a location is in range of. Used for the demo walk now and
/// for live location later.
enum POIDetector {
    /// The closest point of interest within its trigger radius, skipping `excluded` ids.
    static func poi(near location: StrollContent.Coordinate, in pois: [StrollContent.POI], excluding excluded: Set<String>) -> StrollContent.POI? {
        pois.filter { !excluded.contains($0.id) }
            .map { (poi: $0, meters: distance(location, $0.coordinate)) }
            .filter { $0.meters <= $0.poi.triggerRadiusMeters }
            .min { $0.meters < $1.meters }?
            .poi
    }

    /// Great-circle distance in meters.
    static func distance(_ a: StrollContent.Coordinate, _ b: StrollContent.Coordinate) -> Double {
        let r = 6_371_000.0
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}

/// Stroll from anywhere (the demo walk until the beta; docs/round1-plan.md): pretends the
/// participant walks up to each point of interest in a list, wherever they really are. In the
/// app the list is a neighbourhood's places, shuffled; the checks pass their own. The first arrives
/// `firstBuzzSeconds` after Start Exploring; each next one a random `gapSeconds` after the
/// participant is free again. Pausing pauses the countdown. On a set walk it visits the walk's
/// stops instead (`follow`), each one exactly `walkGapSeconds` after Continue walk.
@MainActor
final class DemoWalk: LocationSource {
    var onLocation: (@MainActor (StrollContent.Coordinate) -> Void)?
    /// Its own countdown spaces the places, so no quiet gap is added after each stop.
    var spacesArrivals: Bool { true }

    /// Its own list, for exploring freely.
    private let ownStops: [StrollContent.Coordinate]
    private var stops: [StrollContent.Coordinate]
    private let firstSeconds: Double
    private let gapSeconds: ClosedRange<Double>
    private let walkGapSeconds: Double
    private var onWalk = false
    private var next = 0
    private var countdown: Task<Void, Never>?
    private var remaining: Double?
    private var paused = false

    /// Its own list plays in a new random order each time exploring starts (a set walk's stops
    /// always stay in order).
    private let shuffled: Bool

    init(stops: [StrollContent.Coordinate], firstSeconds: Double, gapSeconds: ClosedRange<Double>, walkGapSeconds: Double = 30,
         shuffled: Bool = false) {
        self.shuffled = shuffled
        self.ownStops = stops
        self.stops = stops
        self.firstSeconds = firstSeconds
        self.gapSeconds = gapSeconds
        self.walkGapSeconds = walkGapSeconds
    }

    /// Stroll from anywhere: every place in the neighbourhood `areaID`, in a new random order each
    /// time exploring starts. The timing comes from the content's demo settings.
    convenience init(content: StrollContent, areaID: String) {
        let demo = content.demoWalk
        let area = content.areas.first { $0.id == areaID } ?? content.areas.first
        let places = area.map { content.pois(in: $0) } ?? content.pois
        self.init(stops: places.map(\.coordinate),
                  firstSeconds: demo.firstBuzzSeconds,
                  gapSeconds: demo.gapSeconds.min...demo.gapSeconds.max,
                  walkGapSeconds: demo.walkGapSeconds,
                  shuffled: true)
    }

    var isFinished: Bool { next >= stops.count && countdown == nil }
    var secondsUntilNext: Double? { remaining }

    func start() {
        stop()
        next = 0
        if shuffled, !onWalk { stops = ownStops.shuffled() }
    }

    func stop() {
        countdown?.cancel()
        countdown = nil
        remaining = nil
        paused = false
    }

    func follow(_ stops: [StrollContent.Coordinate]?) {
        self.stops = stops ?? ownStops
        onWalk = stops != nil
    }

    /// A place is open (it came up early from Settings, or the countdown just ran out):
    /// no countdown while it's open. The session calls participantIsFree() afterwards, which
    /// starts a fresh gap.
    func placeOpened() {
        countdown?.cancel()
        countdown = nil
        remaining = nil
    }

    func pause() { paused = true }

    func resume() { paused = false }

    func participantIsFree() {
        guard countdown == nil, next < stops.count else { return }   // already counting down, or done
        remaining = next == 0 ? firstSeconds : onWalk ? walkGapSeconds : Double.random(in: gapSeconds)
        countdown = Task { @MainActor [weak self] in
            await self?.countDown()
        }
    }

    private func countDown() async {
        var last = Date()
        while let left = remaining, left > 0 {
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }   // stopped
            let now = Date()
            if !paused { remaining = left - now.timeIntervalSince(last) }
            last = now
        }
        guard !Task.isCancelled else { return }
        let stop = stops[next]
        next += 1
        remaining = nil
        countdown = nil
        onLocation?(stop)
    }
}
