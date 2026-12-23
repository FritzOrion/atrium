// Reports the hitches in each step of Atrium's smoothness tour (spike C3, ADR 0022).
//
//   build/hitches-report <intervals.xml> <hitches.xml> <updates.xml> <display rate>
//
// `scripts/hitches.sh` records the tour with Instruments and exports these three tables from the trace:
// - Points of Interest intervals: one for each step of the tour, and one for each scroll.
// - The Hitches instrument's hitches. A hitch is a frame shown later than the display expected it, and
//   its duration is how late it was.
// - The Hitches instrument's updates: each frame an app sent to the display.
//
// For each step, the report counts Atrium's hitches, adds up their time and gives the longest. Over the
// scrolls, it gives the hitch time ratio, the measure of PLAN.md's budget: under 5 ms of hitches for each
// second of scrolling. It exits with 1 when the scrolls go over that budget or the trace has no tour.
//
// Instruments records only the frames the screen shows. While Atrium's window is covered, or the Mac is locked or
// asleep, it records almost none of Atrium's frames, and then it finds almost no hitches either. So the report
// counts Atrium's frames during the scrolls, and it exits with 1 when there are too few to trust. The count can
// also come in low while the screen got every frame: in some recordings Instruments left up to 3 in 10 of Atrium's
// frames out of its updates, yet the system drew a new frame on nearly every refresh.
//
// The tour's clock gets 120 frames a second at most: on a faster display, it asked for the display's rate and
// Atrium still sent a frame every 8.3 ms. That display shows some frames twice, and Instruments counts each as a
// hitch, so the report won't judge the budget there. The display rate (in Hz) comes from the tour's notes.
import Foundation

let budget = 5.0  // ms of hitches per second of scrolling
/// Fewer frames a second than this while scrolling means the screen didn't show Atrium's frames. Good recordings
/// had over 40, and ones made while Atrium's window was hidden had almost none.
let minimumFrameRate = 20.0
let fastestClock = 120  // frames a second
let scrollName = "Scroll"
let appName = "Atrium"

/// A value in an `xctrace export` table.
struct Cell {
    /// The raw value, such as a count of nanoseconds.
    var text = ""
    /// How Instruments shows it, such as "Atrium (4127)".
    var format = ""
}

/// Reads the rows of one table that `xctrace export --xpath` wrote, each as cells by column mnemonic.
///
/// To save space, a cell can repeat an earlier value: `<process ref="12"/>` stands for the element whose
/// `id` is 12, which may have appeared nested inside another cell.
final class TableReader: NSObject, XMLParserDelegate {
    private(set) var rows: [[String: Cell]] = []
    private var columns: [String] = []
    private var values: [String: Cell] = [:]
    private var open: [(id: String?, cell: Cell)] = []
    private var row: [Cell]?
    private var rowDepth = 0
    private var inMnemonic = false
    private var mnemonic = ""

    static func read(_ path: String) -> [[String: Cell]] {
        guard let parser = XMLParser(contentsOf: URL(fileURLWithPath: path)) else {
            fail("Can't read \(path)")
        }
        let reader = TableReader()
        parser.delegate = reader
        guard parser.parse() else {
            fail("Can't parse \(path): \(parser.parserError?.localizedDescription ?? "unknown error")")
        }
        return reader.rows
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        switch name {
        case "mnemonic":
            inMnemonic = true
            mnemonic = ""
        case "row":
            row = []
            rowDepth = open.count + 1
        default:
            break
        }
        let cell = attributes["ref"].flatMap { values[$0] } ?? Cell(format: attributes["fmt"] ?? "")
        open.append((attributes["id"], cell))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inMnemonic {
            mnemonic += string
        } else if !open.isEmpty {
            open[open.count - 1].cell.text += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let (id, cell) = open.removeLast()
        if let id {
            values[id] = cell
        }
        if name == "mnemonic" {
            inMnemonic = false
            columns.append(mnemonic)
        } else if name == "row", let cells = row {
            rows.append(Dictionary(uniqueKeysWithValues: zip(columns, cells)))
            row = nil
        } else if row != nil, open.count == rowDepth {
            row?.append(cell)
        }
    }
}

struct Interval {
    let name: String
    let start: Int
    let duration: Int
    var end: Int { start + duration }
    var seconds: Double { Double(duration) / 1e9 }

