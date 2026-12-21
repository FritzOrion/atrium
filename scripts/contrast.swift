// Measures the contrast of every word in screenshots, from the pixels themselves, and lists the lines with a
// word under 4.5:1 (WCAG AA for normal text). `make contrast` runs it on the images `make shots` takes, so
// text on Liquid Glass, which no formula can predict, is checked as it's drawn (spike C3, ADR 0022).
//
// For each word that Vision reads: the background is the median color of a thin ring just outside the
// word's box, and the text color is the median of the 6% of pixels inside it that differ most from that
// background: the glyphs' cores, not their anti-aliased edges. Contrast is WCAG 2's ratio of relative
// luminances. Very small or thin text may never reach its full color, so a low figure is a lead to look at,
// not a verdict.
//
// WCAG exempts some text, so read the list rather than counting it:
// - disabled buttons
// - anything dimmed behind ⌘K or a sheet, or scrolled under a bar
// - pages from other sites, such as the Assistant's tabs
// - icons and separators that Vision reads as letters
//
// Build: xcrun swiftc -O scripts/contrast.swift -o build/contrast
// Usage: build/contrast [--floor 4.5] [--json out.json] <png>...
import CoreGraphics
import Foundation
import ImageIO
import Vision

struct RGB {
    var r: Double, g: Double, b: Double

    var hex: String { String(format: "#%02X%02X%02X", Int(r * 255 + 0.5), Int(g * 255 + 0.5), Int(b * 255 + 0.5)) }

    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// One word, with its box in points from the top left of the screen.
struct Sample: Codable {
    var image: String
    var line: String
    var word: String
    var x: Double, y: Double, width: Double, height: Double
    var text: String
    var background: String
    var ratio: Double
}

/// An image drawn into 8-bit sRGB, so every screenshot's color profile is converted the same way.
struct Bitmap {
    let width: Int, height: Int
    private let bytes: [UInt8]

    init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let (w, h) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        (width, height) = (w, h)
        self.bytes = bytes
    }

    /// Row 0 is the top of the image.
    func pixel(_ x: Int, _ y: Int) -> RGB {
        let i = (y * width + x) * 4
        return RGB(r: Double(bytes[i]) / 255, g: Double(bytes[i + 1]) / 255, b: Double(bytes[i + 2]) / 255)
    }

    /// The text and background colors of a word's box (pixels, from the top left), or nil if it's too small.
    func colors(in box: CGRect) -> (text: RGB, background: RGB)? {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let inner = box.integral.intersection(bounds)
        let pad = CGFloat(max(2, Int((box.height * 0.12).rounded())))
        let outer = inner.insetBy(dx: -pad, dy: -pad).intersection(bounds)
        guard inner.width >= 3, inner.height >= 3 else { return nil }

        var ring: [RGB] = []
        var inside: [RGB] = []
        for y in Int(outer.minY)..<Int(outer.maxY) {
            for x in Int(outer.minX)..<Int(outer.maxX) {
                let isInside = inner.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
                if isInside { inside.append(pixel(x, y)) } else { ring.append(pixel(x, y)) }
            }
        }
        guard ring.count >= 8, inside.count >= 9 else { return nil }
        let background = median(ring)
        let backgroundLuminance = background.luminance
        let cores = inside.sorted {
            abs($0.luminance - backgroundLuminance) > abs($1.luminance - backgroundLuminance)
        }
        return (median(Array(cores.prefix(max(3, inside.count * 6 / 100)))), background)
    }

    private func median(_ colors: [RGB]) -> RGB {
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        return RGB(r: middle(colors.map(\.r)), g: middle(colors.map(\.g)), b: middle(colors.map(\.b)))
    }
}

/// Every word Vision reads, with its line and its box in Vision's coordinates (0–1, from the bottom left).
func words(in url: URL) throws -> [(line: String, word: String, box: CGRect)] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["en-US"]
    try VNImageRequestHandler(url: url).perform([request])
    var found: [(String, String, CGRect)] = []
    for observation in request.results ?? [] {
        guard let candidate = observation.topCandidates(1).first else { continue }
        let line = candidate.string
        var searchStart = line.startIndex
        for part in line.split(separator: " ") {
            guard let range = line.range(of: part, range: searchStart..<line.endIndex) else { continue }
            searchStart = range.upperBound
            if let box = try? candidate.boundingBox(for: range)?.boundingBox {
                found.append((line, String(part), box))
            }
        }
    }
    return found
}

func measure(_ url: URL) throws -> [Sample] {
    guard let bitmap = Bitmap(url: url) else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url]) }
    // iPhones draw 3 pixels per point. iPads, and anything wider than 1,300 pixels, draw 2.
    let scale: Double = bitmap.width > 1300 ? 2 : 3
    return try words(in: url).compactMap { line, word, normalized in
        let box = CGRect(
            x: normalized.minX * Double(bitmap.width), y: (1 - normalized.maxY) * Double(bitmap.height),
            width: normalized.width * Double(bitmap.width), height: normalized.height * Double(bitmap.height))
        guard let colors = bitmap.colors(in: box) else { return nil }
        return Sample(
            image: url.deletingPathExtension().lastPathComponent, line: line, word: word,
            x: box.minX / scale, y: box.minY / scale, width: box.width / scale, height: box.height / scale,
            text: colors.text.hex, background: colors.background.hex,
            ratio: (colors.text.contrast(with: colors.background) * 100).rounded() / 100)
    }
}

/// Prints each line with a word under `floor`, worst first, once for all the images it's in.
func report(_ samples: [Sample], floor: Double) {
    // Words without two letters or digits in a row are icons, dots and chevrons.
    let low = samples.filter { $0.ratio < floor && $0.word.contains(#/[A-Za-z0-9]{2,}/#) }
    let lines = Dictionary(grouping: low, by: \.line).values.compactMap { words in
        words.min { $0.ratio < $1.ratio }.map { (worst: $0, images: Set(words.map(\.image)).sorted()) }
    }
    print("\(samples.count) words in \(Set(samples.map(\.image)).count) images.", terminator: " ")
    print("\(lines.count) lines have a word under \(floor):1.")
    for (worst, images) in lines.sorted(by: { $0.worst.ratio < $1.worst.ratio }) {
        let more = images.count > 3 ? ", and \(images.count - 3) more" : ""
        print(
            String(format: "%5.2f", worst.ratio), "\"\(worst.line)\"", "\(worst.text) on \(worst.background),",
            String(format: "%.0f pt tall at (%.0f, %.0f) in", worst.height, worst.x, worst.y),
            images.prefix(3).joined(separator: ", ") + more)
    }
}

var floor = 4.5
var jsonURL: URL?
var paths: [String] = []
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--floor": floor = arguments.popFirst().flatMap(Double.init) ?? floor
    case "--json": jsonURL = arguments.popFirst().map(URL.init(fileURLWithPath:))
    default: paths.append(argument)
    }
}
guard !paths.isEmpty else {
    FileHandle.standardError.write(Data("usage: contrast [--floor 4.5] [--json out.json] <png>...\n".utf8))
    exit(2)
}
let samples = try paths.flatMap { try measure(URL(fileURLWithPath: $0)) }
if let jsonURL {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(samples).write(to: jsonURL)
}
report(samples, floor: floor)
