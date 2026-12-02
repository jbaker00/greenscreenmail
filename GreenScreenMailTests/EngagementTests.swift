import XCTest
@testable import GreenScreenMail

@MainActor
final class EngagementTests: XCTestCase {
    private var defaults: UserDefaults!
    private let day: TimeInterval = 86_400
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        defaults = UserDefaults(suiteName: "EngagementTests-\(UUID())")
    }

    private func use(_ e: Engagement, days: Int) { for i in 0..<days { e.recordUse(now: t0.addingTimeInterval(Double(i) * day)) } }

    func testDaysCountOncePerCalendarDay() {
        let e = Engagement(defaults: defaults)
        e.recordUse(now: t0); e.recordUse(now: t0.addingTimeInterval(60)); e.recordUse(now: t0.addingTimeInterval(day))
        XCTAssertEqual(e.daysUsed, 2)
    }

    func testNoReviewBeforeThreeDaysAndThreeGoodMoments() {
        let e = Engagement(defaults: defaults)
        use(e, days: 2)
        let now = t0.addingTimeInterval(2 * day)
        XCTAssertFalse(e.recordGoodMoment("t", now: now))
        XCTAssertFalse(e.recordGoodMoment("t", now: now))
        XCTAssertFalse(e.recordGoodMoment("t", now: now), "only 2 days of use")
        e.recordUse(now: t0.addingTimeInterval(3 * day))
        XCTAssertTrue(e.recordGoodMoment("t", now: t0.addingTimeInterval(3 * day)))
        XCTAssertTrue(e.reviewRequestPending)
    }

    func testNoReviewAfterAnErrorThisSession() {
        let e = Engagement(defaults: defaults)
        use(e, days: 4)
        e.recordError()
        let now = t0.addingTimeInterval(4 * day)
        for _ in 0..<5 { XCTAssertFalse(e.recordGoodMoment("t", now: now)) }
    }

    func testReviewAskedAtMostEvery90Days() {
        let e = Engagement(defaults: defaults)
        use(e, days: 3)
        let now = t0.addingTimeInterval(3 * day)
        for _ in 0..<2 { e.recordGoodMoment("t", now: now) }
        XCTAssertTrue(e.recordGoodMoment("t", now: now))
        XCTAssertFalse(e.recordGoodMoment("t", now: now.addingTimeInterval(30 * day)))
        XCTAssertTrue(e.recordGoodMoment("t", now: now.addingTimeInterval(91 * day)))
    }

    func testWriteReviewURLPointsAtThisApp() {
        XCTAssertEqual(Engagement.writeReviewURL.absoluteString, "https://apps.apple.com/app/id6839826946?action=write-review")
    }

    func testTestAsksResetMakesRatingEligible() {
        let e = Engagement(defaults: defaults)
        e.resetForTesting(now: t0)
        XCTAssertTrue(e.shouldRequestReview(now: t0))
    }
}
