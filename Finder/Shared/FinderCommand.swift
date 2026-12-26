import Foundation

struct FinderDocumentTemplate {
    let name: String
    let ext: String
    let text: String?

    init(_ name: String, _ ext: String, _ text: String? = nil) {
        self.name = name
        self.ext = ext
        self.text = text
    }

    func contents(resources: URL? = Bundle.main.resourceURL?.appendingPathComponent("FinderTemplates")) throws -> Data {
        if let text { return Data(text.utf8) }
        guard let resources else { throw FinderError("未找到文档模板目录。") }
        return try Data(contentsOf: resources.appendingPathComponent("blank").appendingPathExtension(ext))
    }
}

enum FinderCommand: String, Codable, CaseIterable, Identifiable {
    case newText, newMarkdown, newWord, newExcel, newSlides, newCSV, newJSON
    case copyPaths, copyNames, cut, paste, copyTo, moveTo, terminal, appleTerminal, openInCode, stageForShelf, imageTranslation, imageTools, pdfTools
    case showHiddenFiles, hideHiddenFiles, showExtensions, hideExtensions
    case openSettings

    var id: String { rawValue }

    var isDisplayToggle: Bool {
        switch self {
        case .showHiddenFiles, .hideHiddenFiles, .showExtensions, .hideExtensions:
            return true
        default:
            return false
        }
    }

    var isConfigurable: Bool { self != .openSettings }

    var isContextMenuAction: Bool {
        template == nil && !isDisplayToggle && isConfigurable
    }

    var template: FinderDocumentTemplate? {
        switch self {
        case .newText: return .init("纯文本", "txt", "")
        case .newMarkdown: return .init("Markdown", "md", "")
        case .newWord: return .init("Word 文档", "docx")
        case .newExcel: return .init("Excel 工作簿", "xlsx")
        case .newSlides: return .init("PowerPoint 演示", "pptx")
        case .newCSV: return .init("CSV 表格", "csv", "")
        case .newJSON: return .init("JSON", "json", "{}\n")
        default: return nil
        }
    }

    var defaultVisible: Bool { true }

    var semanticSymbol: String {
        switch self {
        case .newText: return "doc.plaintext"
        case .newMarkdown: return "doc.richtext"
        case .newWord: return "doc.text"
        case .newExcel: return "tablecells"
        case .newSlides: return "rectangle.on.rectangle"
        case .newCSV: return "list.bullet.rectangle"
        case .newJSON: return "curlybraces"
        case .copyPaths: return "doc.on.clipboard"
        case .copyNames: return "textformat"
        case .cut: return "scissors"
        case .paste: return "arrow.down.doc"
        case .copyTo: return "doc.on.doc"
        case .moveTo: return "arrow.right.square"
        case .terminal: return "apple.terminal"
        case .appleTerminal: return "terminal"
        case .openInCode: return "chevron.left.forwardslash.chevron.right"
        case .stageForShelf: return "tray.and.arrow.down"
        case .imageTranslation: return "character.bubble"
        case .imageTools: return "photo.on.rectangle.angled"
        case .pdfTools: return "doc.richtext"
        case .showHiddenFiles: return "eye"
        case .hideHiddenFiles: return "eye.slash"
        case .showExtensions: return "textformat.abc"
        case .hideExtensions: return "ellipsis.rectangle"
        case .openSettings: return "slider.horizontal.3"
        }
    }

    var title: String {
        switch self {
        case .copyPaths: return "复制路径"
        case .copyNames: return "复制文件名"
        case .cut: return "剪切"
        case .paste: return "粘贴并移动到此处"
        case .terminal: return "在此打开 iTerm"
        case .appleTerminal: return "在此打开终端"
        case .openInCode: return "用 VS Code 打开"
        case .copyTo: return "复制到…"
        case .moveTo: return "移动到…"
        case .stageForShelf: return "放到暂存架"
        case .imageTranslation: return "翻译图片…"
        case .imageTools: return "压缩与转换图片…"
        case .pdfTools: return "压缩与处理 PDF…"
        case .showHiddenFiles: return "显示隐藏文件"
        case .hideHiddenFiles: return "不显示隐藏文件"
        case .showExtensions: return "显示文件扩展名"
        case .hideExtensions: return "隐藏文件扩展名"
        case .openSettings: return "自定义…"
        default:
            guard let template else { return rawValue }
            return "\(template.name) (.\(template.ext))"
        }
    }
}
