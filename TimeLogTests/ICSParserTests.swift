import XCTest

final class ICSParserTests: XCTestCase {
    private var utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    // MARK: - Line unfolding

    func testUnfoldJoinsContinuationLines() {
        let text = "SUMMARY:very long\n  tail\nUID:abc"
        XCTAssertEqual(ICSParser.unfold(text), ["SUMMARY:very long tail", "UID:abc"])
    }

    func testUnfoldHandlesCRLF() {
        XCTAssertEqual(ICSParser.unfold("A:1\r\nB:2"), ["A:1", "B:2"])
    }

    // MARK: - Property splitting

    func testSplitPropertyReadsParameters() {
        let parsed = ICSParser.splitProperty("DTSTART;TZID=Asia/Shanghai:20260715T090000")
        XCTAssertEqual(parsed?.name, "DTSTART")
        XCTAssertEqual(parsed?.params["TZID"], "Asia/Shanghai")
        XCTAssertEqual(parsed?.value, "20260715T090000")
    }

    func testSplitPropertyKeepsColonsInsideValue() {
        let parsed = ICSParser.splitProperty("URL:https://example.com/a")
        XCTAssertEqual(parsed?.value, "https://example.com/a")
    }

    // MARK: - Text unescaping

    func testUnescapeHandlesCommaSemicolonNewlineAndBackslash() {
        XCTAssertEqual(ICSParser.unescapeText(#"a\,b\;c\nd\\e"#), "a,b;c\nd\\e")
    }

    // MARK: - Dates

    func testParsesUTCDateTime() {
        let result = ICSParser.parseDate("20260715T090000Z", params: [:], calendar: utcCalendar)
        XCTAssertEqual(result?.isAllDay, false)
        let parts = utcCalendar.dateComponents([.year, .month, .day, .hour], from: result!.date)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 7)
        XCTAssertEqual(parts.day, 15)
        XCTAssertEqual(parts.hour, 9)
    }

    func testParsesDateOnlyAsAllDay() {
        let result = ICSParser.parseDate("20260715", params: ["VALUE": "DATE"], calendar: utcCalendar)
        XCTAssertEqual(result?.isAllDay, true)
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: result!.date)
        XCTAssertEqual(parts.day, 15)
    }

    func testEightDigitValueIsTreatedAsAllDayEvenWithoutTheParam() {
        XCTAssertEqual(ICSParser.parseDate("20260715", params: [:], calendar: utcCalendar)?.isAllDay, true)
    }

    func testRejectsGarbage() {
        XCTAssertNil(ICSParser.parseDate("not-a-date", params: [:], calendar: utcCalendar))
    }

    // MARK: - Whole documents

    private let sample = """
    BEGIN:VCALENDAR
    VERSION:2.0
    BEGIN:VEVENT
    UID:evt-1@example.com
    SUMMARY:团队会议
    DTSTART:20260715T090000Z
    DTEND:20260715T100000Z
    END:VEVENT
    BEGIN:VEVENT
    UID:evt-2@example.com
    SUMMARY:全天活动
    DTSTART;VALUE=DATE:20260716
    END:VEVENT
    END:VCALENDAR
    """

    func testParsesEveryEvent() {
        let events = ICSParser.parse(sample, calendar: utcCalendar)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].uid, "evt-1@example.com")
        XCTAssertEqual(events[0].summary, "团队会议")
        XCTAssertNotNil(events[0].end)
        XCTAssertFalse(events[0].isAllDay)
        XCTAssertTrue(events[1].isAllDay)
        XCTAssertNil(events[1].end)
    }

    func testIgnoresNonEventBlocks() {
        let text = """
        BEGIN:VCALENDAR
        BEGIN:VTIMEZONE
        UID:should-not-appear
        DTSTART:20260101T000000Z
        END:VTIMEZONE
        BEGIN:VEVENT
        UID:real
        SUMMARY:真的事件
        DTSTART:20260715T090000Z
        END:VEVENT
        END:VCALENDAR
        """
        let events = ICSParser.parse(text, calendar: utcCalendar)
        XCTAssertEqual(events.map(\.uid), ["real"])
    }

    func testEventWithoutStartIsSkipped() {
        let text = """
        BEGIN:VEVENT
        UID:no-start
        SUMMARY:缺少开始时间
        END:VEVENT
        """
        XCTAssertTrue(ICSParser.parse(text, calendar: utcCalendar).isEmpty)
    }

    func testEmptyInputYieldsNoEvents() {
        XCTAssertTrue(ICSParser.parse("", calendar: utcCalendar).isEmpty)
    }

    func testFoldedSummaryIsReassembled() {
        let text = """
        BEGIN:VEVENT
        UID:folded
        SUMMARY:这是一个很长的标
         题需要折行
        DTSTART:20260715T090000Z
        END:VEVENT
        """
        XCTAssertEqual(ICSParser.parse(text, calendar: utcCalendar).first?.summary, "这是一个很长的标题需要折行")
    }
}

final class ICSParserDetailTests: XCTestCase {
    private let feed = """
    BEGIN:VCALENDAR
    BEGIN:VEVENT
    UID:detail-1
    SUMMARY:面试
    DTSTART:20260811T090000Z
    DTEND:20260811T100000Z
    LOCATION:北京市朝阳区\\, 建国路 1 号
    DESCRIPTION:第一行\\n第二行
    URL:https://example.com/meet
    END:VEVENT
    END:VCALENDAR
    """

    func testParsesLocationDescriptionAndURL() {
        let event = ICSParser.parse(feed).first
        XCTAssertEqual(event?.location, "北京市朝阳区, 建国路 1 号")
        XCTAssertEqual(event?.notes, "第一行\n第二行")
        XCTAssertEqual(event?.url, "https://example.com/meet")
    }

