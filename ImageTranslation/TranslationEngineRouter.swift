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

final class TranslationURLRedirectGuardDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let allowRemote: Bool

    init(allowRemote: Bool) {
        self.allowRemote = allowRemote
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              let scheme = nextURL.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              nextURL.host != nil else {
            completionHandler(nil)
            return
        }
        if !allowRemote && !DefaultTranslationEngineRouter.isLoopbackURL(nextURL) {
            completionHandler(nil)
            return
        }
        var sanitized = request
        let origHost = task.originalRequest?.url?.host?.lowercased()
        let origScheme = task.originalRequest?.url?.scheme?.lowercased()
        let nextHost = nextURL.host?.lowercased()
        if origHost != nextHost || (origScheme == "https" && scheme == "http") {
            sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(sanitized)
    }
}

struct LocalOMLXRuntimeHints: Sendable {
    var candidateLoopbackBaseURLs: [URL]
    var localAPIKey: String?
    var activeModelIDs: [String]
    var lastModelID: String?
}

struct DefaultTranslationEngineRouter: ImageBatchTranslatorBackend {
    init() {}

    /// Reads `~/.omlx/settings.json` and `~/.omlx/ai_cli_state.json` safely (`O_NOFOLLOW` regular files only)
    /// so QuintBar automatically discovers local Apple Silicon `oMLX` even when running on non-8000 loopback ports (e.g. `:8001`).
    static func discoverLocalOMLXRuntime(configuredBaseURL: String) -> LocalOMLXRuntimeHints {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let omlxDir = home.appendingPathComponent(".omlx", isDirectory: true)
        var discoveredPort: Int?
        var discoveredAPIKey: String?
        var activeModels: [String] = []
        var lastModel: String?

        if let settingsData = readSafeRegularJSONFile(at: omlxDir.appendingPathComponent("settings.json")),
           let root = try? JSONSerialization.jsonObject(with: settingsData) as? [String: Any] {
            if let server = root["server"] as? [String: Any],
               let port = server["port"] as? Int,
               (1...65535).contains(port) {
                discoveredPort = port
            }
            if let auth = root["auth"] as? [String: Any] {
                let skipVerify = (auth["skip_api_key_verification"] as? Bool) == true
                if !skipVerify, let key = auth["api_key"] as? String, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    discoveredAPIKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        if let stateData = readSafeRegularJSONFile(at: omlxDir.appendingPathComponent("ai_cli_state.json")),
           let stateRoot = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any] {
            if let active = stateRoot["active_models"] as? [String] {
                activeModels = active.filter { !$0.isEmpty }
            }
            if let last = stateRoot["last_model"] as? String, !last.isEmpty {
                lastModel = last
            }
        }

        let trimmedConfig = configuredBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDefaultConfig = trimmedConfig.isEmpty || trimmedConfig == ImageTranslationSettings.defaultLocalEndpoint

        var rawCandidates: [String] = []
        if !isDefaultConfig {
            rawCandidates.append(trimmedConfig)
        }
        if let port = discoveredPort {
            rawCandidates.append("http://127.0.0.1:\(port)/v1")
        }
        if isDefaultConfig && !trimmedConfig.isEmpty {
            rawCandidates.append(trimmedConfig)
        }
        rawCandidates.append(contentsOf: [
            "http://127.0.0.1:8001/v1",
            "http://127.0.0.1:8000/v1",
            "http://127.0.0.1:11434/v1"
        ])

        var seen = Set<String>()
        var urls: [URL] = []
        for raw in rawCandidates {
            if let valid = try? validateEndpointURL(rawBaseURL: raw, allowRemote: false),
               seen.insert(valid.absoluteString).inserted {
                urls.append(valid)
            }
        }

        return LocalOMLXRuntimeHints(
            candidateLoopbackBaseURLs: urls,
            localAPIKey: discoveredAPIKey,
            activeModelIDs: activeModels,
            lastModelID: lastModel
        )
    }

    private static func readSafeRegularJSONFile(at url: URL, maxBytes: Int = 262_144) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= maxBytes else {
            try? handle.close()
            return nil
        }
        let data = try? handle.readToEnd()
        try? handle.close()
        return data
    }

