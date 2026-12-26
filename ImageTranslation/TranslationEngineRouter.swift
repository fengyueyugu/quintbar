import AppKit
import Foundation
import SwiftUI

#if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)
@preconcurrency import Translation
#endif

protocol ImageBatchTranslatorBackend: Sendable {
    func translateBatch(
        texts: [String],
        detectedSourceLanguageCode: String?,
        settings: ImageTranslationSettings,
        apiKey: String?
    ) async throws -> TranslationBatchOutcome
}

struct DefaultTranslationEngineRouter: ImageBatchTranslatorBackend {
    var urlSession: URLSession

    init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    /// Strict privacy guardrail: checks whether `url` targets the local machine only (`127.0.0.1`, `localhost`, `::1`).
    static func isLoopbackURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    static func validateEndpointURL(rawBaseURL: String, allowRemote: Bool) throws -> URL {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            throw ImageTranslationError.invalidEndpointURL(trimmed.isEmpty ? "<空地址>" : trimmed)
        }
        if !allowRemote && !isLoopbackURL(url) {
            throw ImageTranslationError.remoteEndpointBlockedByPrivacyGate(host)
        }
        return url
    }

    func translateBatch(
        texts: [String],
        detectedSourceLanguageCode: String?,
        settings: ImageTranslationSettings,
        apiKey: String?
    ) async throws -> TranslationBatchOutcome {
        guard !texts.isEmpty else {
            return TranslationBatchOutcome(translations: [], engineUsedLabel: "无待译段落")
        }
        try Task.checkCancellation()

        switch settings.enginePreference {
        case .appleSystem:
            return try await translateWithAppleFramework(
                texts: texts,
                sourceCode: detectedSourceLanguageCode,
                target: settings.targetLanguage
            )

        case .localOMLX:
            let baseURL = try Self.validateEndpointURL(
                rawBaseURL: settings.localEndpointBaseURL,
                allowRemote: false
            )
            return try await translateWithOpenAICompatibleEndpoint(
                texts: texts,
                target: settings.targetLanguage,
                baseURL: baseURL,
                modelID: settings.localModelID,
                apiKey: nil,
                engineLabelPrefix: "本机 oMLX",
                timeoutSeconds: 25
            )

        case .customOpenAI:
            let rawURL = settings.customEndpointBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? settings.localEndpointBaseURL
                : settings.customEndpointBaseURL
            let baseURL = try Self.validateEndpointURL(
                rawBaseURL: rawURL,
                allowRemote: settings.allowRemoteEndpoint
            )
            let label = Self.isLoopbackURL(baseURL) ? "本机自定义端点" : "远端 OpenAI 兼容端点"
            return try await translateWithOpenAICompatibleEndpoint(
                texts: texts,
                target: settings.targetLanguage,
                baseURL: baseURL,
                modelID: settings.customModelID.isEmpty ? "auto" : settings.customModelID,
                apiKey: apiKey,
                engineLabelPrefix: label,
                timeoutSeconds: 30
            )

        case .autoOffline:
            // 1. Try Apple on-device Translation framework first if language pack is already installed locally.
            if let appleResult = try? await translateWithAppleFrameworkIfInstalled(
                texts: texts,
                sourceCode: detectedSourceLanguageCode,
                target: settings.targetLanguage
            ) {
                return appleResult
            }

            // 2. Try local loopback oMLX endpoint (`127.0.0.1` only — zero external network requests!).
            if let localURL = try? Self.validateEndpointURL(
                rawBaseURL: settings.localEndpointBaseURL,
                allowRemote: false
            ), let omlxResult = try? await translateWithOpenAICompatibleEndpoint(
                texts: texts,
                target: settings.targetLanguage,
                baseURL: localURL,
                modelID: settings.localModelID,
                apiKey: nil,
                engineLabelPrefix: "本机 oMLX",
                timeoutSeconds: 18
            ) {
                return omlxResult
            }

            // 3. Fall back to full Apple Translation invocation (surfaces precise language-pack guidance or triggers system sheet).
            return try await translateWithAppleFramework(
                texts: texts,
                sourceCode: detectedSourceLanguageCode,
                target: settings.targetLanguage
            )
        }
    }

    // MARK: - Tier 1: Apple On-Device Translation Framework (macOS 15+ / Headless macOS 26+)

    private func translateWithAppleFrameworkIfInstalled(
        texts: [String],
        sourceCode: String?,
        target: ImageTranslationTargetLanguage
    ) async throws -> TranslationBatchOutcome? {
        #if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)
        if #available(macOS 15.0, *) {
            let srcLang = Locale.Language(identifier: sourceCode ?? "en")
            let tgtLang = Locale.Language(identifier: target.rawValue)
            let availability = LanguageAvailability()
            let status = await availability.status(from: srcLang, to: tgtLang)
            guard status == .installed else {
                return nil
            }
            return try await translateWithAppleFramework(texts: texts, sourceCode: srcLang.minimalIdentifier, target: target)
        }
        #endif
        return nil
    }

    private func translateWithAppleFramework(
        texts: [String],
        sourceCode: String?,
        target: ImageTranslationTargetLanguage
    ) async throws -> TranslationBatchOutcome {
        #if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)
        if #available(macOS 15.0, *) {
            let srcLang = Locale.Language(identifier: sourceCode ?? "en")
            let tgtLang = Locale.Language(identifier: target.rawValue)
            let availability = LanguageAvailability()
            let status = await availability.status(from: srcLang, to: tgtLang)

            if status == .unsupported {
                throw ImageTranslationError.endpointRequestFailed("Apple 系统翻译暂不支持 \(srcLang.minimalIdentifier) → \(target.title) 语种组合。")
            }

            #if QUINTBAR_SDK_MACOS_26 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.2))
            if #available(macOS 26.0, *), status == .installed {
                let session = TranslationSession(installedSource: srcLang, target: tgtLang)
                let requests = texts.enumerated().map { idx, text in
                    TranslationSession.Request(sourceText: text, clientIdentifier: "\(idx)")
                }
                let responses = try await session.translations(from: requests)
                let ordered = Self.reconstructBatchResponses(responses: responses, expectedCount: texts.count, fallback: texts)
                return TranslationBatchOutcome(
                    translations: ordered,
                    engineUsedLabel: "Apple 原生离线翻译"
                )
            }
            #endif

            guard status == .installed else {
                throw ImageTranslationError.appleLanguagePackNotInstalled(
                    source: srcLang.minimalIdentifier,
                    target: target.title
                )
            }

            // macOS 15.x SwiftUI `.translationTask` bridge for installed local models
            let outputs = try await AppleTranslationTaskBridge.run(
                texts: texts,
                source: srcLang,
                target: tgtLang
            )
            return TranslationBatchOutcome(
                translations: outputs,
                engineUsedLabel: "Apple 原生离线翻译"
            )
        }
        #endif
        throw ImageTranslationError.appleTranslationUnavailableOnOS
    }

    #if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)
    @available(macOS 15.0, *)
    private static func reconstructBatchResponses(
        responses: [TranslationSession.Response],
        expectedCount: Int,
        fallback: [String]
    ) -> [String] {
        var result = fallback
        for (idx, resp) in responses.enumerated() {
            if let cid = resp.clientIdentifier, let parsed = Int(cid), result.indices.contains(parsed) {
                result[parsed] = resp.targetText
            } else if result.indices.contains(idx) {
                result[idx] = resp.targetText
            }
        }
        return result
    }
    #endif

    // MARK: - Tier 2 & 3: Local Loopback oMLX & Optional OpenAI-Compatible Endpoint

    private func translateWithOpenAICompatibleEndpoint(
        texts: [String],
        target: ImageTranslationTargetLanguage,
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        engineLabelPrefix: String,
        timeoutSeconds: TimeInterval
    ) async throws -> TranslationBatchOutcome {
        let resolvedModel = try await resolveModelIdentifier(
            requestedModel: modelID,
            baseURL: baseURL,
            apiKey: apiKey
        )

        let chatURL = Self.appendEndpointPath(baseURL: baseURL, suffix: "chat/completions")
        var req = URLRequest(url: chatURL)
        req.httpMethod = "POST"
        req.timeoutInterval = timeoutSeconds
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let indexedInput: [[String: Any]] = texts.enumerated().map { idx, txt in
            ["id": idx, "text": txt]
        }
        let inputJSONData = try JSONSerialization.data(withJSONObject: indexedInput, options: [])
        let inputJSONString = String(decoding: inputJSONData, as: UTF8.self)

        let systemPrompt = """
        You are an accurate UI and document image translation engine. Translate every item's "text" into \(target.promptName). Keep technical identifiers, URLs, shortcuts, and brand names accurate and concise so they fit the original visual bounding box. Reply ONLY with a valid JSON array of objects [{"id": 0, "translation": "..."}] with the exact same count and ids, without markdown code fences or extra commentary.
        """

        let bodyObj: [String: Any] = [
            "model": resolvedModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": inputJSONString]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj, options: [])

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch {
            throw ImageTranslationError.endpointRequestFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let preview = String(decoding: data.prefix(200), as: UTF8.self)
            throw ImageTranslationError.endpointRequestFailed("HTTP \(http.statusCode) \(preview)")
        }

        let parsed = try Self.parseOpenAIChatTranslations(data: data, expectedCount: texts.count, fallback: texts)
        return TranslationBatchOutcome(
            translations: parsed,
            engineUsedLabel: "\(engineLabelPrefix) (\(resolvedModel))"
        )
    }

    private func resolveModelIdentifier(
        requestedModel: String,
        baseURL: URL,
        apiKey: String?
    ) async throws -> String {
        let trimmed = requestedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed.lowercased() != "auto" {
            return trimmed
        }

        let modelsURL = Self.appendEndpointPath(baseURL: baseURL, suffix: "models")
        var req = URLRequest(url: modelsURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 2.0
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, resp) = try await urlSession.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ImageTranslationError.endpointRequestFailed("探测模型列表返回 HTTP \(http.statusCode)")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            throw ImageTranslationError.endpointRequestFailed("无法解析 /models 模型列表。")
        }

        let ids = list.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        let nonAux = ids.filter { id in
            let lower = id.lowercased()
            return !lower.contains("embed") && !lower.contains("rerank") && !lower.contains("whisper") && !lower.contains("tts")
        }
        guard let chosen = nonAux.first ?? ids.first else {
            throw ImageTranslationError.endpointRequestFailed("服务端点当前未加载可用语言模型。")
        }
        return chosen
    }

    static func appendEndpointPath(baseURL: URL, suffix: String) -> URL {
        var str = baseURL.absoluteString
        while str.hasSuffix("/") { str.removeLast() }
        if str.hasSuffix("/chat/completions") && suffix == "chat/completions" {
            return URL(string: str) ?? baseURL
        }
        return URL(string: "\(str)/\(suffix)") ?? baseURL.appendingPathComponent(suffix)
    }

    static func parseOpenAIChatTranslations(data: Data, expectedCount: Int, fallback: [String]) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any],
              let rawContent = message["content"] as? String else {
            throw ImageTranslationError.endpointRequestFailed("响应 JSON 缺少 choices[0].message.content。")
        }

        // Strip optional <think>...</think> reasoning blocks or ```json fences produced by local reasoning models (e.g. Qwen3).
        var cleaned = rawContent
        if let thinkEnd = cleaned.range(of: "</think>", options: .backwards) {
            cleaned = String(cleaned[thinkEnd.upperBound...])
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if let bracketStart = cleaned.firstIndex(of: "["),
           let bracketEnd = cleaned.lastIndex(of: "]"),
           bracketStart <= bracketEnd {
            cleaned = String(cleaned[bracketStart...bracketEnd])
        }

        guard let arrData = cleaned.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: arrData) as? [[String: Any]] else {
            throw ImageTranslationError.endpointRequestFailed("模型未返回合法的 JSON 译文数组。")
        }

        var output = fallback
        for (pos, entry) in items.enumerated() {
            let trans = (entry["translation"] as? String ?? entry["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trans.isEmpty else { continue }
            if let id = entry["id"] as? Int, output.indices.contains(id) {
                output[id] = trans
            } else if output.indices.contains(pos) {
                output[pos] = trans
            }
        }
        return output
    }
}

