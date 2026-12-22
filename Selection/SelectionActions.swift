import AppKit
import Carbon

extension SelectionAction {
    static func firstWebLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let url = match.url, let scheme = url.scheme?.lowercased(),
               ["http", "https"].contains(scheme), url.host?.isEmpty == false { return url }
        }
        return nil
    }

    func perform(on text: String, to board: NSPasteboard, edit: (() -> Bool)? = nil,
                 editor: NSTextView? = nil, didCopy: ((String) -> Void)? = nil) -> SelectionResult {
        switch self {
        case .copy:
            let item = NSPasteboardItem()
            guard item.setString(text, forType: .string) else { return .failed }
            board.clearContents()
            guard board.writeObjects([item]), board.string(forType: .string) == text else { return .failed }
            didCopy?(text)
            return .copied
        case .cut, .paste:
            if let editor, editor.isEditable {
                let range = editor.selectedRange()
                let replacement = self == .cut ? "" : board.string(forType: .string)
                guard let replacement, editor.shouldChangeText(in: range, replacementString: replacement) else { return .cannotEdit }
                if self == .cut, SelectionAction.copy.perform(on: text, to: board, didCopy: didCopy) != .copied { return .failed }
                editor.textStorage?.replaceCharacters(in: range, with: replacement)
                editor.didChangeText()
            } else {
                guard edit?() == true else { return .cannotEdit }
            }
            return self == .cut ? .cut : .pasted
        case .search:
            let engine = UserDefaults.standard.string(forKey: "selection.searchEngine").flatMap(SelectionSearchEngine.init) ?? .google
            guard let url = engine.url(for: text), NSWorkspace.shared.open(url) else { return .failed }
            return .searched
        case .link:
            guard let url = Self.firstWebLink(in: text) else { return .noLink }
            return NSWorkspace.shared.open(url) ? .openedLink : .failed
        case .dictionary:
            var link = URLComponents()
            link.scheme = "dict"
            link.host = ""
            link.path = "/" + text
            guard let url = link.url, NSWorkspace.shared.open(url) else { return .failed }
            return .dictionary
        case .terminal:
            return SelectionTerminal.send(text)
        }
    }
}

enum SelectionTerminal {
    // The selection is an Apple event argument, never part of the script source.
    static let script = """
    on stageinput(payload)
        tell application id "com.googlecode.iterm2"
            set newWindow to (create window with default profile)
            activate
            tell current session of newWindow to write text payload newline no
        end tell
    end stageinput
    """

    static func input(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .newlines)
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty,
              line.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil else { return nil }
        return line
    }

    static func send(_ text: String) -> SelectionResult {
        guard let line = input(text) else { return .invalidInput }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") != nil else { return .missingTerminal }
        guard let script = NSAppleScript(source: script) else { return .failed }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "stageinput"), forKeyword: AEKeyword(keyASSubroutineName))
        let args = NSAppleEventDescriptor.list()
        args.insert(NSAppleEventDescriptor(string: line), at: 1)
        event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        script.executeAppleEvent(event, error: &error)
        if error?[NSAppleScript.errorNumber] as? Int == -1743 { return .automationDenied }
        return error == nil ? .staged : .failed
    }
}
