//
//  HarnessSupport.swift
//  WatchnowUITests
//
//  The capture side of the regression harness: settling a screen, turning
//  its accessibility hierarchy into a text fingerprint, and writing that
//  and a screenshot where the harness scripts can find them.
//
//  The harness answers one question — do two builds of the app lay out the
//  same on today's iPhones? — so everything here is about making two runs
//  comparable. A fingerprint is one line per accessibility element (type,
//  identifier, label, value, frame), indented by depth, with anything that
//  changes from minute to minute normalised away. Two runs of the same build
//  against the same TMDB data produce identical fingerprints, bar the few
//  points a synthesized drag can land differently (which harness-diff
//  allows for on "-scrolled" screens); what remains is either a layout
//  change or the feed moving on, and harness-diff tells those two apart.
//
//  Output contract (read by WatchnowUITests/harness/harness-run.sh and
//  harness-diff):
//    <HARNESS_OUT>/<name>.txt         fingerprint, one line per element
//    <HARNESS_OUT>/<name>.png         screenshot at capture time
//    <HARNESS_OUT>/_frames/<name>.N.png  extra frames for the animation
//                                     mask; harness-run.sh folds them into
//                                     png/<name>.anim.png and deletes them
//    <HARNESS_OUT>/_run-log.txt       timestamped log, appended per phase
//    <HARNESS_OUT>/_volatile.txt      screens whose *content* is random by
//                                     design (the Movie Night deck is
//                                     shuffled); harness-diff compares only
//                                     their fixed chrome
//    <HARNESS_OUT>/_unstable-<name>.txt, _failed-<flow>.txt  diagnostics
//
//  Fingerprint line: two spaces of indent per depth, then
//    Type [id="…"] [label="…"] [value="…"] [placeholder="…"] [selected]
//         [disabled] frame=(x,y,w,h)
//  with motion masked as `frame=<moving>`, a trailing
//  ` <children animating>`, or `Type <animating>` (see `capture`).
//
//  Note: edits to this file or to the tour change the build under test only
//  in its test bundle, never the app — but they can change what is
//  captured, so re-capture the baseline after changing either.
//

import XCTest

@MainActor
final class Harness {

    let app: XCUIApplication
    /// Where captures go. Passed in as `HARNESS_OUT` (via the xctestrun's
    /// environment, or `TEST_RUNNER_HARNESS_OUT` on the xcodebuild command
    /// line); without it captures become test attachments only.
    let outDir: URL?
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var log: [String] = []
    private let started = Date()

