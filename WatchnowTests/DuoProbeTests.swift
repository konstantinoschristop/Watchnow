//
//  DuoProbeTests.swift
//  WatchnowTests
//
//  Not a test but a measurement, for iPhone Duo work (docs/iphone-duo,
//  Phase 0). It reads the host app's window wherever the device is: its
//  size, safe area, size classes, orientation, the fold and camera regions
//  and the hinge. It prints one `DUO_PROBE {json}` line. Poses are set by
//  hand in Device Hub, so run it once per pose.
//
//  Skipped unless DUO_PROBE=1, so the normal suite never runs it:
//
//      TEST_RUNNER_DUO_PROBE=1 xcodebuild test -scheme Watchnow \
//          -destination 'id=<duo udid>' -parallel-testing-enabled NO \
//          -only-testing:WatchnowTests/DuoProbeTests
//
//  With DUO_PROBE_WATCH=<seconds> it keeps measuring for that long and
//  prints a new line each time the pose changes, so one run can follow
//  someone stepping through every pose in Device Hub.
//
//  On a device or OS without a hinge it still reports the window, and
//  `hinge` comes back as "none".
//
//  `testArrangementViewSpike` (DUO_SPIKE=1, same watch setting) covers the
//  plan's ArrangementView spike. On every pose change it fills the screen with
//  an ArrangementView in each style and prints where the two panes land, as
//  `DUO_SPIKE {json}`.
//

import XCTest
import UIKit
import SwiftUI

@MainActor
final class DuoProbeTests: XCTestCase {

