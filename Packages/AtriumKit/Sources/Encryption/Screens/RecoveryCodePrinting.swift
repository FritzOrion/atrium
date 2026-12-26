import CoreGraphics
import DesignSystem
import Foundation
import Sealing
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
import PDFKit
#endif

/// The printed page: the code and how to use it, nothing else. Paper isn't a screen, so the page has its own
/// sizes, in points, and the system's colors for a light page: black on white.
struct RecoveryCodePage: View {
    let code: RecoveryCode
    let printedAt: Date
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    /// Sizes on paper, in points.
    private enum Paper {
        static let margin: CGFloat = 56
        static let sectionSpacing: CGFloat = 28
        static let lineSpacing: CGFloat = 8
        static let titleSize: CGFloat = 26
        static let headingSize: CGFloat = 15
        static let textSize: CGFloat = 12
        static let groupSize: CGFloat = 30
        static let groupSpacing = CGSize(width: 36, height: 14)
        static let boxPadding: CGFloat = 24
        static let boxRadius: CGFloat = 10
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Paper.sectionSpacing) {
            VStack(alignment: .leading, spacing: Paper.lineSpacing) {
                Text("Atrium recovery code")
                    .font(.system(size: Paper.titleSize, weight: .bold))
                Text("Printed \(printedAt.formatted(printedDate)). A newer code replaces this one.")
                    .font(.system(size: Paper.textSize))
                    .foregroundStyle(.secondary)
            }
            groups
            VStack(alignment: .leading, spacing: Paper.lineSpacing) {
                Text("How to use it")
                    .font(.system(size: Paper.headingSize, weight: .semibold))
                ForEach(Self.steps.indices, id: \.self) { index in
                    Text("\(index + 1). \(Self.steps[index])")
                        .font(.system(size: Paper.textSize))
                }
            }
            Text(
                "Keep this page somewhere safe, away from your devices. With this code and a copy of your synced data, "
                    + "someone could read all of it."
            )
            .font(.system(size: Paper.textSize, weight: .semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
        .padding(Paper.margin)
        .environment(\.colorScheme, .light)
    }

    /// The day it's printed, such as "March 3, 2027", in the page's locale, calendar and time zone.
    private var printedDate: Date.FormatStyle {
        Date.FormatStyle(date: .long, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone)
    }

    /// The 7 groups in two columns, in a box.
    private var groups: some View {
        Grid(
            alignment: .leading,
            horizontalSpacing: Paper.groupSpacing.width,
            verticalSpacing: Paper.groupSpacing.height
        ) {
            ForEach(Array(stride(from: 0, to: RecoveryCode.groupCount, by: 2)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + 2, RecoveryCode.groupCount), id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: Paper.lineSpacing) {
                            Text(index + 1, format: .number)
                                .font(.system(size: Paper.textSize))
                                .foregroundStyle(.secondary)
                            Text(code.groups[index])
                                .font(.system(size: Paper.groupSize, weight: .semibold, design: .monospaced))
                        }
                    }
                }
            }
        }
        .padding(Paper.boxPadding)
        .overlay {
            RoundedRectangle(cornerRadius: Paper.boxRadius).strokeBorder(.secondary, lineWidth: 1)
        }
    }

    private static let steps = [
        "On a new device, open Atrium and choose “Yes, I have”.",
        "If your key doesn't arrive through iCloud Keychain, choose “Use my recovery code”.",
        "Type the 28 characters above. Capitals, spaces and dashes don't matter.",
    ]
}

/// Prints the recovery code on one page. The page exists only in memory: Atrium never saves it to a file.
@MainActor
enum RecoveryCodePrinter {
    static func print(_ code: RecoveryCode) {
        guard let pdf = pdf(of: RecoveryCodePage(code: code, printedAt: .now)) else { return }
        #if os(iOS)
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = "Atrium recovery code"
        controller.printInfo = info
        controller.printingItem = pdf
        controller.present(animated: true)
        #else
        guard let document = PDFDocument(data: pdf) else { return }
        let info = NSPrintInfo.shared
        info.jobDisposition = .spool
        let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true)
        operation?.jobTitle = "Atrium recovery code"
        if let window = NSApp.keyWindow {
            operation?.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation?.run()
        }
        #endif
    }

    /// The page size: US Letter where the system measures in inches and feet, A4 elsewhere. Either prints well
    /// on the other, since printing scales it to fit.
    private static var pageSize: CGSize {
        Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// One PDF page of `page`, in memory.
    private static func pdf(of page: some View) -> Data? {
        let size = pageSize
        let renderer = ImageRenderer(content: page.frame(width: size.width, height: size.height))
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard
            let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }
        renderer.render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