    func testDetailFieldsDefaultToEmptyWhenAbsent() {
        let minimal = """
        BEGIN:VEVENT
        UID:bare
        SUMMARY:无详情
        DTSTART:20260811T090000Z
        END:VEVENT
        """
        let event = ICSParser.parse(minimal).first
        XCTAssertEqual(event?.location, "")
        XCTAssertEqual(event?.notes, "")
        XCTAssertEqual(event?.url, "")
    }
}

/// Notion database calendars: a Date property with no time exports as an
/// all-day VEVENT whose DTEND is the *next* day (exclusive).
final class NotionCalendarFeedTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private let feed = """
    BEGIN:VCALENDAR
    VERSION:2.0
    PRODID:-//Notion Labs, Inc//Notion Calendar//EN
    CALSCALE:GREGORIAN
    METHOD:PUBLISH
    X-WR-CALNAME:我的数据库
    BEGIN:VEVENT
    DTSTAMP:20260814T000000Z
    UID:8f0e1c2a-notion@notion.so
    DTSTART;VALUE=DATE:20260815
    DTEND;VALUE=DATE:20260816
    SUMMARY:写周报
    URL:https://www.notion.so/8f0e1c2a
    END:VEVENT
    END:VCALENDAR
    """

    func testAnAllDayNotionEventIsParsed() {
        let events = ICSParser.parse(feed, calendar: calendar)

        XCTAssertEqual(events.count, 1, "Notion 的全天事件应该被解析出来")
        XCTAssertEqual(events.first?.summary, "写周报")
        XCTAssertEqual(events.first?.isAllDay, true)
    }

    func testAnAllDayEventSpansTheWholeDay() {
        guard let event = ICSParser.parse(feed, calendar: calendar).first else {
            return XCTFail("no event")
        }

        let span = CalendarSubscriptionService.minutes(for: event, calendar: calendar)

        XCTAssertEqual(span.startMin, 0)
        XCTAssertEqual(span.endMin, 1440)
    }

    func testTheEventLandsOnItsStartDayNotTheExclusiveEnd() {
        guard let event = ICSParser.parse(feed, calendar: calendar).first else {
            return XCTFail("no event")
        }

        XCTAssertEqual(
            calendar.dateComponents([.year, .month, .day], from: event.start),
            DateComponents(year: 2026, month: 8, day: 15)
        )
    }
}

/// A Notion Date property with start *and* end times exports as a normal timed
/// VEVENT — usually with a TZID, and often with the summary folded across
/// lines and escaped.
final class NotionTimedFeedTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private let feed = """
    BEGIN:VCALENDAR
    VERSION:2.0
    PRODID:-//Notion Labs, Inc//Notion Calendar//EN
    CALSCALE:GREGORIAN
    METHOD:PUBLISH
    BEGIN:VTIMEZONE
    TZID:Asia/Shanghai
    BEGIN:STANDARD
    DTSTART:19700101T000000
    TZOFFSETFROM:+0800
    TZOFFSETTO:+0800
    TZNAME:CST
    END:STANDARD
    END:VTIMEZONE
    BEGIN:VEVENT
    DTSTAMP:20260814T000000Z
    UID:timed-notion@notion.so
    DTSTART;TZID=Asia/Shanghai:20260815T093000
    DTEND;TZID=Asia/Shanghai:20260815T104500
    SUMMARY:开会\\, 讨论下一步
    END:VEVENT
    END:VCALENDAR
    """

    func testATimedNotionEventIsParsed() {
        let events = ICSParser.parse(feed, calendar: calendar)

        XCTAssertEqual(events.count, 1, "VTIMEZONE 块不应该被当成事件，也不该吞掉真正的事件")
        XCTAssertEqual(events.first?.isAllDay, false)
        XCTAssertEqual(events.first?.summary, "开会, 讨论下一步")
    }

    func testTheTZIDIsHonoured() {
        guard let event = ICSParser.parse(feed, calendar: calendar).first else {
            return XCTFail("no event")
        }
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        XCTAssertEqual(shanghai.component(.hour, from: event.start), 9)
        XCTAssertEqual(shanghai.component(.minute, from: event.start), 30)
    }

    func testTheSpanBecomesMinutesOfItsOwnDay() {
        guard let event = ICSParser.parse(feed, calendar: calendar).first else {
            return XCTFail("no event")
        }
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        let span = CalendarSubscriptionService.minutes(for: event, calendar: shanghai)

        XCTAssertEqual(span.startMin, 9 * 60 + 30)
        XCTAssertEqual(span.endMin, 10 * 60 + 45)
    }
}

/// Notion's API sends datetimes with milliseconds; a default
/// `ISO8601DateFormatter` rejects those, and the row was dropped entirely.
final class NotionAPIDateTests: XCTestCase {
    func testADateTimeWithMillisecondsAndOffsetIsParsed() {
        let date = NotionCalendarService.parseISODate("2026-08-15T09:30:00.000+08:00")

        XCTAssertNotNil(date, "带毫秒的时间必须能解析，否则整条任务会被跳过")
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        XCTAssertEqual(shanghai.component(.hour, from: date!), 9)
        XCTAssertEqual(shanghai.component(.minute, from: date!), 30)
    }

    func testADateTimeWithoutMillisecondsStillWorks() {
        XCTAssertNotNil(NotionCalendarService.parseISODate("2026-08-15T09:30:00+08:00"))
        XCTAssertNotNil(NotionCalendarService.parseISODate("2026-08-15T01:30:00Z"))
    }

    func testADateOnlyValueStillWorks() {
        XCTAssertNotNil(NotionCalendarService.parseISODate("2026-08-15"))
    }

    func testNonsenseIsRejected() {
        XCTAssertNil(NotionCalendarService.parseISODate("不是日期"))
    }
}
