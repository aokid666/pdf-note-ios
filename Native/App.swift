// SPDX-License-Identifier: GPL-2.0-or-later
import UIKit
import WebKit
import PDFKit
import UniformTypeIdentifiers
import ZIPFoundation

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = EditorController(); window.makeKeyAndVisible(); self.window = window
        return true
    }
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard let editor = window?.rootViewController as? EditorController else { return false }
        editor.openExternal(url); return true
    }
}

struct NoteError: LocalizedError { let message: String; var errorDescription: String? { message } }
func require(_ condition: Bool, _ message: String) throws { if !condition { throw NoteError(message: message) } }
func uuid(_ value: String) throws -> String { try require(UUID(uuidString: value) != nil, "无效文件标识"); return value }

final class EditorController: UIViewController, WKScriptMessageHandlerWithReply, UIDocumentPickerDelegate, WKNavigationDelegate {
    var web: WKWebView!
    let store: NoteStore
    init(store: NoteStore = NoteStore()) { self.store = store; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }
    private var pickerReply: ((Any?, String?) -> Void)?
    private var pendingURL: URL?
    private let worker = DispatchQueue(label: "io.pdfnotelab.ios.files", qos: .userInitiated)
    private var pdfWriters: [String: PDFOutput] = [:]
    private var binaryWriters: [String: PDFFileExport] = [:] // accessed only on worker
    var lastExportURL: URL?
    override func loadView() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self; web.scrollView.isScrollEnabled = false
        web.scrollView.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        view = web
        guard let folder = Bundle.main.url(forResource: "Web", withExtension: nil) else { fatalError("Missing bundled editor") }
        web.loadFileURL(folder.appendingPathComponent("index.html"), allowingReadAccessTo: folder)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.isFileURL == true ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { if let url = pendingURL { pendingURL = nil; openExternal(url) } }
    func openExternal(_ url: URL) {
        guard isViewLoaded else { pendingURL = url; _ = view; return }
        worker.async { [weak self] in
            guard let self else { return }
            do { _ = try store.importFile(url); DispatchQueue.main.async { self.web.reload() } }
            catch { DispatchQueue.main.async { self.showError(error) } }
        }
    }
    func showError(_ error: Error) { let alert = UIAlertController(title: "未完成操作", message: error.localizedDescription, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "知道了", style: .default)); present(alert, animated: true) }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let action = body["action"] as? String else { replyHandler(nil, "无效调用"); return }
        let args = body["args"] as? [String: Any] ?? [:]
        if action == "copyText" { UIPasteboard.general.string = args["text"] as? String ?? ""; replyHandler(true, nil); return }
        if ["beginPDFFile", "appendPDFBytes", "finishPDFFile", "cancelPDFFile"].contains(action) {
            worker.async { [weak self] in
                guard let self else { return }
                do {
                    if action == "beginPDFFile" {
                        let token = UUID().uuidString
                        binaryWriters[token] = try PDFFileExport(title: args["title"] as? String ?? "笔记")
                        DispatchQueue.main.async { replyHandler(token, nil) }; return
                    }
                    guard let token = args["token"] as? String, let writer = binaryWriters[token] else { throw NoteError(message: "导出会话不存在") }
                    if action == "appendPDFBytes" {
                        try writer.append(args["data"] as? String ?? "")
                        DispatchQueue.main.async { replyHandler(true, nil) }; return
                    }
                    binaryWriters.removeValue(forKey: token)
                    if action == "cancelPDFFile" { writer.cancel(); DispatchQueue.main.async { replyHandler(true, nil) }; return }
                    try writer.finish()
                    guard let pdf = PDFDocument(url: writer.url), !pdf.isLocked, pdf.pageCount > 0 else { writer.cancel(); throw NoteError(message: "导出的 PDF 无法通过独立读取检查") }
                    let pages = pdf.pageCount, bytes = writer.count
                    DispatchQueue.main.async { self.lastExportURL = writer.url; if args["share"] as? Bool != false { self.share(writer.url) }; replyHandler(["pages": pages, "bytes": bytes], nil) }
                } catch { DispatchQueue.main.async { replyHandler(nil, error.localizedDescription) } }
            }; return
        }
        if action == "import" {
            guard pickerReply == nil else { replyHandler(nil, "文件选择器已打开"); return }
            pickerReply = replyHandler
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .zip, .data], asCopy: true)
            picker.delegate = self; picker.allowsMultipleSelection = false; present(picker, animated: true); return
        }
        if ["beginPDF", "appendPDF", "finishPDF", "cancelPDF"].contains(action) {
            do {
                if action == "beginPDF" { let token = UUID().uuidString; pdfWriters[token] = try PDFOutput(title: args["title"] as? String ?? "笔记"); replyHandler(token, nil); return }
                let token = args["token"] as? String ?? ""; guard let writer = pdfWriters[token] else { throw NoteError(message: "导出会话不存在") }
                if action == "appendPDF" {
                    let source = try (args["sourceID"] as? String).map { try store.document($0).appendingPathComponent("document.pdf") }
                    try writer.append(args, source: source); replyHandler(true, nil)
                }
                else { pdfWriters.removeValue(forKey: token); if action == "finishPDF" { writer.finish(); share(writer.url); replyHandler(true, nil) } else { writer.cancel(); replyHandler(true, nil) } }
            } catch { replyHandler(nil, error.localizedDescription) }; return
        }
        worker.async { [weak self] in
            guard let self else { return }
            do {
                var result: Any = true
                switch action {
                case "load": result = try store.load()
                case "save": try store.save(args)
                case "render": result = try store.render(args)
                case "pageText": result = try store.pageText(args)
                case "readPDFBytes": result = try store.readPDFBytes(args)
                case "pdfEngine":
                    guard let folder = Bundle.main.url(forResource: "Web", withExtension: nil) else { throw NoteError(message: "缺少离线 PDF 引擎") }
                    result = try Data(contentsOf: folder.appendingPathComponent("pdf-engine.wasm")).base64EncodedString()
                case "license":
                    guard let folder = Bundle.main.url(forResource: "Web", withExtension: nil) else { throw NoteError(message: "缺少许可证") }
                    let name = ["AGPL": "AGPL-3.0.txt", "GPL": "GPL-2.0.txt", "ZIPFoundation": "ZIPFoundation-MIT.txt"][args["kind"] as? String ?? "AGPL"] ?? "AGPL-3.0.txt"
                    result = try String(contentsOf: folder.appendingPathComponent("licenses/" + name), encoding: .utf8)
                case "asset": result = try store.asset(args)
                case "writeAsset": try store.writeAsset(args)
                case "feedback":
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ios-feedback-" + UUID().uuidString + ".json")
                    try store.write(args, url)
                    DispatchQueue.main.async { self.share(url); replyHandler(true, nil) }; return
                case "exportBundle":
                    let url = try store.exportBundle(args)
                    DispatchQueue.main.async { self.share(url); replyHandler(true, nil) }; return
                default: throw NoteError(message: "不支持的原生操作")
                }
                DispatchQueue.main.async { replyHandler(result, nil) }
            } catch { DispatchQueue.main.async { replyHandler(nil, error.localizedDescription) } }
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { pickerReply?(nil, nil); pickerReply = nil }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let reply = pickerReply; pickerReply = nil
        guard let url = urls.first else { reply?(nil, nil); return }
        worker.async { [weak self] in guard let self else { return }; do { let result = try store.importFile(url); DispatchQueue.main.async { reply?(result, nil) } } catch { DispatchQueue.main.async { reply?(nil, error.localizedDescription) } } }
    }
    func share(_ url: URL) {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.maxX - 40, y: view.safeAreaInsets.top + 40, width: 1, height: 1)
        present(sheet, animated: true)
    }
}

