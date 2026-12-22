// 数据层自测：用临时目录和单独的剪贴板，不碰真实数据。./test.sh 运行
import AppKit

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    print(ok ? "  通过" : "✗ 失败 (第 \(line) 行)", what)
    if !ok { failures += 1 }
}
func capture(_ pb: NSPasteboard) -> Clip? { if case .clip(let c) = Capture.read(pb) { return Capture.finish(c) } else { return nil } }

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dudupaste-test-\(UUID().uuidString)")
let pb = NSPasteboard(name: .init("dudupaste-test-\(UUID().uuidString)"))
func blobCount() -> Int { try! FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("blobs").path).count }

print("识别类型")
for (s, k) in [("https://example.com/a?b=1", Kind.link), (" https://example.com \n", .link), ("oo.example.xyz", .text), ("#FF8800", .color), ("#fff", .color),
               ("rgb(1, 2, 3)", .color), ("rgb(1, 2, 300)", .text), ("#hello", .text), ("解压密码：https://x.tv", .text), ("看 https://x.tv", .text), ("https://", .text)] {
    check(Capture.classify(s) == k, "\(s.debugDescription) → \(k.name)")
}

print("读写剪贴板")
var store = try Store(dir: dir)
pb.clearContents(); check({ if case .empty = Capture.read(pb) { true } else { false } }(), "空剪贴板")
pb.clearContents(); pb.setString("密码", forType: .string); pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
check(capture(pb) == nil, "密码管理器标记的内容不记录")
pb.clearContents(); pb.setString("  \n", forType: .string); check(capture(pb) == nil, "纯空白不记录")

let rtf = NSAttributedString(string: "粗体 bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 20)]).rtf(from: NSRange(location: 0, length: 7), documentAttributes: [:])!
pb.clearContents(); pb.setString("粗体 bold", forType: .string); pb.setData(rtf, forType: .rtf)
let richID = try store.add(capture(pb)!)
var item = try store.item(richID)!
check(item.count == 7 && item.kind == .text, "富文本：字符数")
Capture.write(item, types: store.types(of: item), plain: false, to: pb)
check(pb.data(forType: .rtf) == rtf && pb.string(forType: .string) == "粗体 bold", "富文本原样写回")
check(capture(pb) == nil, "自己写回的内容不会再记录一次")
Capture.write(item, types: store.types(of: item), plain: true, to: pb)
check(pb.data(forType: .rtf) == nil && pb.string(forType: .string) == "粗体 bold", "纯文本粘贴去掉格式")

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
pb.clearContents(); pb.setData(rep.tiffRepresentation!, forType: .tiff)
item = try store.item(store.add(capture(pb)!))!
check(item.kind == .image && item.width == 40 && item.height == 30, "图片尺寸")
Capture.write(item, types: store.types(of: item), plain: false, to: pb)
check(pb.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }?.pixelsWide == 40, "图片写回")

let files = ["甲.txt", "b c.txt"].map { dir.appendingPathComponent($0) }
for f in files { try Data("x".utf8).write(to: f) }
pb.clearContents(); pb.writeObjects(files as [NSURL])
item = try store.item(store.add(capture(pb)!))!
check(item.kind == .file && item.count == 2 && item.paths.last?.hasSuffix("b c.txt") == true, "多个文件")
Capture.write(item, types: [:], plain: false, to: pb)
check((pb.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.lastPathComponent) == files.map(\.lastPathComponent), "文件写回")
check(capture(pb) == nil, "写回的文件不会再记录")
for f in files { try FileManager.default.removeItem(at: f) }
check(!Capture.write(item, types: [:], plain: false, to: pb), "文件已删除时报告失败")

print("同一内容只留一条")
try store.clearHistory()
func image(_ type: NSBitmapImageRep.FileType, _ color: NSColor) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); color.setFill(); NSRect(x: 0, y: 0, width: 20, height: 20).fill()
    return r.representation(using: type, properties: [:])!
}
func addAll(_ clips: [Clip]) -> [Item] { try! store.clearHistory(); for c in clips { try! store.add(c) }; return try! store.items(in: "history") }
var got = addAll([Capture.text("一行"), Capture.text("别的"), Capture.text("一行\n")])
check(got.map(\.text) == ["一行\n", "别的"] && got[0].count == 3, "只差末尾换行：推到最前，留最近的版本")
check(addAll([Capture.text("a\nb"), Capture.text("a\r\nb\r\n")]).count == 1, "Windows 换行符")
check(addAll([Capture.text("a b"), Capture.text("ab"), Capture.text("A b")]).count == 3, "内容真不一样的不合并")
func picture(_ d: Data, _ t: NSPasteboard.PasteboardType) -> Clip { Capture.finish(Clip(kind: .image, types: [t.rawValue: d]))! }
check(addAll([picture(image(.png, .red), .png), picture(image(.tiff, .red), .tiff)]).count == 1, "同一张图，PNG 和 TIFF")
check(addAll([picture(image(.png, .red), .png), picture(image(.png, .blue), .png)]).count == 2, "不同的图")
func file(_ s: String) -> Clip { Capture.finish(Clip(kind: .file, text: s, count: 2))! }
got = addAll([file("/a\n/bin"), file("/bin\n/a")])
check(got.count == 1 && got[0].blob.isEmpty && got[0].missing == ["/a"], "同一批文件；只记路径，能看出哪个没了")

