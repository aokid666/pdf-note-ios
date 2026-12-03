import XCTest
import UIKit
import PDFKit
import WebKit
@testable import NoteLab

final class NoteLabTests: XCTestCase {
    func testA4OutputDimensionsAndOrientation() throws {
        let output = try PDFOutput(title: "layout-test")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 40, width: 40, height: 40))
        }
        try output.append(["width": 595.2756, "height": 841.8898, "data": "data:image/png;base64," + image.pngData()!.base64EncodedString()])
        output.finish(); let pdf = try XCTUnwrap(PDFDocument(url: output.url)); XCTAssertEqual(pdf.pageCount, 1)
        let page = try XCTUnwrap(pdf.page(at: 0)); XCTAssertEqual(page.bounds(for: .mediaBox).width, 595.2756, accuracy: 0.02)
        XCTAssertEqual(page.bounds(for: .mediaBox).height, 841.8898, accuracy: 0.02)
        try FileManager.default.removeItem(at: output.url.deletingLastPathComponent())
    }
    func testRejectInvalidAssetIdentifier() {
        XCTAssertThrowsError(try uuid("../private")); XCTAssertThrowsError(try uuid(""))
        XCTAssertNoThrow(try uuid(UUID().uuidString))
    }
    @MainActor func testBundledEditorLoads() async throws {
        let editor = EditorController(); _ = editor.view
        let deadline = Date().addingTimeInterval(10)
        var ready = false
        while Date() < deadline {
            ready = (try? await editor.web.evaluateJavaScript("window.NoteApp?.ready === true")) as? Bool ?? false
            if ready { break }; try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(ready)
        XCTAssertEqual((try? await editor.web.evaluateJavaScript("document.querySelectorAll('#tools button').length")) as? Int ?? 0, 17)
    }
}
