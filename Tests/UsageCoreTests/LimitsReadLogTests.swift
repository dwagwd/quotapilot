import XCTest
@testable import UsageTransport

/// The Codex limits success line is written for the first read after the start and for the first read after a failure, not on every poll.
final class LimitsReadLogTests: XCTestCase {
    func testOnlyTheFirstSuccessAndTheFirstAfterAFailureAreLogged() {
        var logged = false
        var lines = 0
        // 100 polls, with a failure before the 41st.
        for poll in 1...100 {
            let afterFailure = poll == 41
            if UsageClient.shouldLogLimitsRead(alreadyLogged: logged, afterFailure: afterFailure) { lines += 1 }
            logged = true
        }
        XCTAssertEqual(lines, 2)
    }

    func testTheRuleItself() {
        XCTAssertTrue(UsageClient.shouldLogLimitsRead(alreadyLogged: false, afterFailure: false))
        XCTAssertTrue(UsageClient.shouldLogLimitsRead(alreadyLogged: true, afterFailure: true))
        XCTAssertFalse(UsageClient.shouldLogLimitsRead(alreadyLogged: true, afterFailure: false))
    }
}
