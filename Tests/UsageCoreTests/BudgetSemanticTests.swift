import XCTest
@testable import UsageCore

/// The shared semantic fixtures of `quotapilot.budget/1` (QP-A-16): the status cache and the macOS panel (through `BudgetReport.checkedBlock`) and the
/// tray parser (`BudgetTests.cs`, `BudgetSemanticTests`) read the same `Tests/Fixtures/budget-semantic.json` and must accept exactly the same blocks.
final class BudgetSemanticTests: XCTestCase {
    func fixture() throws -> (now: Double, cases: [(name: String, valid: Bool, block: [String: Any])]) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/budget-semantic.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]]).map { (name: $0["name"] as! String, valid: $0["valid"] as! Bool, block: $0["block"] as! [String: Any]) }
        return (try XCTUnwrap(root["now"] as? Double), cases)
    }

    func testTheCoreAcceptsExactlyTheBlocksTheFixturesCallValid() throws {
        let (now, cases) = try fixture()
        XCTAssertGreaterThan(cases.count, 30)
        for item in cases {
            let accepted = BudgetReport.checkedBlock(item.block, now: now) != nil
            XCTAssertEqual(accepted, item.valid, item.name)
            XCTAssertEqual(BudgetReport.validStatusBlock(item.block, now: now), item.valid, item.name)
        }
    }
}