#if (QUINTBAR_SDK_MACOS_15 || !QUINTBAR_SDK_EXPLICIT) && canImport(Translation)
@available(macOS 15.0, *)
private enum AppleTranslationTaskBridge {
    @MainActor
    static func run(
        texts: [String],
        source: Locale.Language,
        target: Locale.Language
    ) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            let box = ContinuationOnceBox(continuation)
            let config = TranslationSession.Configuration(source: source, target: target)
            let hostWindow = NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: 2, height: 2),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            hostWindow.isReleasedWhenClosed = false
            hostWindow.alphaValue = 0

            let view = BridgeView(config: config) { session in
                do {
                    let requests = texts.enumerated().map { idx, text in
                        TranslationSession.Request(sourceText: text, clientIdentifier: "\(idx)")
                    }
                    let responses = try await session.translations(from: requests)
                    var ordered = texts
                    for (idx, resp) in responses.enumerated() {
                        if let cid = resp.clientIdentifier, let p = Int(cid), ordered.indices.contains(p) {
                            ordered[p] = resp.targetText
                        } else if ordered.indices.contains(idx) {
                            ordered[idx] = resp.targetText
                        }
                    }
                    let finalOrdered = ordered
                    await MainActor.run {
                        hostWindow.orderOut(nil)
                        box.resume(.success(finalOrdered))
                    }
                } catch {
                    await MainActor.run {
                        hostWindow.orderOut(nil)
                        box.resume(.failure(error))
                    }
                }
            }
            hostWindow.contentView = NSHostingView(rootView: view)
            hostWindow.orderBack(nil)
        }
    }

    private final class ContinuationOnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<[String], Error>?

        init(_ cont: CheckedContinuation<[String], Error>) {
            self.cont = cont
        }

        func resume(_ result: Result<[String], Error>) {
            lock.lock()
            let pending = cont
            cont = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }

    private struct BridgeView: View {
        let config: TranslationSession.Configuration
        let handler: @Sendable (TranslationSession) async -> Void

        var body: some View {
            Color.clear
                .frame(width: 1, height: 1)
                .translationTask(config, action: handler)
        }
    }
}
#endif
