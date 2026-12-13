import ActivityKit
import Foundation

struct Countdown: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var end: Date
        var paused: Int?
        var resting: Bool
    }
    var session: String
}