    func contains(_ time: Int) -> Bool { time >= start && time < end }
    func contains(_ hitch: Hitch) -> Bool { contains(hitch.start) }
}

struct Hitch {
    let start: Int
    let duration: Int
    let slowUpdate: Bool
    let slowRender: Bool
    var milliseconds: Double { Double(duration) / 1e6 }
}

/// The process's name, from Instruments' "Atrium (4127)".
func processName(_ cell: Cell?) -> String {
    let format = cell?.format ?? ""
    guard let pid = format.range(of: " (", options: .backwards) else { return format }
    return String(format[..<pid.lowerBound])
}

func fail(_ message: String) -> Never {
    fflush(stdout)
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func column(_ text: String, _ width: Int, left: Bool = false) -> String {
    let pad = String(repeating: " ", count: max(0, width - text.count))
    return left ? text + pad : pad + text
}

func ms(_ value: Double) -> String { value == 0 ? "0" : String(format: "%.1f", value) }

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 4, let displayRate = Int(arguments[arguments.startIndex + 3]) else {
    fail("usage: hitches-report <intervals.xml> <hitches.xml> <updates.xml> <display rate>")
}
let intervalRows = TableReader.read(arguments[arguments.startIndex])
let hitchRows = TableReader.read(arguments[arguments.startIndex + 1])
let updateRows = TableReader.read(arguments[arguments.startIndex + 2])

let intervals = intervalRows.compactMap { row -> Interval? in
    guard row["subsystem"]?.text == "atrium", processName(row["process"]) == appName,
        let start = Int(row["start"]?.text ?? ""), let duration = Int(row["duration"]?.text ?? "")
    else { return nil }
    return Interval(name: row["name"]?.text ?? "?", start: start, duration: duration)
}
.sorted { $0.start < $1.start }
let steps = intervals.filter { $0.name != scrollName }
let scrolls = intervals.filter { $0.name == scrollName }
guard let first = steps.first, let last = steps.last else {
    fail("The trace has no tour: Atrium's Points of Interest are missing. Did Atrium start with -AtriumTour YES?")
}
let tour = Interval(name: "Whole tour", start: first.start, duration: last.end - first.start)

let hitches = hitchRows.compactMap { row -> Hitch? in
    guard processName(row["process"]) == appName, let start = Int(row["start"]?.text ?? ""),
        let duration = Int(row["duration"]?.text ?? "")
    else { return nil }
    let issue = row["narrative-description"]?.text ?? ""
    return Hitch(
        start: start, duration: duration, slowUpdate: issue.contains("app update"), slowRender: issue.contains("render"))
}

/// Instruments' guess at each hitch's cause: Atrium's own update of the frame, or the system's render of it.
func causes(_ hitches: [Hitch]) -> String {
    let counts = [("update", hitches.filter(\.slowUpdate).count), ("render", hitches.filter(\.slowRender).count)]
    let named = counts.filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }
    return named.isEmpty ? "-" : named.joined(separator: ", ")
}

print(
    column("Step", 28, left: true), column("Time", 8), column("Hitches", 9), column("Hitch time", 12),
    column("Longest", 10), "  Slow")
for interval in steps + [tour] {
    let found = hitches.filter(interval.contains)
    let longest = found.map(\.milliseconds).max()
    print(
        column(interval.name, 28, left: true), column(String(format: "%.1f s", interval.seconds), 8),
        column("\(found.count)", 9), column(ms(found.map(\.milliseconds).reduce(0, +)) + " ms", 12),
        column(longest.map { ms($0) + " ms" } ?? "-", 10), " ", causes(found))
}

/// When Atrium sent each frame to the display. A frame can reach several displays, so each time counts once.
let frameTimes = Set(
    updateRows.compactMap { row -> Int? in
        processName(row["process"]) == appName ? Int(row["start"]?.text ?? "") : nil
    })

let scrollSeconds = scrolls.map(\.seconds).reduce(0, +)
let scrollHitches = hitches.filter { hitch in scrolls.contains { $0.contains(hitch) } }
let ratio = scrollSeconds > 0 ? scrollHitches.map(\.milliseconds).reduce(0, +) / scrollSeconds : 0
let frameRate =
    scrollSeconds > 0 ? Double(frameTimes.filter { time in scrolls.contains { $0.contains(time) } }.count) / scrollSeconds : 0
print()
print(
    "Scrolling: \(String(format: "%.1f", scrollSeconds)) s in \(scrolls.count) \(scrolls.count == 1 ? "scroll" : "scrolls"),",
    "\(scrollHitches.count) hitches,",
    "\(ms(ratio)) ms of hitches a second (budget: under \(ms(budget))).",
    "Instruments recorded \(Int(frameRate.rounded())) of Atrium's frames a second.")

if scrolls.isEmpty {
    fail("No scrolls in the trace, so the scrolling budget wasn't measured.")
}
if frameRate < minimumFrameRate {
    fail(
        "Instruments recorded too few of Atrium's frames to count its hitches. Record it again, with the Mac awake "
            + "and unlocked and Atrium's window in front.")
}
if displayRate > fastestClock {
    fail(
        "Atrium's window was on a \(displayRate) Hz display, which shows some of the tour's frames twice, and Instruments "
            + "counts each as a hitch. Record it again with Atrium's window on a display of \(fastestClock) Hz or less.")
}
if ratio >= budget {
    fail("Scrolling is over budget.")
}
