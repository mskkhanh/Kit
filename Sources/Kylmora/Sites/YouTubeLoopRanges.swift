import Foundation

/// Kit's saved loop segments, keyed by YouTube video ID.
@MainActor
final class YouTubeLoopRanges {
    struct Segment: Equatable {
        let start: Double
        /// Nil follows the video's full duration.
        let end: Double?

        init?(start: Double, end: Double?) {
            guard start.isFinite, start >= 0,
                  end.map({ $0.isFinite && $0 > start }) ?? true else { return nil }
            self.start = start
            self.end = end
        }

        var payload: [String: Double] {
            var values = ["start": start]
            values["end"] = end
            return values
        }
    }

    private static let key = "youtubeLoopRanges"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func segment(for videoID: String) -> Segment? {
        guard let values = defaults.dictionary(forKey: Self.key)?[videoID] as? [String: Double],
              let start = values["start"] else { return nil }
        return Segment(start: start, end: values["end"])
    }

    func set(_ segment: Segment?, for videoID: String) {
        var ranges = defaults.dictionary(forKey: Self.key) ?? [:]
        ranges[videoID] = segment?.payload
        defaults.set(ranges, forKey: Self.key)
    }
}
