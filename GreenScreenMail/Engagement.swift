import Foundation

/// Decides the App Store rating request.
///
/// Rules (keep them; they protect the ratings):
/// - Only "good moments" count: a real message sent, or a to-do checked off.
/// - Rating: needs 3+ different days of use and 3+ good moments, nothing failed this
///   session, and not within 90 days of our last request. Apple still decides whether the
///   pop-up shows (max 3 a year, never in TestFlight).
/// Local counters only — never mail data, never sent anywhere.
@MainActor
final class Engagement: ObservableObject {
    static let shared = Engagement()

    @Published var reviewRequestPending = false

    static let appStoreID = "6839826946"
    static let writeReviewURL = URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review")!

    private static let reviewGap: TimeInterval = 90 * 86_400
    private let d: UserDefaults
    private var sessionHadError = false

    private enum K {
        static let days = "eng.daysUsed", lastDay = "eng.lastDay", moments = "eng.goodMoments"
        static let lastReview = "eng.lastReviewRequest"
    }

    init(defaults: UserDefaults = .standard) { d = defaults }

    var daysUsed: Int { d.integer(forKey: K.days) }
    var goodMoments: Int { d.integer(forKey: K.moments) }

    func recordUse(now: Date = Date()) {
        let day = Self.dayKey(now)
        if d.string(forKey: K.lastDay) != day { d.set(day, forKey: K.lastDay); d.set(daysUsed + 1, forKey: K.days) }
    }

    func recordError() { sessionHadError = true }

    @discardableResult
    func recordGoodMoment(_ kind: String, now: Date = Date()) -> Bool {
        d.set(goodMoments + 1, forKey: K.moments)
        guard shouldRequestReview(now: now) else { return false }
        d.set(now, forKey: K.lastReview)
        reviewRequestPending = true
        return true
    }

    func shouldRequestReview(now: Date = Date()) -> Bool {
        guard !sessionHadError, daysUsed >= 3, goodMoments >= 3 else { return false }
        if let last = d.object(forKey: K.lastReview) as? Date, now.timeIntervalSince(last) < Self.reviewGap { return false }
        return true
    }

    nonisolated static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    func resetForTesting(now: Date = Date()) {
        guard Self.isTestBuild else { return }
        for k in [K.lastReview, K.lastDay] { d.removeObject(forKey: k) }
        d.set(3, forKey: K.days); d.set(Self.dayKey(now), forKey: K.lastDay); d.set(3, forKey: K.moments)
        sessionHadError = false
    }

    static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year!)-\(c.month!)-\(c.day!)"
    }
}
