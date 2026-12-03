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
    func testNativePDFAndConnectedBundleRoundTripForksGraph() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("fixture.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: source) { context in context.beginPage(); ("Real PDF input" as NSString).draw(at: CGPoint(x: 40, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 20)]) }
        let store = NoteStore(root: folder.appendingPathComponent("notes"))
        _ = try store.importFile(source); let imported = try store.importFile(source)
        var docs = try XCTUnwrap(imported["docs"] as? [[String: Any]])
        let sourceID = try XCTUnwrap(docs[0]["id"] as? String), targetID = try XCTUnwrap(docs[1]["id"] as? String), groupID = UUID().uuidString
        var sourcePages = try XCTUnwrap(docs[0]["pages"] as? [[String: Any]])
        sourcePages[0]["anchors"] = [["group": groupID, "x": 40, "y": 50, "w": 200, "h": 100, "right": true, "color": 0xff4385e8 as UInt32]]
        docs[0]["pages"] = sourcePages
        var targetPages = try XCTUnwrap(docs[1]["pages"] as? [[String: Any]])
        targetPages[0]["excerpts"] = [["id": UUID().uuidString, "group": groupID, "x": 20, "y": 200, "w": 200, "h": 100, "title": "", "gap": "", "image": "", "live": true]]
        docs[1]["pages"] = targetPages
        let group: [String: Any] = ["id": groupID, "source": sourceID, "page": 0, "title": ""]
        let preview = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { c in UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 20, height: 10)) }
        try store.writeAsset(["id": groupID, "data": "data:image/png;base64," + preview.pngData()!.base64EncodedString()])
        try store.save(["docs": docs, "groups": [group]])
        XCTAssertTrue(try store.render(["id": sourceID, "page": 0]).hasPrefix("data:image/png;base64,"))
        let bundle = try store.exportBundle(["id": targetID, "connected": true]); defer { try? FileManager.default.removeItem(at: bundle) }
        let restored = try store.importFile(bundle), all = try XCTUnwrap(restored["docs"] as? [[String: Any]])
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(Set(all.compactMap { $0["id"] as? String }).count, 4)
        let freshID = try XCTUnwrap(restored["imported"] as? String); XCTAssertNotEqual(freshID, targetID)
        let target = try XCTUnwrap(all.first { $0["id"] as? String == freshID }), pages = try XCTUnwrap(target["pages"] as? [[String: Any]])
        let excerpts = try XCTUnwrap(pages[0]["excerpts"] as? [[String: Any]]), freshGroup = try XCTUnwrap(excerpts[0]["group"] as? String)
        XCTAssertNotEqual(freshGroup, groupID)
        let groups = try XCTUnwrap(restored["groups"] as? [[String: Any]]), newGroup = try XCTUnwrap(groups.first { $0["id"] as? String == freshGroup })
        XCTAssertNotEqual(newGroup["source"] as? String, sourceID)
        XCTAssertTrue(all.contains { $0["id"] as? String == newGroup["source"] as? String })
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
        let buttonCount = (try? await editor.web.evaluateJavaScript("document.querySelectorAll('#tools button').length")) as? Int ?? 0
        XCTAssertEqual(buttonCount, 17)
    }
}

