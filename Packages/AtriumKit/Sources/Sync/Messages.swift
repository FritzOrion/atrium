import Foundation
import Persistence

// What this device and the sync service say to each other (`server/sync/README.md`), apart from the items themselves
// (`ServiceItem`, `Push`). Everything in a reply is checked as it's read, and one mistake refuses the whole reply.

/// A request to `/v1/sync`.
struct SyncRequest: Encodable {
    let epoch: String
    let mark: String
    let question: Question

    enum Question {
        case push(Push.Changes)
        case page(since: Int, limit: Int)
    }

    private enum CodingKeys: CodingKey {
        case epoch, mark, since, limit
    }

    func encode(to encoder: any Encoder) throws {
        var request = encoder.container(keyedBy: CodingKeys.self)
        try request.encode(epoch, forKey: .epoch)
        try request.encode(mark, forKey: .mark)
        switch question {
        case .push(let changes):
            try changes.encode(to: encoder)
        case .page(let since, let limit):
            try request.encode(since, forKey: .since)
            try request.encode(limit, forKey: .limit)
        }
    }
}

/// A reply from `/v1/sync`. `Answer` is what this device asked for: a `PushAnswer` or a `Page`.
struct SyncReply<Answer: Decodable>: Decodable {
    /// The service's clock.
    let now: Date
    let status: Status

    enum Status {
        case ok(Answer)
        /// The service hasn't met this device, or its database went back in time.
        case startAgain(epoch: String)
        /// A change in the push is dated too far ahead of `now`.
        case ahead
    }

    private enum CodingKeys: CodingKey {
        case status, epoch, now
    }

    init(from decoder: any Decoder) throws {
        let reply = try decoder.container(keyedBy: CodingKeys.self)
        now = Date(timeIntervalSince1970: Double(try reply.decode(Int.self, forKey: .now)) / 1000)
        switch try reply.decode(String.self, forKey: .status) {
        case "ok": status = .ok(try Answer(from: decoder))
        case "startAgain":
            // The service refuses every request with a wrong epoch or mark, so a bad one must never be saved.
            let epoch = try reply.decode(String.self, forKey: .epoch)
            guard epoch.wholeMatch(of: /[0-9a-f]{32}/) != nil else { throw DecodingError.brokenRule(in: decoder) }
            status = .startAgain(epoch: epoch)
        case "ahead": status = .ahead
        default: throw DecodingError.brokenRule(in: decoder)
        }
    }
}

/// The answer to a push: the items that the service decided differently, whole.
struct PushAnswer: Decodable {
    let mark: String
    let items: [ServiceItem]

    private enum CodingKeys: CodingKey {
        case mark, items
    }

    init(from decoder: any Decoder) throws {
        let answer = try decoder.container(keyedBy: CodingKeys.self)
        mark = try answer.decode(String.self, forKey: .mark)
        guard mark.wholeMatch(of: /([0-9]{1,15}:[0-9a-f]{32})?/) != nil else {
            throw DecodingError.brokenRule(in: decoder)
        }
        items = try answer.decode([ServiceItem].self, forKey: .items)
    }
}

/// Changes that the service holds, in the order they were made.
struct Page: Decodable {
    let answer: PushAnswer
    /// Where the next page starts.
    let cursor: Int
    let more: Bool

    private enum CodingKeys: CodingKey {
        case cursor, more
    }

    init(from decoder: any Decoder) throws {
        let page = try decoder.container(keyedBy: CodingKeys.self)
        answer = try PushAnswer(from: decoder)
        cursor = try page.decode(Int.self, forKey: .cursor)
        more = try page.decode(Bool.self, forKey: .more)
    }
}