    func testMeasureDisplay() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DUO_PROBE"] == "1",
                          "Set TEST_RUNNER_DUO_PROBE=1 to measure the display.")

        let window = try await hostWindow()
        let hinge = HingeBox()
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { _, update in
                hinge.received = true
                if let value = update.hinge {
                    hinge.value = ["status": Self.name(value.status), "angle": value.angle]
                } else {
                    hinge.value = "none"
                }
            }
            window.addInteraction(interaction)
            for _ in 0..<20 where !hinge.received {
                try await Task.sleep(for: .milliseconds(100))
            }
        }

        let watchSeconds = Double(environment["DUO_PROBE_WATCH"] ?? "") ?? 0
        let deadline = Date().addingTimeInterval(watchSeconds)
        var lastSignature = ""
        var lines: [String] = []
        repeat {
            let report = measure(window, hinge: hinge)
            let signature = Self.signature(of: report)
            if signature != lastSignature {
                lastSignature = signature
                let json = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
                let line = String(decoding: json, as: UTF8.self)
                print("DUO_PROBE " + line)
                lines.append(line)
            }
            if watchSeconds > 0 { try await Task.sleep(for: .seconds(1)) }
        } while Date() < deadline

        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "duo-probe.jsonl"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func measure(_ window: UIWindow, hinge: HingeBox) -> [String: Any] {
        let environment = ProcessInfo.processInfo.environment
        var report: [String: Any] = [
            "device": environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.model,
            "os": UIDevice.current.systemVersion,
            "window": Self.rect(window.bounds),
            "safeArea": Self.insets(window.safeAreaInsets),
            "sizeClass": [
                "horizontal": Self.name(window.traitCollection.horizontalSizeClass),
                "vertical": Self.name(window.traitCollection.verticalSizeClass)
            ]
        ]
        if let scene = window.windowScene {
            report["screen"] = Self.rect(scene.screen.bounds)
            report["scale"] = scene.screen.scale
            report["orientation"] = Self.name(scene.effectiveGeometry.interfaceOrientation)
        }
        if #available(iOS 27.1, *) {
            report["division"] = window.reservedRegions(kind: .division, options: .includeInactive)
                .map(Self.region)
            report["occlusion"] = window.reservedRegions(kind: .occlusion, options: .includeInactive)
                .map(Self.region)
            report["hinge"] = hinge.received ? hinge.value : "no update"
        } else {
            report["hinge"] = "unavailable before iOS 27.1"
        }
        return report
    }

    /// Everything that identifies a pose, leaving out the hinge angle,
    /// which moves continuously while someone drags the hinge.
    private static func signature(of report: [String: Any]) -> String {
        var stable = report
        if var hinge = stable["hinge"] as? [String: Any] {
            hinge["angle"] = nil
            stable["hinge"] = hinge
        }
        let data = (try? JSONSerialization.data(withJSONObject: stable, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func testArrangementViewSpike() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DUO_SPIKE"] == "1",
                          "Set TEST_RUNNER_DUO_SPIKE=1 to run the ArrangementView spike.")
        guard #available(iOS 27.1, *) else { throw XCTSkip("ArrangementView needs iOS 27.1.") }

        let host = try await hostWindow()
        guard let scene = host.windowScene else { throw XCTSkip("No window scene.") }
        let store = SpikeFrames()
        let controller = UIHostingController(rootView: SpikeView(style: .split, store: store))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let hinge = HingeBox()
        let watchSeconds = Double(environment["DUO_PROBE_WATCH"] ?? "") ?? 0
        let deadline = Date().addingTimeInterval(watchSeconds)
        var lastSignature = ""
        repeat {
            let pose = measure(window, hinge: hinge)
            let signature = Self.signature(of: pose)
            if signature != lastSignature {
                lastSignature = signature
                var styles: [String: Any] = [:]
                for style in SpikeStyle.allCases {
                    store.panes = [:]
                    controller.rootView = SpikeView(style: style, store: store)
                    try await Task.sleep(for: .milliseconds(600))
                    styles[style.rawValue] = store.panes
                }
                controller.rootView = SpikeView(style: .split, store: store)
                let report: [String: Any] = [
                    "window": pose["window"] ?? [:],
                    "orientation": pose["orientation"] ?? "",
                    "division": pose["division"] ?? [],
                    "styles": styles
                ]
                let json = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
                print("DUO_SPIKE " + String(decoding: json, as: UTF8.self))
            }
            if watchSeconds > 0 { try await Task.sleep(for: .seconds(1)) }
        } while Date() < deadline
    }

    // MARK: - Host window

    /// The host app's key window. The test can start before the app has
    /// finished launching, so this waits for it.
    private func hostWindow() async throws -> UIWindow {
        for _ in 0..<50 {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            if let window = windows.first(where: \.isKeyWindow) ?? windows.first {
                return window
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw XCTSkip("The host app never showed a window.")
    }

    // MARK: - Hinge

    private final class HingeBox {
        var received = false
        var value: Any = "none"
    }

    // MARK: - Formatting

    private static func rect(_ rect: CGRect) -> [String: CGFloat] {
        ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
    }

    private static func insets(_ insets: UIEdgeInsets) -> [String: CGFloat] {
        ["top": insets.top, "left": insets.left, "bottom": insets.bottom, "right": insets.right]
    }

    @available(iOS 27.1, *)
    private static func region(_ region: UIView.ReservedRegion) -> [String: Any] {
        ["frame": rect(region.frame), "margins": insets(region.margins), "active": region.isActive]
    }

    private static func name(_ sizeClass: UIUserInterfaceSizeClass) -> String {
        switch sizeClass {
        case .compact: "compact"
        case .regular: "regular"
        default: "unspecified"
        }
    }

    private static func name(_ orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeLeft: "landscapeLeft"
        case .landscapeRight: "landscapeRight"
        default: "unknown"
        }
    }

    @available(iOS 27.1, *)
    private static func name(_ status: UIHinge.Status) -> String {
        switch status {
        case .closed: "closed"
        case .partiallyOpen: "partiallyOpen"
        case .fullyOpen: "fullyOpen"
        default: "unknown"
        }
    }
}

// MARK: - ArrangementView spike

private enum SpikeStyle: String, CaseIterable {
    case split, splitHorizontal, splitVertical, overlay
}

@MainActor
private final class SpikeFrames {
    var panes: [String: Any] = [:]
}

@available(iOS 27.1, *)
private struct SpikeView: View {
    let style: SpikeStyle
    let store: SpikeFrames

    var body: some View {
        let arrangement = ArrangementView {
            SpikePane(name: "primary", color: .blue, store: store)
        } secondary: {
            SpikePane(name: "secondary", color: .orange, store: store)
        }
        switch style {
        case .split: arrangement.arrangementViewStyle(.split)
        case .splitHorizontal: arrangement.arrangementViewStyle(.split.axes(.horizontal))
        case .splitVertical: arrangement.arrangementViewStyle(.split.axes(.vertical))
        case .overlay: arrangement.arrangementViewStyle(.overlay)
        }
    }
}

@available(iOS 27.1, *)
private struct SpikePane: View {
    let name: String
    let color: Color
    let store: SpikeFrames
    @Environment(\.overlayArrangementZIndex) private var zIndex

    var body: some View {
        color.opacity(0.6)
            .overlay(Text(name).font(.title))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                store.panes[name] = [
                    "x": frame.minX, "y": frame.minY,
                    "width": frame.width, "height": frame.height,
                    "zIndex": zIndex
                ]
            }
    }
}
