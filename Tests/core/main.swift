// 数据层自测：用临时目录和单独的剪贴板，不碰真实数据。./test.sh 运行
import AppKit

setvbuf(stdout, nil, _IONBF, 0)        // 崩溃时也能看到跑到哪一步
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
func usable(_ i: Item) -> [String] { store.locations(of: i).compactMap(\.usable) }
Capture.write(item, types: [:], files: usable(item), plain: false, to: pb)
check((pb.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.lastPathComponent) == files.map(\.lastPathComponent), "文件写回")
check(capture(pb) == nil, "写回的文件不会再记录")
for f in files { try FileManager.default.removeItem(at: f) }
check(!Capture.write(item, types: [:], files: usable(item), plain: false, to: pb), "文件已删除时报告失败")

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
check(got.count == 1 && got[0].blob.isEmpty && store.locations(of: got[0]).filter { $0.usable == nil }.map(\.path) == ["/a"], "同一批文件；只记路径，能看出哪个没了")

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

print("文件后缀")
let box = dir.appendingPathComponent("box"), fm = FileManager.default
try fm.createDirectory(at: box.appendingPathComponent("项目.v2/里面"), withIntermediateDirectories: true)
func make(_ name: String, _ size: Int = 10, _ byte: UInt8 = 1) -> String {
    let u = box.appendingPathComponent(name); try! Data(repeating: byte, count: size).write(to: u); return u.path
}
func files(_ paths: [String]) -> Clip { Capture.finish(Clip(kind: .file, text: paths.joined(separator: "\n"), count: paths.count))! }
func suffixes(_ paths: [String]) -> Set<String> { store.suffixes(of: Item(list: "", kind: .file, title: "", text: paths.joined(separator: "\n"), appID: "", appName: "", date: Date(), sort: 0, hash: "", blob: "", width: 0, height: 0, count: 0)) }
check(suffixes([make("a.pdf"), make("B.PDF")]) == ["PDF"], "不分大小写")
check(suffixes([make("a.pdf"), make("c.tar.gz"), make("Makefile")]) == ["PDF", "GZ", "无后缀"], "一条里有几种文件，每种都算")
check(suffixes([box.appendingPathComponent("项目.v2").path, "/System/Applications/Calculator.app"]) == ["文件夹", "APP"], "带点的普通文件夹算文件夹，app 算 APP")
check(suffixes(["/已经/没了.docx"]) == ["DOCX"], "文件没了也能分")

print("文件副本")
try store.clearHistory()
let mb: Int64 = 1_000_000
@discardableResult func keep(_ id: Int64, limit: Int64) -> FileCopy.Outcome {
    let i = try! store.item(id)!, to = store.newCopyFolder()
    let r = FileCopy.save(i.paths.sorted(), to: to, limit: limit, known: store.copies[i.hash], dataDir: store.dir.path)
    if case .saved(let info) = r { try! store.keepCopy(i.hash, info, from: to); try! store.trimCopies(limit) }
    if case .refused(let why) = r { try! store.refuseCopy(i.hash, why) }
    return r
}
func onDisk() -> Int { try! fm.contentsOfDirectory(atPath: store.files.path).filter { !$0.hasPrefix(".") }.count }
// 两个目录里的同名文件，加一个文件夹
try fm.createDirectory(at: box.appendingPathComponent("另一处"), withIntermediateDirectories: true)
let same = [make("另一处/报告.txt", 5, 65), make("报告.txt", 5, 66), box.appendingPathComponent("项目.v2").path]
_ = make("项目.v2/里面/深处.txt", 7, 67)
let f1 = try store.add(files(same), date: t0)
check({ if case .saved(let i) = keep(f1, limit: mb) { i.size == 17 } else { false } }() && store.copiesSize == 17, "存副本，大小按内容合计")
check(keep(f1, limit: mb) == .same, "没变过就不重复存")
check(usable(try store.item(f1)!) == same, "原文件还在时用原文件")
for p in same { try fm.removeItem(atPath: p) }
item = try store.item(f1)!
var back = usable(item)
check(back.count == 3 && back.allSatisfy { $0.hasPrefix(store.files.path) } && back.map { ($0 as NSString).lastPathComponent } == same.map { ($0 as NSString).lastPathComponent }, "原文件删掉后换成副本，文件名不变")
check(fm.contents(atPath: back[0])?.first == 65 && fm.contents(atPath: back[1])?.first == 66 && fm.contents(atPath: back[2] + "/里面/深处.txt")?.count == 7, "同名文件没有串，文件夹里面也在")
check(Capture.write(item, types: [:], files: back, plain: false, to: pb) && (pb.readObjects(forClasses: [NSURL.self]) as? [URL])?.count == 3, "能从副本粘贴")
check(keep(f1, limit: mb) == .gone && store.copies[item.hash] != nil, "原文件没了时，旧副本不会被误删")
store = try Store(dir: dir); check(usable(try store.item(f1)!) == back, "重新打开后副本还在")
try store.delete(f1); check(onDisk() == 1, "删除后还能撤销，副本先留着")
_ = try store.undoDelete(); check(usable(try store.items(in: "history")[0]) == back, "撤销后副本能用")