print("去重、搜索、分类")
try store.clearHistory(); check(blobCount() == 0, "清空历史时清掉原始数据")
let t0 = Date(timeIntervalSince1970: 1_000_000)
let a = try store.add(Capture.text("甲 100%"), date: t0), b = try store.add(Capture.text("乙 Hello"), date: t0 + 1)
check(try store.add(Capture.text("甲 100%"), date: t0 + 2) == a, "重复内容不新增")
check(try store.items(in: "history").map(\.id) == [a, b], "重复内容挪到最前")
check(try store.items(in: "history", matching: "hello").map(\.id) == [b], "搜索不分大小写")
check(try store.items(in: "history", matching: "%").map(\.id) == [a], "搜索特殊字符 %")
check(try store.items(in: "history", matching: "乙 lo").map(\.id) == [b], "多个词同时匹配")
let link = try store.add(Capture.text("https://example.com"), date: t0 + 3)
check(try store.items(in: "history", kind: .link).map(\.id) == [link], "按类型筛选")
try store.save([Board(id: "x", name: "常用", color: 0), Board(id: "y", name: "AI", color: 2)])
check(try store.boards().map(\.name) == ["常用", "AI"], "分类顺序")
pb.clearContents(); pb.setString("富", forType: .string); pb.setData(rtf, forType: .rtf)
let r = try store.add(capture(pb)!, date: t0 + 4)
try store.pin(r, to: "x"); try store.pin(r, to: "x")
check(try store.count(in: "x") == 1, "同一条不会重复进分类")

print("保留规则")
check(try store.countExpired(Limits(count: 2, seconds: 0)) == 2, "超出条数的数量")
check(try store.countExpired(Limits(count: 0, seconds: 0)) == 0, "0 表示不限")
try store.prune(Limits(count: 2, seconds: 0))
check(try store.items(in: "history").map(\.id) == [r, link], "只留最新 2 条")
try store.prune(Limits(count: 0, seconds: 60), now: t0 + 63.5)
check(try store.items(in: "history").map(\.id) == [r], "超过时长的清掉")
try store.prune(Limits(count: 0, seconds: 60), now: t0 + 1000)
check(try store.count(in: "history") == 0 && store.count(in: "x") == 1, "历史过期不影响分类")
check(store.types(of: try store.items(in: "x")[0])["public.rtf"] == rtf, "分类里的原始格式还在")

print("编辑、删除、撤销")
let p = try store.items(in: "x")[0].id
try store.delete(p); check(try store.count(in: "x") == 0, "删除")
check(try store.undoDelete() == "x", "撤销删除")
item = try store.items(in: "x")[0]
check(store.types(of: item)["public.rtf"] == rtf, "撤销后格式还在")
try store.update(item.id, title: "标题", clip: Capture.text("新内容"))
item = try store.item(item.id)!
check(item.title == "标题" && item.text == "新内容" && item.blob.isEmpty, "编辑内容")
store = try Store(dir: dir); check(try store.items(in: "x").first?.text == "新内容", "重新打开后还在")
try store.deleteBoard("x"); check(try store.boards().map(\.id) == ["y"] && store.count(in: "x") == 0, "删除分类")

let big = String(repeating: "长文本", count: 100_000)
let bigID = try store.add(Capture.text(big + "尾巴"))
check(try store.items(in: "history", matching: "尾巴").first?.text.count == 1500, "长文本：列表只取开头，但能搜到结尾")
check(try store.item(bigID)?.text == big + "尾巴", "长文本：全文完整")
let start = Date()
for i in 0..<3000 { try store.add(Capture.text("第 \(i) 条")) }
let mid = Date(); _ = try store.items(in: "history", matching: "29"); let end = Date()
print(String(format: "  3000 条：写入 %.2fs，搜索 %.1fms", mid.timeIntervalSince(start), end.timeIntervalSince(mid) * 1000))

print(failures == 0 ? "全部通过" : "\(failures) 项失败")
try? FileManager.default.removeItem(at: dir); pb.releaseGlobally()
exit(failures == 0 ? 0 : 1)