    init(app: XCUIApplication) {
        self.app = app
        if let path = ProcessInfo.processInfo.environment["HARNESS_OUT"], !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: url.appendingPathComponent("_frames"),
                                                     withIntermediateDirectories: true)
            outDir = url
            // A run has two phases (fresh install, then seeded data), each
            // its own test: keep the earlier phase's log rather than
            // overwriting it.
            if let previous = try? String(contentsOf: url.appendingPathComponent("_run-log.txt"), encoding: .utf8) {
                log = previous.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                if log.last == "" { log.removeLast() }
            }
        } else {
            outDir = nil
        }
    }

    // MARK: - Logging

    func note(_ message: String) {
        let line = String(format: "[%6.1fs] ", Date().timeIntervalSince(started)) + message
        log.append(line)
        print("HARNESS " + line)
        write(Data((log.joined(separator: "\n") + "\n").utf8), named: "_run-log.txt")
    }

    // MARK: - Waiting

    /// Spins the runner's run loop rather than blocking it, so XCTest's own
    /// machinery (interruption monitors, logging) keeps running.
    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Polls until `condition` is true or `timeout` passes. Returns the
    /// final answer, so callers can decide whether a timeout is fatal.
    @discardableResult
    func wait(_ timeout: TimeInterval, interval: TimeInterval = 0.4,
              until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            pause(interval)
        } while Date() < deadline
        return condition()
    }

    /// Labels the app gives its loading placeholders: `SkeletonContentView`
    /// / `DetailsSkeleton` say "Loading", the provider browse grid says
    /// "Loading…", the search-results skeleton says "Searching".
    private static let loadingLabels = ["Loading", "Loading…", "Searching"]

    /// A placeholder or spinner *on screen*. Ones far below the fold don't
    /// count: the provider page keeps a "load more" spinner at the foot of
    /// its grid, which would otherwise hold every capture to its timeout.
    var isLoading: Bool {
        guard let root = try? app.snapshot() else { return false }
        let window = root.frame
        func loading(_ node: any XCUIElementSnapshot) -> Bool {
            if (node.elementType == .activityIndicator || Self.loadingLabels.contains(node.label)),
               node.frame.intersects(window) {
                return true
            }
            return node.children.contains(where: loading)
        }
        return loading(root)
    }

    // MARK: - Interruptions

    /// Dismisses whatever system or SDK prompt is in front of the app,
    /// always with the most privacy-preserving answer. Returns true if it
    /// dismissed something.
    @discardableResult
    func dismissInterruptions() -> Bool {
        // System alerts (notifications, tracking) belong to SpringBoard.
        let systemAnswers = ["Don’t Allow", "Don't Allow", "Ask App Not to Track", "Not Now"]
        let alert = springboard.alerts.firstMatch
        if alert.exists {
            for answer in systemAnswers where alert.buttons[answer].exists {
                note("system alert '\(alert.label)': tapping \(answer)")
                alert.buttons[answer].tap()
                return true
            }
        }
        return dismissConsentForm()
    }

    /// Google's UMP consent form (a web view). "Do not consent" when the
    /// form offers it; otherwise "Manage options" and reject everything.
    /// Never "Consent".
    @discardableResult
    func dismissConsentForm() -> Bool {
        let doNotConsent = app.buttons["Do not consent"]
        if doNotConsent.exists {
            note("consent form: tapping 'Do not consent'")
            doNotConsent.tap()
            pause(1.5)
            return true
        }
        let manage = app.buttons["Manage options"]
        if manage.exists {
            note("consent form without 'Do not consent': opening 'Manage options'")
            manage.tap()
            pause(2)
            for label in ["Reject all", "Reject All"] where app.buttons[label].exists {
                note("consent form: tapping '\(label)'")
                app.buttons[label].tap()
                pause(1.5)
                return true
            }
            // No reject-all: switch every purpose off, then confirm.
            for toggle in app.switches.allElementsBoundByIndex where toggle.isHittable {
                if (toggle.value as? String) == "1" { toggle.tap() }
            }
            for label in ["Confirm choices", "Save & exit", "Save and exit"] where app.buttons[label].exists {
                note("consent form: all purposes off, tapping '\(label)'")
                app.buttons[label].tap()
                pause(1.5)
                return true
            }
            note("consent form: could not find a reject/confirm control")
        }
        return false
    }

    // MARK: - Capture

    /// The screen the app is showing on. An iPhone has one. iPhone Duo has
    /// two, and `XCUIScreen.main` is the outer one, dark while the phone is
    /// open: there, the screen whose size matches the app's window.
    private lazy var appScreen: XCUIScreen = {
        let screens = XCUIScreen.screens
        guard screens.count > 1 else { return XCUIScreen.main }
        let window = app.windows.firstMatch.frame.size
        let sides = [window.width, window.height].map { Int($0.rounded()) }.sorted()
        let match = screens.first { screen in
            let size = screen.screenshot().image.size
            return [size.width, size.height].map { Int($0.rounded()) }.sorted() == sides
        }
        note("\(screens.count) screens; capturing \(match == nil ? "the main one" : "the one matching the app's window")")
        return match ?? XCUIScreen.main
    }()

    /// Waits for `name`'s screen to finish loading and stop moving, then
    /// writes `<name>.txt` (fingerprint) and `<name>.png` (screenshot).
    ///
    /// - Parameters:
    ///   - expecting: elements that must exist before the screen counts as
    ///     loaded (beyond "no loading placeholders").
    ///   - imageSettle: a fixed wait after the hierarchy is stable, for
    ///     network artwork that the hierarchy can't see arriving.
    ///   - shuffled: the screen's content is random by design (the Movie
    ///     Night deck); listed in `_volatile.txt` so harness-diff compares
    ///     only what stays put.
    func capture(_ name: String,
                 expecting: [XCUIElement] = [],
                 timeout: TimeInterval = 25,
                 imageSettle: TimeInterval = 3.5,
                 shuffled: Bool = false) {
        dismissInterruptions()
        let start = Date()

        let expected = wait(timeout) { expecting.allSatisfy(\.exists) }
        if !expected {
            note("\(name): WARNING expected elements missing: "
                 + expecting.filter { !$0.exists }.map(\.description).joined(separator: "; "))
        }
        if !wait(timeout, until: { !isLoading }) {
            note("\(name): WARNING still loading after \(Int(timeout))s")
        }

        // Settled = two consecutive fingerprints, 0.6 s apart, identical.
        //
        // Perpetual motion never settles: the onboarding poster wall's
        // drift, the search hero's marquee and the hint it types out letter
        // by letter. Then every sample taken while waiting is kept and the
        // parts of the tree that changed across them are masked — so two
        // runs can't differ by the moment they were sampled at:
        //   `frame=<moving>`         the element stayed, only its frame moved
        //   ` <children animating>`  its children came, went or changed
        //   ` <animating>`           the element itself changed (its text)
        // A build that animates something the other doesn't still shows
        // up: as a masked line on one side only.
        var samples = [fingerprint()]
        var settled = false
        let settleDeadline = Date().addingTimeInterval(12)
        while Date() < settleDeadline {
            pause(0.6)
            samples.append(fingerprint())
            if samples[samples.count - 1] == samples[samples.count - 2] { settled = true; break }
        }

        pause(imageSettle)
        var lines = fingerprint()
        if !settled {
            let (masked, count) = Self.mask(lines, against: samples)
            lines = masked
            note("\(name): \(count) element(s) never stop changing; masked in the fingerprint")
            if count > 60 {
                write(Data(Self.lineDiff(samples[samples.count - 2], samples[samples.count - 1]).utf8),
                      named: "_unstable-\(name).txt")
            }
        }
        let png = appScreen.screenshot().pngRepresentation
        write(Data((lines.joined(separator: "\n") + "\n").utf8), named: "\(name).txt")
        write(png, named: "\(name).png")
        if shuffled {
            volatile.append(name)
            write(Data((volatile.joined(separator: "\n") + "\n").utf8), named: "_volatile.txt")
        }
        // A few more frames of the same moment, so the scripts can tell
        // pixels that are animating (the Movie Night banner's shine, the
        // search marquee) from pixels that differ between builds.
        // harness-run.sh turns them into png/<name>.anim.png and deletes
        // them.
        if outDir != nil {
            for frame in 1 ... Self.extraFrames {
                pause(0.7)
                write(appScreen.screenshot().pngRepresentation, named: "_frames/\(name).\(frame).png")
            }
        }
        captured.append(name)
        note(String(format: "captured %@ (%d elements, %.1fs)", name, lines.count,
                    Date().timeIntervalSince(start)))
    }

    // MARK: - Masking motion

    private struct Node {
        let line: String
        var children: [Node] = []
    }

    /// Fingerprint lines back into a tree, by indentation.
    private static func tree(_ lines: [String]) -> Node? {
        guard let first = lines.first else { return nil }
        var stack: [(depth: Int, node: Node)] = [(depth(first), Node(line: first))]
        func close(to depth: Int) {
            while stack.count > 1, stack[stack.count - 1].depth >= depth {
                let done = stack.removeLast().node
                stack[stack.count - 1].node.children.append(done)
            }
        }
        for line in lines.dropFirst() {
            let d = depth(line)
            close(to: d)
            stack.append((d, Node(line: line)))
        }
        close(to: Int.min)
        return stack.first?.node
    }

    private static func depth(_ line: String) -> Int {
        line.prefix(while: { $0 == " " }).count / 2
    }

    private static func frame(_ line: String) -> Substring {
        guard let range = line.range(of: " frame=", options: .backwards) else { return "" }
        return line[range.upperBound...]
    }

    /// `final` with whatever differed across `samples` masked, walking all
    /// of them in step: where an element's own text differs it is masked
    /// whole; where its children differ in number, they are; where only
    /// its frame differs, the frame is.
    static func mask(_ final: [String], against samples: [[String]]) -> ([String], Int) {
        guard let root = tree(final) else { return (final, 0) }
        let others = samples.compactMap(tree)
        var out: [String] = []
        var count = 0
        func walk(_ node: Node, _ peers: [Node]) {
            let all = peers + [node]
            if Set(all.map { key($0.line) }).count > 1 {
                out.append(skeleton(node.line) + " <animating>")
                count += 1
                return
            }
            var line = Set(all.map { frame($0.line) }).count > 1
                ? key(node.line) + " frame=<moving>" : node.line
            if Set(all.map(\.children.count)).count > 1 {
                line += " <children animating>"
                out.append(line)
                count += 1
                return
            }
            if line != node.line { count += 1 }
            out.append(line)
            for (index, child) in node.children.enumerated() {
                walk(child, peers.map { $0.children[index] })
            }
        }
        walk(root, others)
        return (out, count)
    }

    /// Extra screenshots per capture for the animation mask, 0.7 s apart:
    /// about three seconds, long enough to catch the slow ones too (the
    /// Movie Coach card's drifting border).
    static let extraFrames = 4

    /// Names captured so far, in order.
    private(set) var captured: [String] = []

    /// Screens captured with `shuffled: true`, kept across phases.
    private lazy var volatile: [String] = {
        guard let outDir,
              let text = try? String(contentsOf: outDir.appendingPathComponent("_volatile.txt"), encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").map(String.init)
    }()

    /// Indentation and element type: the part of a line that says where it
    /// sits in the tree, not what it shows.
    static func skeleton(_ line: String) -> String {
        let indent = line.prefix(while: { $0 == " " })
        let type = line.dropFirst(indent.count).prefix(while: { $0 != " " })
        return String(indent) + String(type)
    }

    /// The lines only in `a` (-) and only in `b` (+), for the logs.
    static func lineDiff(_ a: [String], _ b: [String]) -> String {
        let setA = Set(a), setB = Set(b)
        return (a.filter { !setB.contains($0) }.prefix(40).map { "- " + $0 }
                + b.filter { !setA.contains($0) }.prefix(40).map { "+ " + $0 })
            .joined(separator: "\n") + "\n"
    }

    /// A fingerprint line without its frame: what has to match for two
    /// samples to be the same screen.
    static func key(_ line: String) -> String {
        guard let range = line.range(of: " frame=", options: .backwards) else { return line }
        return String(line[..<range.lowerBound])
    }

    /// Writes a named file to the output directory, or attaches it to the
    /// running test when there is none.
    func write(_ data: Data, named name: String) {
        if let outDir {
            do {
                try data.write(to: outDir.appendingPathComponent(name), options: .atomic)
                return
            } catch {
                print("HARNESS could not write \(name): \(error)")
            }
        }
        guard !name.hasPrefix("_") else { return }
        let attachment = name.hasSuffix(".png")
            ? XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            : XCTAttachment(data: data, uniformTypeIdentifier: "public.plain-text")
        attachment.name = name
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "capture \(name)") { $0.add(attachment) }
    }

    // MARK: - Fingerprint

    func fingerprint() -> [String] {
        guard let root = try? app.snapshot() else { return ["<snapshot failed>"] }
        var lines: [String] = []
        Self.walk(root, depth: 0, into: &lines)
        return lines
    }

    private static func walk(_ element: any XCUIElementSnapshot, depth: Int, into lines: inout [String]) {
        var line = String(repeating: "  ", count: depth) + typeName(element.elementType)
        if !element.identifier.isEmpty { line += " id=" + quoted(element.identifier) }
        if !element.label.isEmpty { line += " label=" + quoted(element.label) }
        if let value = element.value.map({ "\($0)" }), !value.isEmpty { line += " value=" + quoted(value) }
        if !element.placeholderValue.isNilOrEmpty { line += " placeholder=" + quoted(element.placeholderValue!) }
        if element.isSelected { line += " selected" }
        if !element.isEnabled { line += " disabled" }
        let f = element.frame
        line += String(format: " frame=(%.1f,%.1f,%.1f,%.1f)", f.minX, f.minY, f.width, f.height)
        lines.append(line)
        for child in element.children { walk(child, depth: depth + 1, into: &lines) }
    }

    private static func quoted(_ text: String) -> String {
        "\"" + normalise(text).replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    /// Strips what changes with the clock rather than with the build. Memory
    /// addresses never reach a snapshot (they're only in `debugDescription`),
    /// but are scrubbed anyway in case a label ever carries one.
    private static let scrubs: [(NSRegularExpression, String)] = [
        (#"0x[0-9a-fA-F]{6,}"#, "0x…"),
        (#"\b\d{1,2}:\d{2}(:\d{2})?(\s?[AP]M)?\b"#, "<time>"),
        (#"\b\d+\s+(second|minute|hour)s?\s+ago\b"#, "<ago>"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func normalise(_ text: String) -> String {
        var result = text
        for (regex, replacement) in scrubs {
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                    withTemplate: replacement)
        }
        return result
    }

    private static func typeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .any: "Any"
        case .other: "Other"
        case .application: "Application"
        case .group: "Group"
        case .window: "Window"
        case .sheet: "Sheet"
        case .alert: "Alert"
        case .dialog: "Dialog"
        case .button: "Button"
        case .radioButton: "RadioButton"
        case .checkBox: "CheckBox"
        case .popUpButton: "PopUpButton"
        case .menuButton: "MenuButton"
        case .toolbarButton: "ToolbarButton"
        case .popover: "Popover"
        case .keyboard: "Keyboard"
        case .key: "Key"
        case .navigationBar: "NavigationBar"
        case .tabBar: "TabBar"
        case .tabGroup: "TabGroup"
        case .toolbar: "Toolbar"
        case .statusBar: "StatusBar"
        case .table: "Table"
        case .tableRow: "TableRow"
        case .collectionView: "CollectionView"
        case .slider: "Slider"
        case .pageIndicator: "PageIndicator"
        case .progressIndicator: "ProgressIndicator"
        case .activityIndicator: "ActivityIndicator"
        case .segmentedControl: "SegmentedControl"
        case .picker: "Picker"
        case .pickerWheel: "PickerWheel"
        case .switch: "Switch"
        case .toggle: "Toggle"
        case .link: "Link"
        case .image: "Image"
        case .icon: "Icon"
        case .searchField: "SearchField"
        case .scrollView: "ScrollView"
        case .scrollBar: "ScrollBar"
        case .staticText: "StaticText"
        case .textField: "TextField"
        case .secureTextField: "SecureTextField"
        case .textView: "TextView"
        case .menu: "Menu"
        case .menuItem: "MenuItem"
        case .webView: "WebView"
        case .cell: "Cell"
        case .stepper: "Stepper"
        case .tab: "Tab"
        default: "Type\(type.rawValue)"
        }
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}