final class PDFFileExport {
    let url: URL
    private var handle: FileHandle?
    private(set) var count = 0
    init(title: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
        url = folder.appendingPathComponent(safe + "-笔记.pdf")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }
    func append(_ encoded: String) throws {
        guard let handle, encoded.count <= 1_500_000, let data = Data(base64Encoded: encoded) else { throw NoteError(message: "无效 PDF 数据分段") }
        try require(count + data.count <= 1_073_741_824, "导出文件超过容量限制")
        try handle.write(contentsOf: data); count += data.count
    }
    func finish() throws { try handle?.synchronize(); try handle?.close(); handle = nil }
    func cancel() { try? finish(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    deinit { try? handle?.close() }
}

final class PDFOutput {
    let url: URL; private var context: CGContext?; private var pages = 0
    init(title: String) throws {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent(safe + "-笔记.pdf")
        guard let consumer = CGDataConsumer(url: url as CFURL), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw NoteError(message: "无法创建 PDF") }
        self.context = context
    }
    func append(_ args: [String: Any], source: URL? = nil) throws {
        guard let context, let w = args["width"] as? Double, let h = args["height"] as? Double, let string = args["data"] as? String else { throw NoteError(message: "无效导出页面") }
        try require(w.isFinite && h.isFinite && w > 0 && h > 0, "无效导出尺寸")
        guard let data = Data(base64Encoded: String(string.split(separator: ",", maxSplits: 1).last ?? "")), let image = UIImage(data: data)?.cgImage else { throw NoteError(message: "无效导出图像") }
        var box = CGRect(x: 0, y: 0, width: w, height: h)
        let mediaBox = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox as String: mediaBox] as CFDictionary)
        if let source {
            guard let index = args["sourcePage"] as? Int, let pdf = CGPDFDocument(source as CFURL), let page = pdf.page(at: index+1),
                  let sw = args["sourceWidth"] as? Double, let sh = args["sourceHeight"] as? Double else { context.endPDFPage(); throw NoteError(message: "无法导出原 PDF 页面") }
            let left = args["left"] as? Double ?? 0, top = args["top"] as? Double ?? 0
            context.setFillColor(UIColor.white.cgColor); context.fill(box)
            context.saveGState()
            let target = CGRect(x: left, y: h-top-sh, width: sw, height: sh)
            context.clip(to: target)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page); context.restoreGState()
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); context.endPDFPage(); pages += 1
    }
    func finish() { context?.closePDF(); context = nil }
    func cancel() { finish(); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    deinit { context?.closePDF() }
}

