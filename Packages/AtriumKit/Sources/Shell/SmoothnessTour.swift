import Core
import ModuleKit
import OSLog
import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A scripted walk through Atrium that Instruments records to measure smoothness (spike C3, ADR 0022).
///
/// `-AtriumTour YES` starts it in the first window, and `make hitches` records it on the Mac. It scrolls Today and
/// the gallery, opens and closes ⌘K, previews each time of day and switches modules. Each step, and each
/// scroll, is a Points of Interest interval, so the report can count the hitches in each.
///
/// The tour only looks: it never changes data. It skips the Assistant, whose tabs would load the vendors'
/// sites with the owner's sign-ins. On the Mac, a window on a display faster than the tour's clock moves to a
/// slower display for the tour and back after it. Then the tour quits Atrium, which ends the recording.
@MainActor
struct SmoothnessTour {
    /// One step, named for the trace.
    struct Step {
        let name: StaticString
        let perform: @MainActor (WindowModel) async -> Void
    }

    /// Marks the steps and scrolls. Its intervals are only recorded while Instruments records them.
    static let signposter = OSSignposter(subsystem: Log.subsystem, category: .pointsOfInterest)

    /// Waits between moves. Tests make it return at once.
    var pause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// Scrolls the module on screen to its end and back.
    var scroll: @MainActor (WindowModel) async -> Void = { await TourScroller.scrollToEndAndBack(in: $0) }
    /// Runs once the last step ends.
    var finish: @MainActor () -> Void = {
        #if os(macOS)
        NSApp?.terminate(nil)
        #endif
    }

    var steps: [Step] {
        [
            Step(name: "Settle") { _ in await pause(.seconds(2)) },
            Step(name: "Scroll Today") { window in
                window.select(.today)
                await pause(.seconds(1))
                await scroll(window)
            },
            Step(name: "Open and close the palette") { window in
                for _ in 0..<3 {
                    window.isPaletteOpen = true
                    await pause(.seconds(1))
                    window.isPaletteOpen = false
                    await pause(.seconds(1))
                }
            },
            Step(name: "Change the time of day") { window in
                // The canvas takes about two seconds to ease into each palette.
                for phase in DayPhase.allCases {
                    window.app.previewDayPhase(phase)
                    await pause(.seconds(2.5))
                }
                window.app.previewDayPhase(nil)
                await pause(.seconds(2.5))
            },
            Step(name: "Switch modules") { window in
                for module in window.registry.sidebarModules where module.id != .assistant {
                    window.select(module.id)
                    await pause(.seconds(1))
                }
                window.select(.today)
                await pause(.seconds(1))
            },
            Step(name: "Scroll the gallery") { window in
                window.select(.gallery)
                await pause(.seconds(1))
                await scroll(window)
                window.select(.today)
                await pause(.seconds(1))
            },
        ]
    }

    func run(in window: WindowModel) async {
        #if os(macOS)
        // Frames are only drawn for a window on screen. (Tests have no app to bring forward.)
        NSApp?.activate()
        let movedFrom = Self.moveToClockRateDisplay(window)
        window.hostWindow?.orderFrontRegardless()
        #endif
        // `make hitches` starts Instruments once Atrium is running, so the tour waits up to 20 seconds for it.
        // Instruments turns signposts on two or three seconds before it records them, so it waits 5 more.
        for _ in 0..<200 where !Self.signposter.isEnabled {
            await pause(.milliseconds(100))
        }
        await pause(.seconds(5))
        // Hitches depend on the display: a faster one leaves less time for each frame.
        Log.app.notice("Smoothness tour started, on a \(Self.displayRate(of: window)) Hz display")
        for step in steps {
            Self.noteIfHidden(window, before: step)
            let interval = Self.signposter.beginInterval(step.name)
            await step.perform(window)
            Self.signposter.endInterval(step.name, interval)
        }
        Log.app.notice("Smoothness tour finished")
        #if os(macOS)
        if let movedFrom {
            window.hostWindow?.setFrame(movedFrom, display: true)
        }
        #endif
        finish()
    }

    #if os(macOS)
    /// The most frames a second the tour's clock gets. On a faster display it asked for the display's rate and
    /// still got 120, so that display showed some frames twice, and Instruments counted each as a hitch.
    private static let fastestClock = 120

    /// Moves the window from a display faster than the clock to one it keeps up with, if there is one, and
    /// returns the frame to put back.
    private static func moveToClockRateDisplay(_ window: WindowModel) -> NSRect? {
        guard let host = window.hostWindow, let screen = host.screen, screen.maximumFramesPerSecond > fastestClock,
            let slower = NSScreen.screens.first(where: { $0.maximumFramesPerSecond <= fastestClock })
        else { return nil }
        let original = host.frame
        let area = slower.visibleFrame
        host.setFrameOrigin(NSPoint(x: area.midX - original.width / 2, y: area.midY - original.height / 2))
        Log.app.notice("Smoothness tour: moved Atrium's window to a display the clock keeps up with")
        return original
    }
    #endif

    /// Instruments records only the frames the screen shows. A window that's covered, or on a Mac that's locked
    /// or asleep, shows none, and then the recording has no hitches to find.
    private static func noteIfHidden(_ window: WindowModel, before step: Step) {
        #if os(macOS)
        guard window.hostWindow?.occlusionState.contains(.visible) == false else { return }
        let name = String(describing: step.name)
        Log.app.notice(
            "Smoothness tour: Atrium's window is hidden at \"\(name, privacy: .public)\", so it shows no frames")
        #endif
    }

