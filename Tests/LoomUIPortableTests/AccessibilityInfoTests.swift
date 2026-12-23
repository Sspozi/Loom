import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class AccessibilityInfoTests: XCTestCase {
    private func host(_ view: String) throws -> AccessibilityHostStub {
        try AccessibilityHostStub("VStack { \(view).id(\"view\") }")
    }

    private func role(_ view: String, trust: LoomTrust = .app) throws -> LoomAccessibilityRole? {
        let host = try host(view)
        host.trust = trust
        return host.accessibilityRole(for: try host.element())
    }

    private func info(_ view: String, shown: LoomShownControl? = nil, prefix: String = "") throws -> LoomAccessibilityInfo {
        let host = try host(view)
        host.shown = shown
        return host.accessibilityInfo(for: try host.element(), prefix: prefix)
    }

    private func assert(_ view: String, _ role: LoomAccessibilityRole, _ label: String, _ value: LoomAccessibilityValue?, shown: LoomShownControl? = nil,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try info(view, shown: shown), LoomAccessibilityInfo(role: role, label: label, value: value, enabled: true), file: file, line: line)
    }

    func testRolesHaveTheirNamesInTheDocument() {
        let roles: [(LoomAccessibilityRole, [String])] = [
            (.button, ["button", "buttonWithChildren"]), (.checkBox, ["checkBox", "checkbox", "switch"]), (.radioButton, ["radioButton", "radio"]),
            (.staticText, ["staticText", "staticTextValue", "text", "sensitive"]), (.link, ["link"]), (.image, ["image"]), (.slider, ["slider"]),
            (.levelIndicator, ["levelIndicator"]), (.progressIndicator, ["progressIndicator"]), (.group, ["group", "groupWithChildren"]),
            (.row, ["row"]), (.menuItem, ["menuItem"]), (.tabGroup, ["tabGroup"]),
        ]
        for (role, names) in roles {
            for name in names { XCTAssertEqual(LoomAccessibilityRole(named: name), role, name) }
            XCTAssertEqual(role.holdsState, role == .checkBox || role == .radioButton)
        }
        for name in ["", "none", "Button", "textField"] { XCTAssertNil(LoomAccessibilityRole(named: name), name) }
        XCTAssertEqual(["button", "buttonWithChildren", "group", "groupWithChildren", ""].map(LoomAccessibilityRole.exposesChildren), [false, true, false, true, false])
    }

    func testEveryControlHasItsRole() throws {
        let views: [(String, LoomAccessibilityRole?)] = [
            ("Text(\"Hi\")", .staticText), ("Button(\"Go\") { }", .button), ("Toggle($on)", .checkBox), ("Slider(value: $v)", .slider),
            ("StepSlider(value: pick, steps: [\"S\", \"M\"])", .slider), ("Progress(0.5)", .progressIndicator),
            ("Image(\"cat\")", nil), ("Image(\"cat\").accessibilityLabel(\"Cat\")", .image), ("Image(\"box\").checkmark(\"check\")", .checkBox),
            ("TextField(\"Name\", text: $name)", .textField), ("SearchField(\"Name\", text: $name)", .textField), ("TokenField(\"Name\", text: $name, tokens: [])", .textField),
            ("Segments(titles: [\"A\", \"B\"], selected: 0)", .radioGroup), ("Chart(type: .line, series: [])", .image),
            ("ChartPreview(type: .line, series: [])", .slider), ("ChartLegend(series: [])", .group),
            ("Rect()", nil), ("Rect().onTap { }", .button), ("Rect().accessibilityLabel(\"Dot\")", .group),
            ("Text(\"Hi\").accessibility(role: \"row\")", .row), ("Button(\"Go\") { }.accessibility(role: \"none\")", nil),
        ]
        for (view, role) in views { XCTAssertEqual(try self.role(view), role, view) }
    }

    func testATextIsReadByTheControlAroundIt() throws {
        for (parent, role) in [("Button { %@ }", nil), ("HStack { %@ }.onTap { }", nil), ("HStack { %@ }", LoomAccessibilityRole.staticText), ("HStack { VStack { %@ } }.onTap { }", .staticText)] {
            let host = try AccessibilityHostStub(parent.replacingOccurrences(of: "%@", with: "Text(\"Go\").id(\"view\")"))
            XCTAssertEqual(host.accessibilityRole(for: try host.element()), role, parent)
            host.textActions = ["view"]
            XCTAssertEqual(host.accessibilityRole(for: try host.element()), .group, parent)
        }
    }

    func testPressActionsAreOfferedOnlyInTrustedDocuments() throws {
        for view in ["Text(\"Go\")", "Rect()"] {
            let pressable = view + ".onAccessibilityPress { on = false }"
            XCTAssertEqual(try role(pressable), .button)
            XCTAssertEqual(try role(pressable, trust: .user), try role(view))
        }
    }

    func testLinksDecideTheRoleOfAText() throws {
        let texts: [(String, LoomAccessibilityRole, String?)] = [
            ("[Terms](terms)", .link, "terms"), (" [Terms](terms) ", .link, "terms"), ("Read [Terms](terms)", .group, nil),
            ("[A](a)[B](b)", .group, nil), ("[Terms](terms) [ ](space)", .group, nil), ("**Done**", .staticText, nil),
        ]
        for (text, role, target) in texts {
            let host = try host("Text(\"\(text)\").markdown()"), view = try host.element()
            XCTAssertEqual(host.accessibilityRole(for: view), role, text)
            XCTAssertEqual(host.singleLink(view), target, text)
        }
        let tappable = try host("Text(\"[Terms](terms)\").markdown().onTap { }")
        XCTAssertEqual(tappable.accessibilityRole(for: try tappable.element()), .group)
        XCTAssertNil(tappable.singleLink(try tappable.element()))
        let field = try host("TextField(\"Name\", text: $name).markdown()")
        field.change("name", .string("[Terms](terms)"))
        XCTAssertNil(field.singleLink(try field.element()))
    }

    func testAnAdjustableViewIsASliderUnlessItIsPressed() throws {
        let adjustable = "Rect().accessibilityAdjustable(increment: { v += 0.1 }, decrement: { v -= 0.1 })"
        XCTAssertEqual(try role(adjustable), .slider)
        XCTAssertEqual(try role(adjustable + ".onTap { }"), .button)
        XCTAssertEqual(try role(adjustable + ".onAccessibilityPress { }"), .button)
        XCTAssertEqual(try role(adjustable + ".onAccessibilityPress { }", trust: .user), .slider)
        XCTAssertEqual(try role(adjustable + ".accessibility(role: \"levelIndicator\")"), .levelIndicator)
        XCTAssertNil(try role(adjustable + ".accessibility(role: \"none\")"))
    }

    func testALabelledViewIsReadUnlessItHoldsReadableViews() throws {
        func role(around content: String, native: Bool = false) throws -> LoomAccessibilityRole? {
            let host = try host("VStack { \(content) }.accessibilityLabel(\"Box\")")
            if native { host.natives = ["inside"] }
            return host.accessibilityRole(for: try host.element())
        }
        for content in ["Rect()", "Text(\"gone\").hidden()", "VStack { Text(\"skipped\") }.accessibility(\"Skipped\", role: \"none\")", "VStack { Rect() }", "ViewThatFits { Rect(); Text(\"narrow\") }", "Rect().id(\"inside\")"] {
            XCTAssertEqual(try role(around: content), .group, content)
        }
        for content in ["Text(\"Anna\")", "ScrollView { Rect() }", "TimePicker(time: [\"hours\": 9, \"minutes\": 30])", "VStack { VStack { Text(\"Deep\") } }", "VStack { Rect() }.accessibilityLabel(\"Dot\")", "Rect().onTap { }"] {
            XCTAssertNil(try role(around: content), content)
        }
        XCTAssertNil(try role(around: "Rect().id(\"inside\")", native: true))
        for (text, role) in [("Text(\"Go\")", LoomAccessibilityRole.group), ("Text(\"Go\").accessibilityLabel(\"Start\")", nil)] {
            let row = try AccessibilityHostStub("HStack { Group { \(text) }.accessibilityLabel(\"Box\").id(\"view\") }.onTap { }")
            XCTAssertEqual(row.accessibilityRole(for: try row.element()), role, text)
        }
    }

    func testTheValueOfATextFollowsItsRole() throws {
        try assert("Text(\" Hello \")", .staticText, "Hello", .text("Hello"))
        try assert("Text(\"5\").accessibility(\"Five\")", .staticText, "Five", .text("Five"))
        try assert("Text(\"5\").accessibility(\"Unread\", value: \"5 messages\")", .staticText, "Unread", .text("5 messages"))
        try assert("Text(\"Go\").accessibility(role: \"button\")", .button, "Go", nil)
        try assert("Text(\"Agree\").accessibility(role: \"checkBox\", value: true)", .checkBox, "Agree", .state(true))
        try assert("Text(\"Agree\").accessibility(role: \"radio\", value: 0)", .radioButton, "Agree", .state(false))
        try assert("Text(\"12\").accessibility(\"Count\", role: \"staticTextValue\")", .staticText, "Count", .text("12"))
        try assert("Text(\"12\").accessibility(role: \"staticTextValue\", value: \"twelve\")", .staticText, "", .text("twelve"))
        try assert("Text(\"**Read** [A](a) or [B](b)\").markdown()", .group, "Read A or B", nil)
        try assert("Text(\"[Terms](terms)\").markdown()", .link, "Terms", nil)
        try assert("Text(\"Go\").accessibility(role: \"none\")", .group, "Go", nil)
    }

    func testSecretTextIsReadOnlyByAScreenReader() throws {
        let host = try host("Text(\"\").secretText(\"code\")"), view = try host.element()
        host.secrets = ["code": " 1234 "]
        XCTAssertEqual(host.label(for: view), "")
        host.readsSensitive = true
        XCTAssertEqual(host.label(for: view), "1234")
        host.secrets = [:]
        XCTAssertEqual(host.label(for: view), "")
    }

    func testControlsReadTheirState() throws {
        try assert("Toggle(\"Wi-Fi\", isOn: $on)", .checkBox, "Wi-Fi", .state(true))
        try assert("Toggle(\"Wi-Fi\", isOn: $on).accessibilityLabel(\"Wireless\")", .checkBox, "Wireless", .state(true))
        try assert("Toggle(value: false)", .checkBox, "", .state(false))
        try assert("Image(\"box\").checkmark(\"check\").selected(true).accessibilityLabel(\"Agree\")", .checkBox, "Agree", .state(true))
        try assert("Image(\"box\").checkmark(\"check\").selected(false).accessibility(role: \"radioButton\")", .radioButton, "", .state(false))
        try assert("Image(\"box\").checkmark(\"check\").accessibility(role: \"none\")", .checkBox, "", .state(false))
        try assert("Slider(value: $v).accessibilityLabel(\"Volume\")", .slider, "Volume", .number(0.5))
        try assert("Slider(value: $v).accessibility(\"Volume\", value: \"half\")", .slider, "Volume", .text("half"))
        try assert("Progress(0.25).accessibilityLabel(\"Upload\")", .progressIndicator, "Upload", .number(0.25))
    }

    func testAStepSliderReadsTheStepItShows() throws {
        let slider = "StepSlider(value: pick, steps: [[\"title\": \"1h\", \"label\": \"1 hour\"], [\"title\": \"1d\", \"label\": \"1 day\"], [\"title\": \"1w\", \"label\": \"1 week\"]])"
        let range = "1 hour \u{2013} 1 week"
        try assert(slider, .slider, range, .text("1 day"))
        try assert(slider, .slider, range, .text("1 week"), shown: .step(2))
        try assert(slider, .slider, range, nil, shown: .step(3))
        try assert(slider + ".accessibility(\"Mute\", value: \"never\")", .slider, "Mute", .text("never"))
        try assert("StepSlider(value: pick, steps: [])", .slider, "", nil)
    }

    func testFieldsReadTheirTextAndArePlacedByTheirPlaceholder() throws {
        for field in ["TextField(\"Name\", text: $name)", "SearchField(\"Name\", text: $name)", "TokenField(\"Name\", text: $name, tokens: [])"] {
            try assert(field, .textField, "Name", .text("Ann"))
            try assert(field + ".accessibilityLabel(\"First name\")", .textField, "First name", .text("Ann"))
        }
        try assert("TextField(\"Password\", text: $name).secure()", .textField, "Password", nil)
        let tokens = "tokens: [[\"id\": 1, \"title\": \"Bob\"], [\"id\": 2, \"title\": \"Eve\"]]"
        try assert("TokenField(\"To\", text: $name, \(tokens))", .textField, "To", .text("Bob, Eve, Ann"))
        try assert("TokenField(\"To\", text: $chosen, \(tokens))", .textField, "To", .text("Bob, Eve"))
    }

    func testSegmentsReadTheSelectedTitle() throws {
        for (selected, value) in [(1, LoomAccessibilityValue.text("B")), (0, .text("A")), (2, nil), (-1, nil)] {
            try assert("Segments(titles: [\"A\", \"B\"], selected: \(selected)).accessibilityLabel(\"Tabs\")", .radioGroup, "Tabs", value)
        }
    }

    func testChartsReadWhatTheyShow() throws {
        let series = "series: [[\"id\": \"a\", \"name\": \"Joined\", \"values\": [1, 2]], [\"id\": \"b\", \"name\": \"Left\", \"values\": [2, 1]]]"
        try assert("Chart(type: .bars, \(series), title: \"Members\")", .image, "Members", .text("bars"))
        try assert("Chart(type: .percent, \(series))", .image, "Chart", .text("pie, 2 series"), shown: .chart(.pie, seriesCount: 2))
        try assert("Chart(type: .line, \(series)).accessibilityLabel(\"Growth\")", .image, "Growth", .text("line"))
        try assert("ChartPreview(type: .line, \(series), range: [0.25, 0.75])", .slider, "Chart range", .text("25%–75%"))
        try assert("ChartPreview(type: .line, \(series), range: [0.25, 0.75])", .slider, "Chart range", .text("0%–50%"), shown: .chartPreview(0...0.5, zoomed: false))
        try assert("ChartLegend(\(series))", .group, "Chart series", .text("Joined, Left"))
        try assert("ChartLegend(\(series)).accessibilityLabel(\"Lines\")", .group, "Lines", .text("Left"),
                   shown: .chartLegend(["Joined", "Left"].map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }, visible: [false, true]))
    }

    func testARowReadsItsContent() throws {
        try assert("HStack { Text(\"Language\"); Text(\"English\"); Text(\"Default ›\") }.onTap { }", .button, "Language", .text("English, Default"))
        try assert("HStack { Text(\"Language ›\") }.onTap { }", .button, "Language", nil)
        try assert("HStack { Text(\"Language\"); Text(\"English\") }.onTap { }.accessibilityLabel(\"App language\")", .button, "App language", nil)
        try assert("HStack { Text(\"Language\"); Text(\"English\") }.onTap { }.accessibilityValue(\"German ›\")", .button, "Language", .text("German"))
        try assert("HStack { Text(\"Language\"); Text(\"English\") }.onTap { }.accessibilityValue(\" \")", .button, "Language", nil)
        try assert("HStack { Text(\"Code\"); Text(\"1234\").accessibility(role: \"sensitive\") }.onTap { }", .button, "Code", nil)
        try assert("HStack { Text(\"**Read**\").markdown() }.onTap { }", .button, "Read", nil)
        let host = try host("HStack { Text(\"Code\"); Text(\"1234\").accessibility(role: \"sensitive\") }.onTap { }")
        host.readsSensitive = true
        XCTAssertEqual(host.accessibilityInfo(for: try host.element(), prefix: "").value, .text("1234"))
    }

    func testARowWithASwitchHoldsItsState() throws {
        try assert("HStack { Text(\"Sound\"); Text(\"Loud\"); Toggle(value: true) }.onTap { }", .checkBox, "Sound, Loud", .state(true))
        try assert("HStack { Text(\"Sound\"); Text(\"Loud\"); Toggle(value: true) }.onTap { }.accessibilityValue(\"Quiet\")", .checkBox, "Sound, Quiet", .state(true))
        try assert("HStack { Text(\"Sound\"); Toggle(value: true) }.onTap { }.accessibilityValue(false)", .checkBox, "Sound", .state(false))
        try assert("HStack { Toggle(value: false) }.onTap { }.accessibilityValue(\"Quiet\")", .checkBox, "Quiet", .state(true))
        try assert("HStack { Text(\"Red\"); Rect().accessibility(role: \"radio\", value: true) }.onTap { }", .radioButton, "Red", .state(true))
        try assert("HStack { Text(\"Red\"); Text(\"Dark\"); Toggle(value: true) }.accessibility(role: \"row\")", .row, "Red", .text("Dark"))
        try assert("HStack { Text(\"Red\") }.accessibility(role: \"checkBox\")", .checkBox, "Red", .state(false))
    }

    func testAScrollAreaReadsHowFarItIsScrolled() throws {
        let wide = try host("ScrollView(.horizontal) { Rect().frame(width: 720, height: 50) }.frame(width: 240, height: 50)").element()
        let tall = try host("ScrollView { Rect().frame(width: 50, height: 700) }.frame(width: 100, height: 200)").element()
        let short = try host("ScrollView(.horizontal) { Rect().frame(width: 10, height: 10) }.frame(width: 20, height: 20)").element()
        wide.scrollOffset = CGPoint(x: 120, y: 7)
        tall.scrollOffset = CGPoint(x: 7, y: 250)
        short.scrollOffset.x = 4
        XCTAssertEqual([wide, tall, short].map(\.furthestScrollOffset), [480, 500, 0])
        XCTAssertEqual([wide, tall, short].map(\.scrolledFraction), [0.25, 0.5, 0])
    }

    func testAHeadingAHelpAndADisabledRowAreRead() throws {
        let row = "HStack { Text(\"Open\"); Text(\"now\").accessibilityHelp(\"Opens the file\") }.onTap { }"
        XCTAssertEqual(try info(row, prefix: "Files"), LoomAccessibilityInfo(role: .button, label: "Files, Open", value: .text("now"), help: "Opens the file", enabled: true))
        XCTAssertEqual(try info(row + ".accessibilityHelp(\"Shows it\").disabled(true)"), LoomAccessibilityInfo(role: .button, label: "Open", value: .text("now"), help: "Shows it", enabled: false))
        XCTAssertNil(try info("HStack { Text(\"Open\") }.onTap { }").help)
        XCTAssertEqual(try info("Text(\"Open\").accessibilityHelp(\"Shows it\").disabled(true)", prefix: "Files"),
                       LoomAccessibilityInfo(role: .staticText, label: "Open", value: .text("Open"), help: "Shows it", enabled: false))
    }

    func testABusyControlIsLoading() throws {
        func value(_ value: LoomAccessibilityValue?, _ view: String) throws -> LoomAccessibilityValue? {
            let host = try host(view)
            return host.valueWhileBusy(value, of: try host.element(), loading: "Loading")
        }
        let row = "HStack { Text(\"Log out\") }.onTap { }.busy(on)"
        XCTAssertEqual(try value(.text("3"), row), .text("3, Loading"))
        XCTAssertEqual(try value(.text(""), row), .text("Loading"))
        XCTAssertEqual(try value(nil, row), .text("Loading"))
        XCTAssertEqual(try value(.state(true), row), .state(true))
        XCTAssertEqual(try value(.number(0.5), row), .number(0.5))
        for idle in ["HStack { Text(\"Log out\") }.busy(on)", "HStack { Text(\"Log out\") }.onTap { }.busy(!on)", "HStack { Text(\"Log out\") }.onTap { }"] {
            XCTAssertEqual(try value(.text("3"), idle), .text("3"), idle)
        }
    }
}