let edited = make("会改.txt", 100), f2 = try store.add(files([edited]), date: t0 + 1)
keep(f2, limit: mb); _ = make("会改.txt", 200)
check({ if case .saved(let i) = keep(f2, limit: mb) { i.size == 200 } else { false } }(), "原文件改过，再复制时更新副本")
_ = make("会改.txt", 2_000_000)
let h2 = try store.item(f2)!.hash
check(keep(f2, limit: mb) == .refused(.tooBig) && store.copies[h2] == nil && store.uncopied[h2] == .tooBig, "改得超过上限：不存，也不留旧内容，记下原因")
store = try Store(dir: dir); check(store.uncopied[h2] == .tooBig, "重新打开后还知道是超过上限")
check({ if case .saved = keep(f2, limit: 3 * mb) { store.uncopied[h2] == nil && store.copies[h2] != nil } else { false } }(), "调高上限后再复制就存下，标记去掉")
keep(f2, limit: mb)        // 留一个没存成的标记，下面看清空时会不会去掉
check(keep(try store.add(files([dir.deletingLastPathComponent().path])), limit: .max) == .refused(.unreadable), "不会把自己的数据目录套进副本里")

print("副本上限")
try store.clearHistory(); check(onDisk() == 0 && store.copies.isEmpty && store.uncopied.isEmpty, "清空历史时，副本和没存成的标记一起删掉")
let four = try (0..<4).map { i in try store.add(files([make("大\(i).bin", 300_000, UInt8(i))]), date: t0 + Double(i)) }
for id in four { keep(id, limit: 10 * mb) }
let hashes = try four.map { try store.item($0)!.hash }
func kept() -> [Int] { four.indices.filter { store.copies[hashes[$0]] != nil } }
check(try kept() == [0, 1, 2, 3] && store.copiesOver(700_000).count == 2, "调低上限前，能算出要清几份")
try store.moveToFront(four[0], touchDate: true)
try store.trimCopies(950_000); check(kept() == [0, 2, 3], "超过上限先清最久没用的；刚用过的留着")
check(try store.count(in: "history") == 4, "只清副本，记录都在")
let before = (onDisk(), store.copiesSize)
try store.pin(four[2], to: "y"); try store.pin(four[2], to: "z")
check(before == (onDisk(), store.copiesSize), "放进两个分类：和历史共用同一份副本，不多存、不多算")
check(try usable(store.items(in: "y")[0]) == usable(store.item(four[2])!), "分类和历史读的是同一个文件")
try store.delete(try store.items(in: "z")[0].id); check(try store.copies[hashes[2]] != nil && store.items(in: "z").isEmpty, "从一个分类删掉，别处还能用")
try store.trimCopies(700_000); check(try kept() == [0, 3] && store.uncopied[hashes[2]] == .evicted && store.items(in: "y").count == 1, "分类里的一样按时间清：副本删掉，记录还在并标明")
check(keep(four[2], limit: 950_000) != .same && kept() == [0, 2, 3] && store.uncopied[hashes[2]] == nil, "再复制一次又有副本，标记去掉")
try store.touch(try store.items(in: "y")[0].id); try store.trimCopies(300_000); check(kept() == [2], "刚从分类里用过的，算最近用过，留着")
let five = try store.add(files([make("新.bin", 500_000)]))
check({ if case .saved = keep(five, limit: 700_000) { kept().isEmpty && store.copiesSize == 500_000 } else { false } }(), "剩下的地方不够：删掉最老的，给新的腾出来")
keep(four[2], limit: mb)
check(try store.countExpired(Limits(count: 1, seconds: 0)) == 4 && store.prune(Limits(count: 1, seconds: 0)) == 4 && kept().isEmpty == false, "历史过期后，分类引用的副本还在")
try store.clearHistory(); check(onDisk() == 1, "清空历史不影响分类里的副本")
try store.delete(try store.items(in: "y")[0].id); store = try Store(dir: dir); try store.clearHistory()
check(onDisk() == 0, "分类里的也删掉后，副本清干净")

let locked = make("锁定.txt"); lchflags(locked, UInt32(UF_IMMUTABLE)); chmod(box.appendingPathComponent("另一处").path, 0o500)
keep(try store.add(files([locked, box.appendingPathComponent("另一处").path])), limit: mb); try store.clearHistory()
for _ in 0..<40 where !(try fm.contentsOfDirectory(atPath: store.files.path).isEmpty) { usleep(50_000) }
check(try fm.contentsOfDirectory(atPath: store.files.path).isEmpty, "锁定、只读的文件，副本也能删干净")
lchflags(locked, 0); chmod(box.appendingPathComponent("另一处").path, 0o700)
let many = (0..<200).map { "/没有/很长很长很长很长很长的文件名 \($0).txt" }
_ = try store.add(files(many)); check(try store.items(in: "history")[0].paths.count == 200, "一次复制很多文件，列表里也不截断")
try store.clearHistory()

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