    private func makeGuardedSession(allowRemote: Bool) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        return URLSession(
            configuration: config,
            delegate: TranslationURLRedirectGuardDelegate(allowRemote: allowRemote),
            delegateQueue: nil
        )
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
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = comps.host, !host.isEmpty,
              comps.user == nil,
              comps.password == nil,
              comps.query == nil,
              comps.fragment == nil,
              let url = comps.url else {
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
            _ = try Self.validateEndpointURL(
                rawBaseURL: settings.localEndpointBaseURL,
                allowRemote: false
            )
            return try await translateWithLocalOMLXCandidates(
                texts: texts,
                target: settings.targetLanguage,
                settings: settings,
                timeoutSeconds: 28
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
                allowRemote: settings.allowRemoteEndpoint,
                engineLabelPrefix: label,
                timeoutSeconds: 30,
                runtimeHints: nil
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
            try Task.checkCancellation()

            // 2. Try local loopback oMLX endpoint (`127.0.0.1` only — zero external network requests!).
            if (try? Self.validateEndpointURL(rawBaseURL: settings.localEndpointBaseURL, allowRemote: false)) != nil,
               let omlxResult = try? await translateWithLocalOMLXCandidates(
                   texts: texts,
                   target: settings.targetLanguage,
                   settings: settings,
                   timeoutSeconds: 25
               ) {
                return omlxResult
            }
            try Task.checkCancellation()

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

    private static let cachedLoopbackLock = NSLock()
    private static var lastHealthyLoopbackURL: URL?

    private static func cachedLoopbackURL() -> URL? {
        cachedLoopbackLock.lock()
        defer { cachedLoopbackLock.unlock() }
        return lastHealthyLoopbackURL
    }

    private static func storeCachedLoopbackURL(_ url: URL?) {
        cachedLoopbackLock.lock()
        defer { cachedLoopbackLock.unlock() }
        lastHealthyLoopbackURL = url
    }

    private func probeHealthyLoopbackCandidates(
        candidates: [URL],
        apiKey: String?
    ) async throws -> [URL] {
        guard candidates.count > 1 else { return candidates }
        let healthy = await withTaskGroup(of: (Int, Bool, Error?).self) { group in
            for (idx, candidate) in candidates.enumerated() {
                group.addTask {
                    let session = self.makeGuardedSession(allowRemote: false)
                    defer { session.finishTasksAndInvalidate() }
                    let url = Self.appendEndpointPath(baseURL: candidate, suffix: "models")
                    var req = URLRequest(url: url)
                    req.httpMethod = "GET"
                    req.timeoutInterval = 1.0
                    if let apiKey, !apiKey.isEmpty {
                        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    do {
                        let (_, resp) = try await Self.performDataRequest(req, on: session, allowRemote: false)
                        let ok = (resp as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? false
                        return (idx, ok, nil)
                    } catch let privacyErr as ImageTranslationError {
                        if case .remoteEndpointBlockedByPrivacyGate = privacyErr {
                            return (idx, false, privacyErr)
                        }
                        return (idx, false, nil)
                    } catch {
                        return (idx, false, nil)
                    }
                }
            }
            var flags = Array(repeating: false, count: candidates.count)
            var privacyError: Error?
            for await (idx, ok, err) in group {
                if let err, privacyError == nil { privacyError = err }
                flags[idx] = ok
            }
            if let privacyError {
                return ([], privacyError) as ([URL], Error?)
            }
            return (candidates.enumerated().compactMap { flags[$0.offset] ? $0.element : nil }, nil) as ([URL], Error?)
        }
        if let err = healthy.1 { throw err }
        return healthy.0.isEmpty ? candidates : healthy.0
    }

    private func translateWithLocalOMLXCandidates(
        texts: [String],
        target: ImageTranslationTargetLanguage,
        settings: ImageTranslationSettings,
        timeoutSeconds: TimeInterval
    ) async throws -> TranslationBatchOutcome {
        let hints = Self.discoverLocalOMLXRuntime(configuredBaseURL: settings.localEndpointBaseURL)
        guard !hints.candidateLoopbackBaseURLs.isEmpty else {
            throw ImageTranslationError.invalidEndpointURL(settings.localEndpointBaseURL)
        }
        let trimmedConfig = settings.localEndpointBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitCustom = !trimmedConfig.isEmpty && trimmedConfig != ImageTranslationSettings.defaultLocalEndpoint
        var ordered: [URL] = []
        if hasExplicitCustom, let first = hints.candidateLoopbackBaseURLs.first {
            ordered.append(first)
        }
        if let cached = Self.cachedLoopbackURL(),
           hints.candidateLoopbackBaseURLs.contains(cached),
           !ordered.contains(cached) {
            ordered.append(cached)
        }
        let remaining = hints.candidateLoopbackBaseURLs.filter { !ordered.contains($0) }
        var lastError: Error?

        // Try explicit/cached URL directly first without spraying extra /models probes.
        for candidateURL in ordered {
            try Task.checkCancellation()
            do {
                let outcome = try await translateWithOpenAICompatibleEndpoint(
                    texts: texts,
                    target: target,
                    baseURL: candidateURL,
                    modelID: settings.localModelID,
                    apiKey: hints.localAPIKey,
                    allowRemote: false,
                    engineLabelPrefix: "本机 oMLX",
                    timeoutSeconds: timeoutSeconds,
                    runtimeHints: hints
                )
                Self.storeCachedLoopbackURL(candidateURL)
                return outcome
            } catch is CancellationError {
                throw CancellationError()
            } catch let privacyErr as ImageTranslationError {
                if case .remoteEndpointBlockedByPrivacyGate = privacyErr {
                    throw privacyErr
                }
                lastError = privacyErr
            } catch {
                lastError = error
            }
        }

        // Probe fallback local ports concurrently.
        let probedRemaining = try await probeHealthyLoopbackCandidates(
            candidates: remaining,
            apiKey: hints.localAPIKey
        )
        for candidateURL in probedRemaining {
            try Task.checkCancellation()
            do {
                let outcome = try await translateWithOpenAICompatibleEndpoint(
                    texts: texts,
                    target: target,
                    baseURL: candidateURL,
                    modelID: settings.localModelID,
                    apiKey: hints.localAPIKey,
                    allowRemote: false,
                    engineLabelPrefix: "本机 oMLX",
                    timeoutSeconds: timeoutSeconds,
                    runtimeHints: hints
                )
                Self.storeCachedLoopbackURL(candidateURL)
                return outcome
            } catch is CancellationError {
                throw CancellationError()
            } catch let privacyErr as ImageTranslationError {
                if case .remoteEndpointBlockedByPrivacyGate = privacyErr {
                    throw privacyErr
                }
                lastError = privacyErr
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ImageTranslationError.endpointRequestFailed("未探测到可用的本机 oMLX 服务。")
    }

    private func translateWithOpenAICompatibleEndpoint(
        texts: [String],
        target: ImageTranslationTargetLanguage,
        baseURL: URL,
        modelID: String,
        apiKey: String?,
        allowRemote: Bool,
        engineLabelPrefix: String,
        timeoutSeconds: TimeInterval,
        runtimeHints: LocalOMLXRuntimeHints?
    ) async throws -> TranslationBatchOutcome {
        let session = makeGuardedSession(allowRemote: allowRemote)
        defer { session.finishTasksAndInvalidate() }

        let resolvedModel = try await resolveModelIdentifier(
            requestedModel: modelID,
            baseURL: baseURL,
            apiKey: apiKey,
            allowRemote: allowRemote,
            session: session,
            runtimeHints: runtimeHints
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

        var bodyObj: [String: Any] = [
            "model": resolvedModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": inputJSONString]
            ]
        ]
        // Skip chain-of-thought reasoning latency on local Qwen3/Qwen4/oMLX models while keeping strict remote OpenAI payloads clean.
        if Self.isLoopbackURL(baseURL) {
            bodyObj["chat_template_kwargs"] = ["enable_thinking": false]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj, options: [])

        let (data, response) = try await Self.performDataRequest(req, on: session, allowRemote: allowRemote)

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let preview = String(decoding: data.prefix(200), as: UTF8.self)
            throw ImageTranslationError.endpointRequestFailed("HTTP \(http.statusCode) \(preview)")
        }

        let parsed = try Self.parseOpenAIChatTranslations(data: data, expectedCount: texts.count, fallback: texts)
        return TranslationBatchOutcome(
            translations: parsed,
            engineUsedLabel: "\(engineLabelPrefix) · \(resolvedModel)"
        )
    }

    private func resolveModelIdentifier(
        requestedModel: String,
        baseURL: URL,
        apiKey: String?,
        allowRemote: Bool,
        session: URLSession,
        runtimeHints: LocalOMLXRuntimeHints?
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

        let (data, resp) = try await Self.performDataRequest(req, on: session, allowRemote: allowRemote)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ImageTranslationError.endpointRequestFailed("探测模型列表返回 HTTP \(http.statusCode)")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            throw ImageTranslationError.endpointRequestFailed("无法解析 /models 模型列表。")
        }

        guard let chosen = Self.selectBestTranslationModel(
            from: list,
            activeModelIDs: runtimeHints?.activeModelIDs ?? [],
            preferredLastModelID: runtimeHints?.lastModelID
        ) else {
            throw ImageTranslationError.endpointRequestFailed("服务端点当前未加载可用语言模型。")
        }
        return chosen
    }

    static func selectBestTranslationModel(
        from entries: [[String: Any]],
        activeModelIDs: [String] = [],
        preferredLastModelID: String? = nil
    ) -> String? {
        let validEntries: [(id: String, modelType: String)] = entries.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let mType = (item["model_type"] as? String ?? "").lowercased()
            return (id, mType)
        }
        guard !validEntries.isEmpty else { return nil }

        let excludedSubstrings = ["ocr", "embed", "rerank", "whisper", "tts", "asr", "bge-", "clip", "siglip"]
        let chatCapable = validEntries.filter { entry in
            if entry.modelType == "embedding" || entry.modelType == "reranker" { return false }
            let lower = entry.id.lowercased()
            return !excludedSubstrings.contains(where: { lower.contains($0) })
        }
        let pool = chatCapable.isEmpty ? validEntries : chatCapable
        let poolIDs = Set(pool.map(\.id))

        // 1. Prefer an already warm/active model in VRAM
        for active in activeModelIDs where poolIDs.contains(active) {
            return active
        }
        // 2. Prefer user's last active oMLX chat model
        if let last = preferredLastModelID, poolIDs.contains(last) {
            return last
        }
        // 3. Score remaining chat models: prefer pure `llm` or Qwen/Gemma/Llama/DeepSeek/Inkling/Muse <= 35B over cold 90B+ models
        let ranked = pool.sorted { lhs, rhs in
            modelTranslationScore(lhs) > modelTranslationScore(rhs)
        }
        return ranked.first?.id
    }

    private static func modelTranslationScore(_ entry: (id: String, modelType: String)) -> Int {
        let lower = entry.id.lowercased()
        var score = 0
        if entry.modelType == "llm" { score += 30 }
        if lower.contains("qwen") || lower.contains("gemma") || lower.contains("deepseek") || lower.contains("llama") {
            score += 25
        } else if lower.contains("inkling") || lower.contains("muse") || lower.contains("mistral") {
            score += 18
        }
        if lower.contains("95b") || lower.contains("72b") || lower.contains("70b") || lower.contains("120b") {
            score -= 20
        }
        return score
    }

    private static func performDataRequest(
        _ request: URLRequest,
        on session: URLSession,
        allowRemote: Bool
    ) async throws -> (Data, URLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ImageTranslationError.endpointRequestFailed(error.localizedDescription)
        }
        if !allowRemote,
           let http = response as? HTTPURLResponse,
           (300...399).contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location"),
           let targetURL = URL(string: location, relativeTo: request.url)?.absoluteURL,
           !isLoopbackURL(targetURL) {
            throw ImageTranslationError.remoteEndpointBlockedByPrivacyGate(targetURL.host ?? location)
        }
        return (data, response)
    }

    static func appendEndpointPath(baseURL: URL, suffix: String) -> URL {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return baseURL.appendingPathComponent(suffix)
        }
        comps.query = nil
        comps.fragment = nil
        var path = comps.path
        while path.hasSuffix("/") && path.count > 1 { path.removeLast() }
        if path == "/" { path = "" }
        if path.hasSuffix("/chat/completions") {
            if suffix == "chat/completions" {
                return comps.url ?? baseURL
            } else if suffix == "models" {
                path = String(path.dropLast("/chat/completions".count)) + "/models"
                comps.path = path
                return comps.url ?? baseURL
            }
        }
        comps.path = "\(path)/\(suffix)"
        return comps.url ?? baseURL.appendingPathComponent(suffix)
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
    private final class HostWindowKeeper: @unchecked Sendable {
        var window: NSWindow?

        func teardown() {
            guard let w = window else { return }
            window = nil
            w.contentView = nil
            w.orderOut(nil)
            w.close()
        }
    }

    @MainActor
    static func run(
        texts: [String],
        source: Locale.Language,
        target: Locale.Language
    ) async throws -> [String] {
        let keeper = HostWindowKeeper()
        let box = ContinuationOnceBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let early = box.install(continuation) {
                    keeper.teardown()
                    continuation.resume(with: early)
                    return
                }
                let config = TranslationSession.Configuration(source: source, target: target)
                let hostWindow = NSWindow(
                    contentRect: NSRect(x: -10000, y: -10000, width: 2, height: 2),
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                hostWindow.isReleasedWhenClosed = false
                hostWindow.alphaValue = 0
                keeper.window = hostWindow

                let view = BridgeView(config: config) { session in
                    do {
                        try Task.checkCancellation()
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
                            keeper.teardown()
                            box.resume(.success(finalOrdered))
                        }
                    } catch {
                        await MainActor.run {
                            keeper.teardown()
                            box.resume(.failure(error))
                        }
                    }
                }
                hostWindow.contentView = NSHostingView(rootView: view)
                hostWindow.orderBack(nil)
            }
        } onCancel: {
            box.resume(.failure(CancellationError()))
            Task { @MainActor in
                keeper.teardown()
            }
        }
    }

    private final class ContinuationOnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<[String], Error>?
        private var earlyResult: Result<[String], Error>?
        private var finished = false

        func install(_ continuation: CheckedContinuation<[String], Error>) -> Result<[String], Error>? {
            lock.lock()
            defer { lock.unlock() }
            if let earlyResult {
                return earlyResult
            }
            cont = continuation
            return nil
        }

        func resume(_ result: Result<[String], Error>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let pending = cont
            cont = nil
            if pending == nil {
                earlyResult = result
            }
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
