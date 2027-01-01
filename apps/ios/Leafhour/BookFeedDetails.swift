import LeafhourCore

/// Only the current reader owns this visit. Agent scenes stay in memory,
/// never in defaults or shared between editions and accounts.
final class BookFeedVisit {
    var expanded: Set<String> = []
    var interacting: Set<String> = []
    var choices: [String: Int] = [:]
    var plays: [String: BookFeedPlay] = [:]
    var landing: BookFeedLanding?
}

struct BookFeedLanding {
    let cardID: String
    let source: BookFeedSource
    let listen: Bool
}
