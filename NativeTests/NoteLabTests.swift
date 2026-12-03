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
    @MainActor func testRealBridgeEditingAndAssets() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdfURL = folder.appendingPathComponent("input.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).writePDF(to: pdfURL) { c in
            c.beginPage(); ("Selectable PDF text" as NSString).draw(at: CGPoint(x: 30, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
        }
        let store = NoteStore(root: folder.appendingPathComponent("notes")); _ = try store.importFile(pdfURL)
        XCTAssertThrowsError(try store.write(["coordinate": Double.nan], folder.appendingPathComponent("bad.json")))
        let importedDocs = try XCTUnwrap(try store.load()["docs"] as? [[String: Any]])
        let sourceID = try XCTUnwrap(importedDocs[0]["id"] as? String)
        let chars = try store.pageText(["id": sourceID, "page": 0])
        XCTAssertTrue(chars.compactMap { $0["text"] as? String }.joined().contains("Selectable PDF text"))
        let output = try PDFOutput(title: "vector")
        let clear = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in }
        try output.append(["width": 595.0,"height": 842.0,"sourcePage": 0,"sourceWidth": 595.0,"sourceHeight": 842.0,"data": clear.pngData()!.base64EncodedString()],source: pdfURL)
        output.finish()
        XCTAssertTrue(PDFDocument(url: output.url)?.string?.contains("Selectable PDF text") == true)
        try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent())
        let editor = EditorController(store: store), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = editor; window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if (try? await editor.web.evaluateJavaScript("window.NoteApp?.ready === true")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let script = #"""
            (async()=>{try{
            const a=window.NoteApp;window.bridgeTrace={initial:JSON.stringify(a.active?.page),zoom:a.active?.zoom};
            if(a.active.page.inks===a.active.page.gaps||a.active.page.inks===a.active.page.excerpts)throw Error('Aliased native arrays');const errors=[],messages=[];a.toast=message=>messages.push(String(message));window.addEventListener('error',e=>errors.push(e.message));
            await a.native('render',{id:a.docs[0].id,page:0});
            a.active.fit();await new Promise(r=>setTimeout(r,150));
            const gesture=(tool,type,y)=>{
                a.setTool(tool);const p=a.active,n=p.sheets.children[0],r=n.getBoundingClientRect(),v=p.viewport.getBoundingClientRect(),z=p.zoom;const start=Math.max(50,Math.min(y,(v.bottom-r.top)/z-60));window.bridgeTrace.viewport=v.toJSON();
                for(const [event,x,dy] of [['pointerdown',80,0],['pointermove',120,40],['pointerup',120,40]]){
                    const px=r.left+x*z,py=r.top+(start+dy)*z;
                    document.elementFromPoint(px,py).dispatchEvent(new PointerEvent(event,{bubbles:true,cancelable:true,pointerId:1,pointerType:type,clientX:px,clientY:py,buttons:event==='pointerup'?0:1,pressure:.7}));
                }
            };
            gesture('笔','pen',150);await new Promise(r=>setTimeout(r,60));
            const inks=a.active.page.inks.length;await new Promise(r=>setTimeout(r,550));
            gesture('留白','touch',250);await new Promise(r=>setTimeout(r,60));
            const gaps=a.active.page.gaps.length;window.bridgeTrace.after=JSON.stringify(a.active.page);window.bridgeTrace.zoom=a.active.zoom;window.bridgeTrace.rect=a.active.sheets.children[0].getBoundingClientRect().toJSON();
            await a.capture(a.active,{x:30,y:5,w:220,h:20,page:0});
            const group=a.clipboard;
            const asset=await a.native('asset',{id:group});
            await a.native('save',{docs:a.docs,groups:a.groups});
            const saved=await a.native('load');
            return {inks,gaps,groupType:typeof group,asset:asset.startsWith('data:image/png;base64,'),saved:saved.docs[0].pages[0].inks.length,errors:[...errors,...messages.filter(m=>/缺少|失败|无效|Error|不可用|不支持/.test(m))],trace:window.bridgeTrace};
            }catch(e){return {fatal:String(e),stack:e.stack,trace:window.bridgeTrace};}})().then(r=>window.bridgeResult=r);true
            """#
        _ = try await editor.web.evaluateJavaScript(script)
        var result: Any?
        let finish = Date().addingTimeInterval(20)
        while Date() < finish {
            result = try? await editor.web.evaluateJavaScript("window.bridgeResult || null")
            if result is [String: Any] { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let info = try XCTUnwrap(result as? [String: Any]); print("REAL_BRIDGE_RESULT",info)
        XCTAssertEqual(info["inks"] as? Int, 1)
        XCTAssertEqual(info["gaps"] as? Int, 1)
        XCTAssertEqual(info["groupType"] as? String, "string")
        XCTAssertEqual(info["asset"] as? Bool, true)
        XCTAssertEqual(info["saved"] as? Int, 1)
        XCTAssertEqual(info["errors"] as? [String], [])
    }
    func testBinaryExportValidationAndCancellation() throws {
        let writer = try PDFFileExport(title: "test")
        XCTAssertThrowsError(try writer.append("not base64!"))
        try writer.append(Data("%PDF-test".utf8).base64EncodedString())
        XCTAssertEqual(writer.count, 9)
        writer.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.url.path))
    }
    @MainActor func testVectorReflowExportThroughRealWASMAndNativeBridge() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).writePDF(to: input) { c in
            c.beginPage()
            for (text,y) in [("VISIBLE_TOP",80.0),("氨基酸知识点",120.0),("SECRET_MIDDLE",350.0),("VISIBLE_BOTTOM",700.0)] {
                (text as NSString).draw(at: CGPoint(x: 40, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            }
            UIColor.red.setFill(); c.cgContext.fill(CGRect(x: 40, y: 170, width: 140, height: 35))
        }
        let sourcePDF = try XCTUnwrap(PDFDocument(url: input))
        print("SOURCE_VECTOR_TEXT",sourcePDF.string ?? "")
        let store = NoteStore(root: folder.appendingPathComponent("notes")); _ = try store.importFile(input)
        let editor = EditorController(store: store), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        window.rootViewController = editor; window.makeKeyAndVisible(); defer { window.isHidden = true }
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if (try? await editor.web.evaluateJavaScript("window.NoteApp?.ready === true")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        _ = try await editor.web.evaluateJavaScript(#"""
            const d=NoteApp.docs[0],p=d.pages[0];
            p.gaps.push({id:crypto.randomUUID(),at:250,height:400,collapsed:false,border:true,exportBorder:true,color:0xff8297a0,borderWidth:.7});
            p.folds.push({id:crypto.randomUUID(),start:740,end:800,closed:true});
            p.texts.push({id:crypto.randomUUID(),x:40,y:325,size:16,color:0xff174256,text:'留白中的中文笔记'});
            p.inks.push({id:crypto.randomUUID(),width:3,color:0xff008040,points:[[40,370,.5],[180,390,1]]});
            true;
            """#)
        let qa = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ExportQA")
        try FileManager.default.createDirectory(at: qa, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: input, to: qa.appendingPathComponent("source-input.pdf"))
        for flow in [1,2] { for landscape in [false,true] {
            let script = "NoteApp.docs[0].flow=\(flow);NoteApp.docs[0].landscape=\(landscape);window.exportResult=null;NoteApp.makePDF(NoteApp.docs[0].id,{share:false}).then(r=>window.exportResult=r).catch(e=>window.exportResult={error:String(e),stack:e.stack});true"
            _ = try await editor.web.evaluateJavaScript(script)
            var result: [String: Any]?
            let timeout = Date().addingTimeInterval(60)
            while Date() < timeout {
                result = (try? await editor.web.evaluateJavaScript("window.exportResult")) as? [String: Any]
                if result != nil { break }; try await Task.sleep(nanoseconds: 100_000_000)
            }
            let info = try XCTUnwrap(result); print("VECTOR_EXPORT_RESULT",flow,landscape,info)
            XCTAssertNil(info["error"], String(describing: info))
            XCTAssertEqual(info["rasterizedPages"] as? Int, 0)
            let url = try XCTUnwrap(editor.lastExportURL), pdf = try XCTUnwrap(PDFDocument(url: url))
            XCTAssertEqual(pdf.pageCount, 2)
            let text = (pdf.string ?? "").filter { !$0.isWhitespace }
            let words = text.filter { $0.isLetter || $0.isNumber }
            XCTAssertTrue(words.contains("VISIBLETOP"), text)
            XCTAssertTrue(words.contains("VISIBLEBOTTOM"), text)
            XCTAssertEqual(text.filter { $0 == "_" }.count, 2)
            XCTAssertEqual(pdf.findString("TOP", withOptions: []).count, 1)
            XCTAssertEqual(pdf.findString("BOTTOM", withOptions: []).count, 1)
            XCTAssertEqual(pdf.findString("氨基酸知识点", withOptions: []).count, 1)
            XCTAssertTrue(text.contains("氨基酸知识点"), text)
            XCTAssertTrue(text.contains("留白中的中文笔记"), text)
            XCTAssertFalse(words.contains("SECRETMIDDLE"), text)
            XCTAssertTrue(pdf.findString("SECRET", withOptions: []).isEmpty)
            let name = "a4-\(flow)-\(landscape)"
            let exported = qa.appendingPathComponent(name + ".pdf")
            if FileManager.default.fileExists(atPath: exported.path) { try FileManager.default.removeItem(at: exported) }
            try FileManager.default.copyItem(at: url, to: exported)
            for index in 0..<pdf.pageCount {
                let page = try XCTUnwrap(pdf.page(at: index)), bounds = page.bounds(for: .mediaBox)
                XCTAssertEqual(bounds.width, landscape ? 841.8898 : 595.2756, accuracy: 0.02)
                XCTAssertEqual(bounds.height, landscape ? 595.2756 : 841.8898, accuracy: 0.02)
                let image = page.thumbnail(of: CGSize(width: 600, height: 850), for: .mediaBox)
                try image.pngData()?.write(to: qa.appendingPathComponent(name + "-\(index).png"))
            }
        } }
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
        XCTAssertEqual(buttonCount, 19)
    }
}