final class NoteStore {
    let root: URL; let fm = FileManager.default
    init(root location: URL? = nil) { root = location ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NoteLab"); try? fm.createDirectory(at: root, withIntermediateDirectories: true) }
    var database: URL { root.appendingPathComponent("workspace.json") }
    func json(_ url: URL) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:] }
    func write(_ value: Any, _ url: URL) throws { try require(JSONSerialization.isValidJSONObject(value), "笔记包含无效坐标，已保留上次保存的数据"); try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: url, options: .atomic) }
    func document(_ id: String) throws -> URL { root.appendingPathComponent("documents").appendingPathComponent(try uuid(id)) }
    func image(_ id: String) throws -> URL { root.appendingPathComponent("region-links").appendingPathComponent(try uuid(id) + ".png") }
    func load() throws -> [String: Any] { fm.fileExists(atPath: database.path) ? try json(database) : ["docs": [], "groups": []] }
    func save(_ args: [String: Any]) throws {
        guard let docs = args["docs"] as? [[String: Any]], let groups = args["groups"] as? [[String: Any]] else { throw NoteError(message: "无效笔记数据") }
        for doc in docs { guard let id = doc["id"] as? String else { throw NoteError(message: "缺少笔记标识") }; _ = try document(id) }
        try write(["docs": docs, "groups": groups], database)
    }
    func readPDFBytes(_ args: [String: Any]) throws -> [String: Any] {
        guard let id = args["id"] as? String, let offset = args["offset"] as? Int, let length = args["length"] as? Int else { throw NoteError(message: "无效 PDF 读取请求") }
        try require(offset >= 0 && length > 0 && length <= 524288, "无效 PDF 分段范围")
        let url = try document(id).appendingPathComponent("document.pdf")
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try require(size <= 268_435_456, "当前离线导出引擎支持单份源 PDF 不超过 256 MB")
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset)); let bytes = try handle.read(upToCount: length) ?? Data()
        return ["data": bytes.base64EncodedString(), "size": size]
    }
    func render(_ args: [String: Any]) throws -> String {
        guard let id = args["id"] as? String, let index = args["page"] as? Int else { throw NoteError(message: "无效页面请求") }
        let url = try document(id).appendingPathComponent("document.pdf")
        guard let pdf = PDFDocument(url: url), index >= 0, index < pdf.pageCount, let page = pdf.page(at: index) else { throw NoteError(message: "无法读取 PDF 页面，可能已加密") }
        let bounds = page.bounds(for: .cropBox), desired = CGFloat(args["factor"] as? Double ?? 1.5)
        let scale = min(max(0.1, desired), sqrt(4_000_000 / max(1, bounds.width * bounds.height)), 8192 / max(bounds.width, bounds.height))
        let image = page.thumbnail(of: CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale)), for: .cropBox)
        guard let data = image.pngData() else { throw NoteError(message: "PDF 图像编码失败") }; return "data:image/png;base64," + data.base64EncodedString()
    }
    func asset(_ args: [String: Any]) throws -> String { guard let id = args["id"] as? String else { throw NoteError(message: "缺少图像标识") }; return "data:image/png;base64," + (try Data(contentsOf: image(id))).base64EncodedString() }
    func pageText(_ args: [String: Any]) throws -> [[String: Any]] {
        guard let id = args["id"] as? String, let index = args["page"] as? Int,
              let pdf = PDFDocument(url: try document(id).appendingPathComponent("document.pdf")),
              let page = pdf.page(at: index), let ref = page.pageRef, let string = page.string else { return [] }
        let bounds = page.bounds(for: .cropBox), text = string as NSString
        let transform = ref.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: bounds.size), rotate: 0, preserveAspectRatio: true)
        var result = [[String: Any]]()
        for i in 0..<min(page.numberOfCharacters, text.length) {
            var r = page.characterBounds(at: i).applying(transform)
            if r.isNull || r.isInfinite || r.width <= 0 || r.height <= 0 {
                let previous = result.last
                let x = (previous?["x"] as? CGFloat ?? 0) + (previous?["w"] as? CGFloat ?? 0)
                let y = previous?["y"] as? CGFloat ?? 0, h = previous?["h"] as? CGFloat ?? 10
                r = CGRect(x: x, y: bounds.height-y-h, width: max(1,h/4), height: h)
            }
            result.append(["text": text.substring(with: NSRange(location: i, length: 1)), "x": r.minX, "y": bounds.height-r.maxY, "w": r.width, "h": r.height])
        }
        return result
    }
    func writeAsset(_ args: [String: Any]) throws { guard let id = args["id"] as? String, let encoded = args["data"] as? String, let data = Data(base64Encoded: String(encoded.split(separator: ",", maxSplits: 1).last ?? "")), data.count < 32_000_000, UIImage(data: data) != nil else { throw NoteError(message: "无效摘录图像") }; let url = try image(id); try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: url, options: .atomic) }
    func blankPage(_ size: CGSize) -> [String: Any] { ["w": size.width, "h": size.height, "left": 0, "right": 0, "top": 0, "bottom": 0, "paper": 1, "paperColor": 0xffd2dfe4 as UInt32, "spacing": 18, "paperWidth": 0.45, "gaps": [], "folds": [], "inks": [], "texts": [], "anchors": [], "excerpts": []] }
    func importFile(_ url: URL) throws -> [String: Any] {
        let accessed = url.startAccessingSecurityScopedResource(); defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try require(size < 1_000_000_000, "文件超过容量限制")
        let prefix = try FileHandle(forReadingFrom: url); let magic = try prefix.read(upToCount: 4); try prefix.close()
        if magic == Data([0x50,0x4b,0x03,0x04]) { return try importBundle(url) }
        guard magic == Data("%PDF".utf8), let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0, pdf.pageCount <= 5000 else { throw NoteError(message: "请选择未加密的 PDF 或安卓笔记包") }
        let id = UUID().uuidString; let folder = try document(id); try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try fm.copyItem(at: url, to: folder.appendingPathComponent("document.pdf"))
            let pages = try (0..<pdf.pageCount).map { index -> [String: Any] in guard let page = pdf.page(at: index) else { throw NoteError(message: "页面损坏") }; let bounds = page.bounds(for: .cropBox); try require(bounds.width > 0 && bounds.height > 0 && bounds.width <= 20000 && bounds.height <= 20000, "页面过大"); return blankPage(bounds.size) }
            var state = try load(), docs = state["docs"] as? [[String: Any]] ?? []
            docs.append(["format": "pdf-note-tablet", "version": 2, "id": id, "title": url.lastPathComponent, "page": 0, "flow": 0, "landscape": false, "pages": pages]); state["docs"] = docs; try write(state, database); state["imported"] = id; return state
        } catch { try? fm.removeItem(at: folder); throw error }
    }
    func importBundle(_ url: URL) throws -> [String: Any] {
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); try fm.createDirectory(at: staging, withIntermediateDirectories: true); defer { try? fm.removeItem(at: staging) }
        let archive = try Archive(url: url, accessMode: .read)
        let pattern = #"^(project\.json|document\.pdf|sources/[a-fA-F0-9-]{36}/(project\.json|document\.pdf)|links/[a-fA-F0-9-]{36}/(group\.json|preview\.png)|images/[a-fA-F0-9-]{36}\.png)$"#
        var paths = Set<String>(), total: UInt64 = 0
        for entry in archive {
            if entry.type == .directory { continue }
            try require(entry.type == .file && entry.path.range(of: pattern, options: .regularExpression) != nil && paths.insert(entry.path).inserted, "笔记包包含不支持的路径或重复文件")
            total += UInt64(entry.uncompressedSize); try require(paths.count <= 2000 && total <= 1_073_741_824 && entry.uncompressedSize <= 536_870_912, "解压容量超过限制")
        }
        try fm.unzipItem(at: url, to: staging)
        var docs = [try json(staging.appendingPathComponent("project.json"))]
        let sources = staging.appendingPathComponent("sources"), links = staging.appendingPathComponent("links")
        for folder in (try? fm.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)) ?? [] { docs.append(try json(folder.appendingPathComponent("project.json"))) }
        var groups = [[String: Any]](); for folder in (try? fm.contentsOfDirectory(at: links, includingPropertiesForKeys: nil)) ?? [] { groups.append(try json(folder.appendingPathComponent("group.json"))) }
        var docMap = [String: String](), groupMap = [String: String](), imageMap = [String: String]()
        for doc in docs { guard let old = doc["id"] as? String, doc["format"] as? String == "pdf-note-tablet", let version = doc["version"] as? Int, (1...2).contains(version), let pages = doc["pages"] as? [[String: Any]], !pages.isEmpty, pages.count <= 5000 else { throw NoteError(message: "无效笔记数据") }; _ = try uuid(old); try require(docMap[old] == nil, "重复笔记标识"); docMap[old] = UUID().uuidString }
        for group in groups { guard let old = group["id"] as? String, let source = group["source"] as? String else { throw NoteError(message: "关联数据损坏") }; _ = try uuid(old); _ = try uuid(source); groupMap[old] = UUID().uuidString }
        for file in (try? fm.contentsOfDirectory(at: staging.appendingPathComponent("images"), includingPropertiesForKeys: nil)) ?? [] { let old = try uuid(file.deletingPathExtension().lastPathComponent); imageMap[old] = UUID().uuidString }
        var created = [URL](); do {
            for index in docs.indices {
                let old = docs[index]["id"] as! String, fresh = docMap[old]!; var pages = docs[index]["pages"] as! [[String: Any]]
                for p in pages.indices {
                    var anchors = pages[p]["anchors"] as? [[String: Any]] ?? []; anchors = anchors.compactMap { value in var a = value; guard let group = a["group"] as? String, let new = groupMap[group] else { return nil }; a["group"] = new; return a }; pages[p]["anchors"] = anchors
                    var excerpts = pages[p]["excerpts"] as? [[String: Any]] ?? []
                    for e in excerpts.indices { if let group = excerpts[e]["group"] as? String, let new = groupMap[group] { excerpts[e]["group"] = new } else { excerpts[e]["live"] = false }; excerpts[e]["id"] = UUID().uuidString; if let image = excerpts[e]["image"] as? String, !image.isEmpty { guard let new = imageMap[image] else { throw NoteError(message: "缺少静态摘录图像") }; excerpts[e]["image"] = new } }
                    pages[p]["excerpts"] = excerpts
                }
                docs[index]["id"] = fresh; docs[index]["pages"] = pages
                let originalPDF = index == 0 ? staging.appendingPathComponent("document.pdf") : sources.appendingPathComponent(old).appendingPathComponent("document.pdf")
                guard let pdf = PDFDocument(url: originalPDF), !pdf.isLocked, pdf.pageCount == pages.count else { throw NoteError(message: "笔记与 PDF 页数不匹配") }
                let folder = try document(fresh); try fm.createDirectory(at: folder, withIntermediateDirectories: true); created.append(folder); try fm.copyItem(at: originalPDF, to: folder.appendingPathComponent("document.pdf"))
            }
            for g in groups.indices { let old = groups[g]["id"] as! String; groups[g]["id"] = groupMap[old]!; if let source = groups[g]["source"] as? String { groups[g]["source"] = docMap[source] ?? source }; let destination = try image(groupMap[old]!); try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: links.appendingPathComponent(old).appendingPathComponent("preview.png"), to: destination); created.append(destination) }
            for (old, new) in imageMap { let destination = try image(new); try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: staging.appendingPathComponent("images").appendingPathComponent(old + ".png"), to: destination); created.append(destination) }
            var state = try load(); state["docs"] = (state["docs"] as? [[String: Any]] ?? []) + docs; state["groups"] = (state["groups"] as? [[String: Any]] ?? []) + groups; try write(state, database); state["imported"] = docs[0]["id"]; return state
        } catch { for url in created { try? fm.removeItem(at: url) }; throw error }
    }
    func exportBundle(_ args: [String: Any]) throws -> URL {
        guard let id = args["id"] as? String else { throw NoteError(message: "缺少笔记标识") }; let state = try load(), all = state["docs"] as? [[String: Any]] ?? [], allGroups = state["groups"] as? [[String: Any]] ?? []
        guard let rootDoc = all.first(where: { $0["id"] as? String == id }) else { throw NoteError(message: "笔记不存在") }
        func groupsIn(_ doc: [String: Any]) -> Set<String> { var ids = Set<String>(); for page in doc["pages"] as? [[String: Any]] ?? [] { for key in ["anchors", "excerpts"] { for item in page[key] as? [[String: Any]] ?? [] { if let group = item["group"] as? String { ids.insert(group) } } } }; return ids }
        var docs = [rootDoc], ids = groupsIn(rootDoc)
        if args["connected"] as? Bool != false { var changed = true; while changed { changed = false; for doc in all where !docs.contains(where: { $0["id"] as? String == doc["id"] as? String }) { if !ids.isDisjoint(with: groupsIn(doc)) { docs.append(doc); ids.formUnion(groupsIn(doc)); changed = true } } } }
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        for (index, doc) in docs.enumerated() { let docID = doc["id"] as! String, folder = index == 0 ? staging : staging.appendingPathComponent("sources").appendingPathComponent(docID); try fm.createDirectory(at: folder, withIntermediateDirectories: true); try write(doc, folder.appendingPathComponent("project.json")); try fm.copyItem(at: document(docID).appendingPathComponent("document.pdf"), to: folder.appendingPathComponent("document.pdf")); for page in doc["pages"] as? [[String: Any]] ?? [] { for excerpt in page["excerpts"] as? [[String: Any]] ?? [] { if let imageID = excerpt["image"] as? String, !imageID.isEmpty { let destination = staging.appendingPathComponent("images").appendingPathComponent(imageID + ".png"); try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true); if !fm.fileExists(atPath: destination.path) { try fm.copyItem(at: image(imageID), to: destination) } } } } }
        for group in allGroups { if let groupID = group["id"] as? String, ids.contains(groupID) { let folder = staging.appendingPathComponent("links").appendingPathComponent(groupID); try fm.createDirectory(at: folder, withIntermediateDirectories: true); try write(group, folder.appendingPathComponent("group.json")); try fm.copyItem(at: image(groupID), to: folder.appendingPathComponent("preview.png")) } }
        let destination = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xapnote"); try fm.zipItem(at: staging, to: destination, shouldKeepParent: false, compressionMethod: .deflate); return destination
    }
}

