import ActivityKit
import Foundation

struct Countdown: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var end: Date
        var paused: Int?
        var resting: Bool
        var start: Date?
        var duration: TimeInterval?
        var breakMinutes: Int?
        var nextTask: String?
        var remainingFocus: Int?
        var leadIn: TimeInterval?
        var countUp: Bool?
        var hideTime: Bool?
    }
    var session: String
}
