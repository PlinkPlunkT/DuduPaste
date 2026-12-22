import Foundation

enum Kind: String, CaseIterable {
    case text, link, image, file, color

    var name: String {
        switch self {
        case .text: "文本"
        case .link: "链接"
        case .image: "图片"
        case .file: "文件"
        case .color: "颜色"
        }
    }
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}

/// 一次复制的内容，还没入库。
struct Clip {
    var kind: Kind
    var text = ""                    // 文字、网址、颜色值；文件则是每行一个路径
    var title = ""
    var types: [String: Data] = [:]  // 原始格式（富文本、图片等），粘贴时原样写回
    var width = 0, height = 0        // 图片像素
    var count = 0                    // 字符数或文件数
    var appID = "", appName = ""
    var hash = ""                    // 判断是否重复用
}

/// 库里的一条。同一内容放进分类时会另存一条，所以历史过期不影响分类里的。
struct Item: Identifiable, Equatable {
    var id: Int64 = 0
    var list: String                 // "history" 或分类 id
    var kind: Kind
    var title: String
    var text: String                 // 列表里只取前面一段，fullText 才是全文
    var appID: String, appName: String
    var date: Date
    var sort: Double
    var hash: String, blob: String
    var width: Int, height: Int, count: Int

    var paths: [String] { text.split(separator: "\n").map(String.init) }
    /// 文件只记原位置，不存副本。这些是已经删除或移走的
    var missing: [String] { kind == .file ? paths.filter { !FileManager.default.fileExists(atPath: $0) } : [] }
}

struct Board: Identifiable, Equatable {
    var id: String
    var name: String
    var color: Int                   // Palette 里的序号
}

/// 历史保留规则。0 表示不限。
struct Limits: Equatable {
    var count: Int
    var seconds: Double
}