    /// How many frames a second the window's display can show.
    private static func displayRate(of window: WindowModel) -> Int {
        #if os(macOS)
        window.hostWindow?.screen?.maximumFramesPerSecond ?? 0
        #else
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }
            .first ?? 0
        #endif
    }
}

/// Scrolls the module on screen the way a trackpad or a finger does: to a new offset every frame.
@MainActor
enum TourScroller {
    private static let leg = 1.5

    static func scrollToEndAndBack(in window: WindowModel) async {
        guard let scrollView = moduleScrollView(in: window) else {
            Log.app.notice("Smoothness tour: no scroll view to scroll")
            return
        }
        let range = offsets(of: scrollView)
        var frames = 0
        let interval = SmoothnessTour.signposter.beginInterval("Scroll")
        for (from, to) in [(range.lowerBound, range.upperBound), (range.upperBound, range.lowerBound)] {
            frames += await FrameLoop.run(over: leg, on: scrollView) { progress in
                // Eases in and out, as a flick does.
                let eased = progress * progress * (3 - 2 * progress)
                setOffset(from + (to - from) * eased, of: scrollView)
            }
        }
        SmoothnessTour.signposter.endInterval("Scroll", interval)
        let distance = Int(range.upperBound - range.lowerBound)
        let rate = Int((Double(frames) / (2 * leg)).rounded())
        Log.app.notice("Smoothness tour: scrolled \(distance) pt at \(rate) frames a second")
    }

    #if os(macOS)
    /// The widest scroll view whose content overflows: the module's, not the sidebar's.
    private static func moduleScrollView(in window: WindowModel) -> NSScrollView? {
        guard let root = window.hostWindow?.contentView else { return nil }
        return descendants(of: root, as: NSScrollView.self)
            .filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
            .max { $0.frame.width < $1.frame.width }
    }

    /// The clip view's origins at the top and the bottom of the content.
    private static func offsets(of scrollView: NSScrollView) -> ClosedRange<CGFloat> {
        let overflow = (scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height
        return 0...max(0, overflow)
    }

    /// `offset` counts down from the top of the content.
    private static func setOffset(_ offset: CGFloat, of scrollView: NSScrollView) {
        let clip = scrollView.contentView
        let isFlipped = scrollView.documentView?.isFlipped ?? true
        let y = isFlipped ? offset : offsets(of: scrollView).upperBound - offset
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }
    #else
    /// The largest scroll view on screen whose content overflows.
    private static func moduleScrollView(in window: WindowModel) -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let root = windows.first(where: \.isKeyWindow) else { return nil }
        return descendants(of: root, as: UIScrollView.self)
            .filter { !$0.isHidden && offsets(of: $0).upperBound > offsets(of: $0).lowerBound + 1 }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    /// The content offsets at the top and the bottom of the content.
    private static func offsets(of scrollView: UIScrollView) -> ClosedRange<CGFloat> {
        let insets = scrollView.adjustedContentInset
        let top = -insets.top
        return top...max(top, scrollView.contentSize.height + insets.bottom - scrollView.bounds.height)
    }

    private static func setOffset(_ offset: CGFloat, of scrollView: UIScrollView) {
        scrollView.contentOffset.y = offset
    }
    #endif

    private static func descendants<View>(of view: PlatformView, as type: View.Type) -> [View] {
        view.subviews.flatMap { subview in
            [subview as? View].compactMap { $0 } + descendants(of: subview, as: type)
        }
    }
}

#if os(macOS)
private typealias PlatformView = NSView
#else
private typealias PlatformView = UIView
#endif

/// Calls `update` once a frame with the fraction of the time gone, until it reaches 1.
@MainActor
private final class FrameLoop: NSObject {
    private let duration: Double
    private let update: @MainActor (Double) -> Void
    private var start: CFTimeInterval?
    private var frames = 0
    private var continuation: CheckedContinuation<Int, Never>?

    private init(duration: Double, update: @escaping @MainActor (Double) -> Void) {
        self.duration = duration
        self.update = update
    }

    /// Returns how many frames it ran for.
    static func run(over seconds: Double, on view: PlatformView, _ update: @escaping @MainActor (Double) -> Void) async
        -> Int
    {
        let loop = FrameLoop(duration: seconds, update: update)
        return await withCheckedContinuation { continuation in
            loop.continuation = continuation
            #if os(macOS)
            let link = view.displayLink(target: loop, selector: #selector(FrameLoop.frame(_:)))
            let rate = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
            #else
            let link = CADisplayLink(target: loop, selector: #selector(FrameLoop.frame(_:)))
            let rate = Float(view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            #endif
            // A trackpad or a finger scrolls at the display's full rate. Left alone, the link ran slower.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: rate, preferred: rate)
            // The link keeps the loop alive until `frame(_:)` invalidates it.
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let start = self.start ?? link.timestamp
        self.start = start
        frames += 1
        let progress = min(1, (link.targetTimestamp - start) / duration)
        update(progress)
        guard progress >= 1 else { return }
        link.invalidate()
        continuation?.resume(returning: frames)
        continuation = nil
    }
}
