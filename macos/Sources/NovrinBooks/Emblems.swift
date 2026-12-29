import NovrinUI
import SwiftUI

extension Emblem {
    /// The app itself: an open book, clear at 16 pixels too.
    static let app = Emblem(light: 0xA5BDFF, middle: 0x3554D1, dark: 0x16206B, body: circle, marks: [
        .init("M120 88c-16-12-36-16-58-14v78c22-2 42 2 58 14 16-12 36-16 58-14V74c-22-2-42 2-58 14Z", stroke: 14), .init("M120 90v74", stroke: 12),
    ])
    static let marks = Emblem(light: 0xFFE3A8, middle: 0xD26A1D, dark: 0x5E1F0A, body: folded, marks: [.init("M74 98h92", stroke: 13), .init("M74 126h92", stroke: 13, opacity: 0.75), .init("M74 154h54", stroke: 13)])
    static let reading = Emblem(light: 0xB8FFF2, middle: 0x1F9C90, dark: 0x0A4650, body: drop, marks: [.init("M120 92v36l22 16", stroke: 14)])
}
enum Section: String, CaseIterable, Identifiable {
    case shelf, marks, reading, settings
    var id: String { rawValue }
    var title: String { switch self { case .shelf: "Books"; case .marks: "Highlights"; case .reading: "Reading"; case .settings: "Settings" } }
    var emblem: Emblem { switch self { case .shelf: .app; case .marks: .marks; case .reading: .reading; case .settings: .settings } }
    var palette: Palette { switch self { case .shelf: .indigo; case .marks: .orange; case .reading: .teal; case .settings: .violet } }
}
