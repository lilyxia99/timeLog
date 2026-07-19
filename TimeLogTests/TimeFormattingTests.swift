import XCTest

final class TimeFormattingTests: XCTestCase {
    func testFmtClockUnderAnHour() {
        XCTAssertEqual(TimeFormatting.fmtClock(8_000), "0:08")
        XCTAssertEqual(TimeFormatting.fmtClock(65_000), "1:05")
    }

    func testFmtClockOverAnHour() {
        XCTAssertEqual(TimeFormatting.fmtClock(3_723_000), "1:02:03")
    }

    func testFmtClockNegativeClampsToZero() {
        XCTAssertEqual(TimeFormatting.fmtClock(-500), "0:00")
    }

    func testFmtDurHoursMinutes() {
        XCTAssertEqual(TimeFormatting.fmtDur(7_301_000), "2时1分")
    }

    func testFmtDurMinutesSeconds() {
        XCTAssertEqual(TimeFormatting.fmtDur(65_000), "1分5秒")
    }

    func testFmtDurSecondsOnly() {
        XCTAssertEqual(TimeFormatting.fmtDur(8_000), "8秒")
    }
}
