import AppKit
import SwiftUI
import Foundation

// MARK: - Domain Models

struct BucketItem: Identifiable {
    let id: String
    let windowKey: String
    let label: String
    let fraction: Double?
    let percent: Int?
    let percentText: String
    let countdown: String?
}

struct PoolItem: Identifiable {
    var id: String { key }
    let key: String
    let shortTitle: String
    let minFraction: Double?
    let minPercent: Int?
    let buckets: [BucketItem]
}

struct ModelQuotaItem: Identifiable {
    let id: String
    let name: String
    let vendor: String
    let modelFraction: Double?
    let modelPercent: Int?
    let effectiveFraction: Double?
    let effectivePercent: Int?
}

struct QuotaSnapshot {
    let maskedEmail: String
    let rawEmail: String
    let tierName: String
    let updatedAt: String
    let pools: [PoolItem]
    let models: [ModelQuotaItem]
    let aliasToModelName: [String: String]
}

enum CollabMode: Equatable {
    case collaborating   // Antigravity calling Codex via MCP
    case antigravityBusy // Antigravity working solo
    case codexBusy       // Codex working standalone
    case idle            // Both ready
}

struct LiveActivitySnapshot {
    let mode: CollabMode
    let agyRunning: Bool
    let agyModelShort: String?
    let agyActionLabel: String?
    let agyTaskTitle: String?
    let codexRunning: Bool
    let codexViaMCP: Bool
    let codexActionLabel: String?
    let codexTaskSummary: String?
    let codexRepo: String?
    let codexWorktree: Bool
    let mcpConfigured: Bool
    let lastHandoff: String?

    static let initial = LiveActivitySnapshot(
        mode: .idle,
        agyRunning: false,
        agyModelShort: nil,
        agyActionLabel: nil,
        agyTaskTitle: nil,
        codexRunning: false,
        codexViaMCP: false,
        codexActionLabel: nil,
        codexTaskSummary: nil,
        codexRepo: nil,
        codexWorktree: false,
        mcpConfigured: false,
        lastHandoff: nil
    )

    var compactBadgeText: String {
        switch mode {
        case .collaborating:
            return "AGY⇄Codex"
        case .antigravityBusy:
            if let m = agyModelShort, !m.isEmpty { return m }
            return "AGY 干活中"
        case .codexBusy:
            return "Codex 干活中"
        case .idle:
            return "待命"
        }
    }

    var badgeColor: Color {
        switch mode {
        case .collaborating:
            return Color(red: 0.66, green: 0.45, blue: 0.98) // 协同紫
        case .antigravityBusy:
            return Color(red: 0.25, green: 0.68, blue: 1.0)  // 科技蓝
        case .codexBusy:
            return Color(red: 0.20, green: 0.86, blue: 0.68) // 翡翠青
        case .idle:
            return Color(red: 0.22, green: 0.84, blue: 0.56) // 翠绿
        }
    }
}

// MARK: - Loopback-Only TLS Delegate

final class LoopbackTLSDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           challenge.protectionSpace.host == "127.0.0.1",
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

// MARK: - Pure Swift Local Antigravity & Codex Telemetry Client

enum AntigravityLocalClient {
    struct DaemonHub {
        let origin: String
        let csrfToken: String
        let pid: Int32
        let mtime: Date
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        cfg.timeoutIntervalForResource = 10.0
        return URLSession(configuration: cfg, delegate: LoopbackTLSDelegate(), delegateQueue: nil)
    }()

    static func discoverLiveHubs() -> [DaemonHub] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let daemonDir = home.appendingPathComponent(".gemini/antigravity/daemon")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: daemonDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var hubs: [DaemonHub] = []
        for url in files where url.lastPathComponent.hasPrefix("hub_") && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pidNum = json["pid"] as? Int,
                  let token = json["csrfToken"] as? String,
                  !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            let pid = Int32(pidNum)
            guard pid > 0 && kill(pid, 0) == 0 else { continue }

            let httpsPort = json["httpsPort"] as? Int
            let httpPort = json["httpPort"] as? Int
            let origin: String
            if let hp = httpsPort, (1...65535).contains(hp) {
                origin = "https://127.0.0.1:\(hp)"
            } else if let p = httpPort, (1...65535).contains(p) {
                origin = "http://127.0.0.1:\(p)"
            } else {
                continue
            }

            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            hubs.append(DaemonHub(origin: origin, csrfToken: token, pid: pid, mtime: mtime))
        }
        return hubs.sorted { $0.mtime > $1.mtime }
    }

    private static func callRPC(hub: DaemonHub, method: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        guard let url = URL(string: "\(hub.origin)/exa.language_server_pb.LanguageServerService/\(method)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.setValue(hub.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return obj
    }

    static func fetchSnapshot() async throws -> QuotaSnapshot {
        let hubs = discoverLiveHubs()
        guard !hubs.isEmpty else {
            throw NSError(domain: "QuotaHUD", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "未检测到运行中的 Antigravity 服务"
            ])
        }

        var lastError: Error?
        for hub in hubs {
            do {
                async let userRes = callRPC(hub: hub, method: "GetUserStatus")
                async let quotaRes = callRPC(hub: hub, method: "RetrieveUserQuotaSummary")
                let u = try await userRes
                let q = try? await quotaRes
                return parseSnapshot(userStatusRoot: u, quotaSummaryRoot: q)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? URLError(.cannotConnectToHost)
    }

    static func fetchLiveActivity(aliasMap: [String: String]) async -> LiveActivitySnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser

        // 1. Check Codex MCP configuration & real-time bridge state
        let mcpConfigPath = home.appendingPathComponent(".gemini/config/mcp_config.json")
        var mcpConfigured = false
        if let d = try? Data(contentsOf: mcpConfigPath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let servers = j["mcpServers"] as? [String: Any],
           servers["codex"] != nil {
            mcpConfigured = true
        }

        let bridgeStatePath = home.appendingPathComponent(".gemini/config/mcp-servers/codex-bridge/live_state.json")
        var codexViaMCP = false
        var codexActionLabel: String? = nil
        var codexTaskSummary: String? = nil
        var codexRepo: String? = nil
        var codexWorktree = false
        var lastHandoff: String? = nil

        if let d = try? Data(contentsOf: bridgeStatePath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            lastHandoff = j["lastHandoff"] as? String
            let active = (j["active"] as? Bool) ?? false
            let pidNum = (j["pid"] as? Int) ?? 0
            let startedMs = (j["startedAtMs"] as? Double) ?? 0
            let ageSec = (Date().timeIntervalSince1970 * 1000.0 - startedMs) / 1000.0
            let alive = pidNum > 0 && kill(Int32(pidNum), 0) == 0
            if active && alive && ageSec < 660 {
                codexViaMCP = true
                codexActionLabel = (j["actionLabel"] as? String) ?? "MCP 协同执行"
                codexTaskSummary = j["taskSummary"] as? String
                codexRepo = j["repo"] as? String
                codexWorktree = (j["worktree"] as? Bool) ?? false
            }
        }

        let codexStandaloneRunning = !codexViaMCP && isStandaloneCodexRunning()
        let codexRunning = codexViaMCP || codexStandaloneRunning
        if codexStandaloneRunning && codexActionLabel == nil {
            codexActionLabel = "终端独立编码中"
        }

        // 2. Check Antigravity real-time running trajectories & active model
        var agyRunning = false
        var agyModelShort: String? = nil
        var agyActionLabel: String? = nil
        var agyTaskTitle: String? = nil

        if let hub = discoverLiveHubs().first,
           let trajRes = try? await callRPC(hub: hub, method: "GetAllCascadeTrajectories"),
           let summaries = trajRes["trajectorySummaries"] as? [String: [String: Any]] {
            var runningMatch: (id: String, stepCount: Int, title: String?, modified: String)? = nil
            for (cid, info) in summaries {
                let status = (info["status"] as? String) ?? ""
                if status == "CASCADE_RUN_STATUS_RUNNING" {
                    let mod = (info["lastModifiedTime"] as? String) ?? ""
                    let steps = (info["stepCount"] as? Int) ?? 0
                    let title = info["summary"] as? String
                    if runningMatch == nil || mod > runningMatch!.modified {
                        runningMatch = (cid, steps, title, mod)
                    }
                }
            }

            if let active = runningMatch {
                agyRunning = true
                agyTaskTitle = active.title
                agyActionLabel = "思考与推理中"
                if active.stepCount > 0,
                   let stepRes = try? await callRPC(
                    hub: hub,
                    method: "GetCascadeTrajectorySteps",
                    body: [
                        "cascadeId": active.id,
                        "startIndex": max(0, active.stepCount - 4),
                        "endIndex": active.stepCount
                    ]
                   ),
                   let steps = stepRes["steps"] as? [[String: Any]] {
                    for st in steps.reversed() {
                        if agyModelShort == nil,
                           let meta = st["metadata"] as? [String: Any],
                           let gen = meta["generatorModel"] as? String {
                            agyModelShort = shortenModelName(aliasMap[gen] ?? gen)
                        }
                        if let stType = st["type"] as? String,
                           stType != "CORTEX_STEP_TYPE_USER_INPUT" && stType != "CORTEX_STEP_TYPE_SYSTEM_MESSAGE" {
                            agyActionLabel = friendlyStepAction(stType)
                            if agyModelShort != nil { break }
                        }
                    }
                }
            }
        }

        let mode: CollabMode
        if codexViaMCP || (agyRunning && codexRunning) {
            mode = .collaborating
        } else if agyRunning {
            mode = .antigravityBusy
        } else if codexRunning {
            mode = .codexBusy
        } else {
            mode = .idle
        }

        return LiveActivitySnapshot(
            mode: mode,
            agyRunning: agyRunning,
            agyModelShort: agyModelShort,
            agyActionLabel: agyActionLabel,
            agyTaskTitle: agyTaskTitle,
            codexRunning: codexRunning,
            codexViaMCP: codexViaMCP,
            codexActionLabel: codexActionLabel,
            codexTaskSummary: codexTaskSummary,
            codexRepo: codexRepo,
            codexWorktree: codexWorktree,
            mcpConfigured: mcpConfigured,
            lastHandoff: lastHandoff
        )
    }

    private static func isStandaloneCodexRunning() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-x", "codex"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func friendlyStepAction(_ stepType: String) -> String {
        switch stepType {
        case "CORTEX_STEP_TYPE_RUN_COMMAND": return "执行终端命令"
        case "CORTEX_STEP_TYPE_CODE_ACTION": return "编写/修改代码"
        case "CORTEX_STEP_TYPE_VIEW_FILE": return "阅读代码文件"
        case "CORTEX_STEP_TYPE_PLANNER_RESPONSE": return "分析与规划中"
        case "CORTEX_STEP_TYPE_SEARCH_WEB": return "检索网络资料"
        case "CORTEX_STEP_TYPE_MCP_TOOL": return "调用 MCP 工具"
        default: return "执行任务中"
        }
    }

    private static func shortenModelName(_ raw: String) -> String {
        let clean = stripEffortSuffix(raw)
        if clean.hasPrefix("Gemini 4 ") { return String(clean.dropFirst("Gemini ".count)) } // e.g. "4 Neon"
        if clean.hasPrefix("Claude ") { return clean.replacingOccurrences(of: "Claude ", with: "Claude ") }
        if clean.hasPrefix("MODEL_PLACEHOLDER_") { return "AGY" }
        return clean
    }

    private static func pctInt(_ frac: Double?) -> Int? {
        guard let f = frac, f.isFinite else { return nil }
        return max(0, min(100, Int((f * 100.0).rounded())))
    }

    private static func formatCountdown(iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        guard let target = f1.date(from: iso) ?? f2.date(from: iso) else { return nil }
        let diff = Int(target.timeIntervalSinceNow)
        guard diff > 0 else { return nil }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 { return "\(days)天\(hours)小时" }
        if hours > 0 { return "\(hours)小时\(mins)分" }
        return "\(max(1, mins))分钟"
    }

    private static func maskEmail(_ email: String) -> String {
        if let demo = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_EMAIL"], !demo.isEmpty {
            return demo
        }
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2 else { return email }
        let name = String(parts[0])
        let domain = String(parts[1])
        let prefix = String(name.prefix(min(3, name.count)))
        return "\(prefix)***@\(domain)"
    }

    private static func inferVendor(_ label: String, modelId: String) -> String {
        let lower = (label + " " + modelId).lowercased()
        if lower.contains("claude") { return "Anthropic" }
        if lower.contains("gpt") || lower.contains("o1") || lower.contains("o3") { return "OpenAI" }
        return "Google"
    }

    private static func stripEffortSuffix(_ label: String) -> String {
        let suffixes = [" (Low)", " (Medium)", " (High)", " (XHigh)"]
        for s in suffixes where label.hasSuffix(s) {
            return String(label.dropLast(s.count))
        }
        return label
    }

    private static func parseSnapshot(userStatusRoot: [String: Any], quotaSummaryRoot: [String: Any]?) -> QuotaSnapshot {
        let userStatus = (userStatusRoot["userStatus"] as? [String: Any]) ?? userStatusRoot
        let rawEmail = (userStatus["email"] as? String) ?? ""

        var tierName = "Pro"
        if let userTier = userStatus["userTier"] as? [String: Any],
           let name = userTier["name"] as? String, !name.isEmpty {
            tierName = name
        } else if let planStatus = userStatus["planStatus"] as? [String: Any],
                  let planInfo = planStatus["planInfo"] as? [String: Any],
                  let pName = planInfo["planName"] as? String, !pName.isEmpty {
            tierName = pName
        }

        var pools: [PoolItem] = []
        let responseObj = (quotaSummaryRoot?["response"] as? [String: Any]) ?? quotaSummaryRoot
        let rawGroups = (responseObj?["groups"] as? [[String: Any]]) ?? []
        for g in rawGroups {
            let disp = (g["displayName"] as? String) ?? "Pool"
            let lower = disp.lowercased()
            let key = lower.contains("gemini") ? "shared_gemini_main" : (lower.contains("claude") || lower.contains("gpt") ? "shared_3p_pool" : disp)
            let shortTitle = key == "shared_gemini_main" ? "Gemini 模型池" : (key == "shared_3p_pool" ? "Claude / GPT" : disp)

            let rawBuckets = (g["buckets"] as? [[String: Any]]) ?? []
            var buckets: [BucketItem] = []
            for b in rawBuckets {
                let bid = (b["bucketId"] as? String) ?? UUID().uuidString
                let win = (b["window"] as? String) ?? ""
                let frac = (b["remainingFraction"] as? NSNumber)?.doubleValue
                let p = pctInt(frac)
                let resetIso = b["resetTime"] as? String
                buckets.append(BucketItem(
                    id: bid,
                    windowKey: win,
                    label: win == "5h" ? "5小时" : (win == "weekly" ? "7天周额" : disp),
                    fraction: frac,
                    percent: p,
                    percentText: p.map { "\($0)%" } ?? "--",
                    countdown: formatCountdown(iso: resetIso)
                ))
            }
            let fracs = buckets.compactMap { $0.fraction }
            let minF = fracs.min()
            pools.append(PoolItem(
                key: key,
                shortTitle: shortTitle,
                minFraction: minF,
                minPercent: pctInt(minF),
                buckets: buckets
            ))
        }

        let cascade = (userStatus["cascadeModelConfigData"] as? [String: Any]) ?? [:]
        let rawConfigs = (cascade["clientModelConfigs"] as? [[String: Any]]) ?? []
        var seenProducts: [String: Int] = [:]
        var models: [ModelQuotaItem] = []
        var aliasMap: [String: String] = [:]
        var orchestratorFrac: Double? = nil
        var hasOrchestrator = false

        for cfg in rawConfigs {
            guard let label = cfg["label"] as? String else { continue }
            if let moa = cfg["modelOrAlias"] as? [String: Any],
               let alias = moa["model"] as? String {
                aliasMap[alias] = label
            }
            let modelId = (cfg["modelId"] as? String) ?? label
            aliasMap[modelId] = label

            let quotaInfo = cfg["quotaInfo"] as? [String: Any]
            let frac = (quotaInfo?["remainingFraction"] as? NSNumber)?.doubleValue ?? (quotaInfo != nil ? 0.0 : nil)

            if label.lowercased().hasPrefix("orchestrator") {
                hasOrchestrator = true
                if let f = frac {
                    orchestratorFrac = orchestratorFrac.map { min($0, f) } ?? f
                }
                continue
            }

            let baseName = stripEffortSuffix(label)
            let vendor = inferVendor(baseName, modelId: modelId)
            let poolKey = vendor == "Google" ? "shared_gemini_main" : "shared_3p_pool"
            let poolMin = pools.first(where: { $0.key == poolKey })?.minFraction
            let effFrac: Double? = {
                if let f = frac, let pm = poolMin { return min(f, pm) }
                return frac ?? poolMin
            }()

            if let idx = seenProducts[baseName] {
                if let existing = models[idx].modelFraction, let f = frac, f < existing {
                    models[idx] = ModelQuotaItem(
                        id: baseName, name: baseName, vendor: vendor,
                        modelFraction: f, modelPercent: pctInt(f),
                        effectiveFraction: effFrac, effectivePercent: pctInt(effFrac)
                    )
                }
            } else {
                seenProducts[baseName] = models.count
                models.append(ModelQuotaItem(
                    id: baseName, name: baseName, vendor: vendor,
                    modelFraction: frac, modelPercent: pctInt(frac),
                    effectiveFraction: effFrac, effectivePercent: pctInt(effFrac)
                ))
            }
        }

        if hasOrchestrator {
            let poolMin = pools.first(where: { $0.key == "shared_gemini_main" })?.minFraction
            let effFrac: Double? = {
                if let f = orchestratorFrac, let pm = poolMin { return min(f, pm) }
                return orchestratorFrac ?? poolMin
            }()
            models.append(ModelQuotaItem(
                id: "Orchestrator", name: "Orchestrator 编排系列", vendor: "Google",
                modelFraction: orchestratorFrac, modelPercent: pctInt(orchestratorFrac),
                effectiveFraction: effFrac, effectivePercent: pctInt(effFrac)
            ))
        }

        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return QuotaSnapshot(
            maskedEmail: maskEmail(rawEmail),
            rawEmail: rawEmail,
            tierName: tierName,
            updatedAt: df.string(from: Date()),
            pools: pools,
            models: models,
            aliasToModelName: aliasMap
        )
    }
}

// MARK: - ViewModel

@MainActor
final class QuotaViewModel: ObservableObject {
    @Published var pools: [PoolItem] = []
    @Published var models: [ModelQuotaItem] = []
    @Published var activity: LiveActivitySnapshot = .initial
    @Published var maskedEmail: String = ""
    @Published var rawEmail: String = ""
    @Published var revealEmail: Bool = false
    @Published var tierName: String = "Pro"
    @Published var updatedAt: String = "--:--:--"
    @Published var errorMessage: String? = nil
    @Published var isLoading: Bool = false
    @Published var isCompact: Bool = UserDefaults.standard.bool(forKey: "QuotaHUD_IsCompact")
    @Published var showEffectiveCap: Bool = false
    @Published var showCollabGuide: Bool = false

    var onStatusSummaryChanged: ((String) -> Void)?
    var onLayoutNeeded: ((Bool) -> Void)?

    private var quotaTimer: Timer?
    private var activityTimer: Timer?
    private var aliasMap: [String: String] = [:]
    private var isPollingActivity = false

    func startPolling() {
        if let forceCompact = ProcessInfo.processInfo.environment["QUOTA_HUD_START_COMPACT"] {
            isCompact = (forceCompact == "1")
        }
        if ProcessInfo.processInfo.environment["QUOTA_HUD_SHOW_GUIDE"] == "1" {
            showCollabGuide = true
        }
        refresh()
        pollActivity()

        quotaTimer?.invalidate()
        quotaTimer = Timer.scheduledTimer(withTimeInterval: 45.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }

        activityTimer?.invalidate()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollActivity() }
        }
    }

    func toggleCompact() {
        isCompact.toggle()
        UserDefaults.standard.set(isCompact, forKey: "QuotaHUD_IsCompact")
        onLayoutNeeded?(true)
    }

    func toggleCollabGuide() {
        showCollabGuide.toggle()
        onLayoutNeeded?(true)
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true

        Task {
            do {
                let snap = try await AntigravityLocalClient.fetchSnapshot()
                self.isLoading = false
                self.pools = snap.pools
                self.models = snap.models
                self.aliasMap = snap.aliasToModelName
                self.maskedEmail = snap.maskedEmail
                self.rawEmail = snap.rawEmail
                self.tierName = snap.tierName
                self.updatedAt = snap.updatedAt
                self.errorMessage = nil
                self.activity = await AntigravityLocalClient.fetchLiveActivity(aliasMap: self.aliasMap)
                self.onStatusSummaryChanged?(self.makeMenuBarText())
            } catch {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.onStatusSummaryChanged?("⚡ 离线")
            }
        }
    }

    func pollActivity() {
        guard !isPollingActivity else { return }
        isPollingActivity = true
        let mapCopy = aliasMap
        Task {
            let live = await AntigravityLocalClient.fetchLiveActivity(aliasMap: mapCopy)
            self.isPollingActivity = false
            let modeChanged = (self.activity.mode != live.mode) || (self.activity.compactBadgeText != live.compactBadgeText)
            self.activity = live
            if modeChanged {
                self.onStatusSummaryChanged?(self.makeMenuBarText())
            }
        }
    }

    private func makeMenuBarText() -> String {
        let g = pools.first(where: { $0.key == "shared_gemini_main" })?.minPercent
        let c = pools.first(where: { $0.key == "shared_3p_pool" })?.minPercent
        let suffix: String
        switch activity.mode {
        case .collaborating: suffix = " · AGY⇄Codex"
        case .antigravityBusy: suffix = " · AGY"
        case .codexBusy: suffix = " · Codex"
        case .idle: suffix = ""
        }
        if let g, let c { return "⚡ G:\(g)% C:\(c)%\(suffix)" }
        if let g { return "⚡ \(g)%\(suffix)" }
        return "⚡ Quota\(suffix)"
    }
}

// MARK: - Color Helpers

func quotaColor(_ frac: Double?) -> Color {
    guard let f = frac else { return Color.gray }
    if f >= 0.60 { return Color(red: 0.20, green: 0.84, blue: 0.56) }
    if f >= 0.25 { return Color(red: 0.98, green: 0.72, blue: 0.22) }
    return Color(red: 0.97, green: 0.36, blue: 0.38)
}

func vendorBadgeColor(_ vendor: String) -> Color {
    switch vendor {
    case "Google": return Color(red: 0.33, green: 0.64, blue: 0.98)
    case "Anthropic": return Color(red: 0.92, green: 0.56, blue: 0.34)
    case "OpenAI": return Color(red: 0.28, green: 0.80, blue: 0.66)
    default: return Color.secondary
    }
}

// MARK: - UI Components

struct RingGauge: View {
    let fraction: Double?
    let size: CGFloat
    let lineWidth: CGFloat
    let centerText: String

    var body: some View {
        let f = max(0.0, min(1.0, fraction ?? 0.0))
        let col = quotaColor(fraction)
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: f)
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [col.opacity(0.75), col]), center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if !centerText.isEmpty {
                Text(centerText)
                    .font(.system(size: size * 0.27, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
            }
        }
        .frame(width: size, height: size)
    }
}

struct HUDIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .opacity(configuration.isPressed ? 0.75 : 1.0)
    }
}

struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    var buttonSize: CGFloat = 24
    var iconSize: CGFloat = 11
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundColor(.white.opacity(0.90))
                .frame(width: buttonSize, height: buttonSize)
                .background(Circle().fill(Color.white.opacity(0.10)))
                .contentShape(Rectangle())
        }
        .buttonStyle(HUDIconButtonStyle())
        .help(helpText)
    }
}

// MARK: - Animated Paper Airplane Bridge (AGY ⇄ Codex)

struct CollabFlowBridgeView: View {
    let mode: CollabMode
    let codexViaMCP: Bool
    let mcpConfigured: Bool
    let forcePreviewPhase: Double?

    var body: some View {
        let isFlying = (mode == .collaborating) || (forcePreviewPhase != nil)
        if isFlying {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: forcePreviewPhase != nil)) { timeline in
                let rawPhase: Double = forcePreviewPhase ?? (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6)
                flyingCanvas(phase: rawPhase)
            }
            .frame(width: 62, height: 38)
        } else {
            staticBridge
                .frame(width: 62, height: 38)
        }
    }

    private func flyingCanvas(phase: Double) -> some View {
        let goingRight = phase < 0.5
        let u = goingRight ? (phase * 2.0) : ((phase - 0.5) * 2.0) // 0...1 along active arc
        let easeU = u * u * (3.0 - 2.0 * u) // smoothstep
        let planeColor = goingRight
            ? Color(red: 0.45, green: 0.72, blue: 1.0) // AGY -> Codex 蓝紫
            : Color(red: 0.24, green: 0.90, blue: 0.70) // Codex -> AGY 翡翠青

        let w: CGFloat = 62
        let h: CGFloat = 38
        let startX: CGFloat = goingRight ? 6 : (w - 6)
        let endX: CGFloat   = goingRight ? (w - 6) : 6
        let midY: CGFloat   = goingRight ? 13 : 22
        let arcLift: CGFloat = goingRight ? -9 : 9

        func arcPoint(_ t: Double) -> CGPoint {
            let tt = CGFloat(max(0, min(1, t)))
            let inv = 1.0 - tt
            let x = inv * inv * startX + 2 * inv * tt * (w * 0.5) + tt * tt * endX
            let y = inv * inv * midY + 2 * inv * tt * (midY + arcLift) + tt * tt * midY
            return CGPoint(x: x, y: y)
        }

        let pos = arcPoint(easeU)
        let ahead = arcPoint(min(1.0, easeU + 0.04))
        let behind = arcPoint(max(0.0, easeU - 0.04))
        let angleRad = atan2(ahead.y - behind.y, ahead.x - behind.x)
        // SF Symbol `paperplane.fill` points up-right (-45 deg), so +45 deg aligns tip to +X
        let angleDeg = Double(angleRad * 180.0 / .pi) + 45.0

        return ZStack {
            // Subtle dual curved dashed flight paths
            Path { p in
                p.move(to: CGPoint(x: 6, y: 13))
                p.addQuadCurve(to: CGPoint(x: w - 6, y: 13), control: CGPoint(x: w * 0.5, y: 4))
            }
            .stroke(
                Color(red: 0.45, green: 0.72, blue: 1.0).opacity(goingRight ? 0.55 : 0.16),
                style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])
            )

            Path { p in
                p.move(to: CGPoint(x: w - 6, y: 22))
                p.addQuadCurve(to: CGPoint(x: 6, y: 22), control: CGPoint(x: w * 0.5, y: 31))
            }
            .stroke(
                Color(red: 0.24, green: 0.90, blue: 0.70).opacity(goingRight ? 0.16 : 0.55),
                style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])
            )

            // 3 fading glowing contrail dots trailing behind the paper airplane
            ForEach(1..<4, id: \.self) { idx in
                let trailT = easeU - Double(idx) * 0.085
                if trailT > 0.02 {
                    let tp = arcPoint(trailT)
                    let dotSize = CGFloat(4.2 - Double(idx) * 0.9)
                    Circle()
                        .fill(planeColor.opacity(0.75 - Double(idx) * 0.20))
                        .frame(width: dotSize, height: dotSize)
                        .position(tp)
                }
            }

            // Flying paper airplane
            Image(systemName: "paperplane.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(planeColor)
                .shadow(color: planeColor.opacity(0.85), radius: 3)
                .rotationEffect(.degrees(angleDeg))
                .position(pos)

            // Direction micro-label at bottom
            Text(goingRight ? (codexViaMCP ? "MCP派单" : "协同中") : "回传中")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundColor(planeColor.opacity(0.90))
                .position(x: w * 0.5, y: h - 3.5)
        }
    }

    private var staticBridge: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                Circle()
                    .fill(mode == .antigravityBusy ? Color(red: 0.30, green: 0.70, blue: 1.0) : Color.white.opacity(0.25))
                    .frame(width: 4, height: 4)
                Rectangle()
                    .fill(Color.white.opacity(mcpConfigured ? 0.25 : 0.10))
                    .frame(width: 12, height: 1)
                Image(systemName: "paperplane")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(mcpConfigured ? Color.white.opacity(0.55) : Color.white.opacity(0.25))
                Rectangle()
                    .fill(Color.white.opacity(mcpConfigured ? 0.25 : 0.10))
                    .frame(width: 12, height: 1)
                Circle()
                    .fill(mode == .codexBusy ? Color(red: 0.20, green: 0.86, blue: 0.66) : Color.white.opacity(0.25))
                    .frame(width: 4, height: 4)
            }
            Text(mcpConfigured ? "MCP 就绪" : "未连 MCP")
                .font(.system(size: 7.8, weight: .medium))
                .foregroundColor(.white.opacity(0.38))
        }
    }
}

// MARK: - Live AI Activity & Collaboration Card

struct LiveCollabCardView: View {
    @ObservedObject var vm: QuotaViewModel

    private var previewPhase: Double? {
        guard let raw = ProcessInfo.processInfo.environment["QUOTA_HUD_PLANE_PHASE"],
              let v = Double(raw) else { return nil }
        return v
    }

    var body: some View {
        let act = vm.activity
        VStack(alignment: .leading, spacing: 7) {
            // Card Header
            HStack(spacing: 6) {
                Circle()
                    .fill(act.badgeColor)
                    .frame(width: 7, height: 7)
                Text(statusHeadline(act))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(action: { vm.toggleCollabGuide() }) {
                    HStack(spacing: 3) {
                        Text(vm.showCollabGuide ? "收起协作图" : "如何协同")
                        Image(systemName: vm.showCollabGuide ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.56, green: 0.80, blue: 1.0))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color(red: 0.25, green: 0.55, blue: 0.95).opacity(0.22)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            // Two Live AI Nodes + Animated Flying Paper Airplane Bridge
            HStack(spacing: 4) {
                aiNodePill(
                    title: "Antigravity",
                    subtitle: act.agyRunning
                        ? "\(act.agyModelShort ?? "运行中") · \(act.agyActionLabel ?? "工作中")"
                        : "主控台 · 待命",
                    active: act.agyRunning,
                    accent: Color(red: 0.28, green: 0.68, blue: 1.0)
                )

                CollabFlowBridgeView(
                    mode: act.mode,
                    codexViaMCP: act.codexViaMCP,
                    mcpConfigured: act.mcpConfigured,
                    forcePreviewPhase: previewPhase
                )

                aiNodePill(
                    title: "Codex",
                    subtitle: act.codexRunning
                        ? "\(act.codexActionLabel ?? "编码中")\(act.codexWorktree ? " · WT" : "")"
                        : (act.mcpConfigured ? "代码引擎 · 就绪" : "未接入 MCP"),
                    active: act.codexRunning,
                    accent: Color(red: 0.20, green: 0.86, blue: 0.66)
                )
            }

            // Live Task or Last Handoff Line
            if act.codexRunning, let summary = act.codexTaskSummary, !summary.isEmpty {
                Text("⚡ 正在交接：\(summary)")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color(red: 0.78, green: 0.66, blue: 1.0))
                    .lineLimit(1)
            } else if let handoff = act.lastHandoff, !handoff.isEmpty {
                Text("最近协同：\(handoff)")
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.48))
                    .lineLimit(1)
            }

            // Expandable "How You Work Together" Flow Diagram
            if vm.showCollabGuide {
                Divider().background(Color.white.opacity(0.10))
                VStack(alignment: .leading, spacing: 4.5) {
                    collabStepRow(
                        num: "1",
                        color: Color(red: 0.30, green: 0.68, blue: 1.0),
                        title: "Antigravity 主控台",
                        detail: "理解需求 · 架构设计 · 浏览器/视觉验收 · 多模态与办公"
                    )
                    collabStepRow(
                        num: "2",
                        color: Color(red: 0.66, green: 0.48, blue: 1.0),
                        title: "MCP 桥接派单",
                        detail: "按需调用 codex_exec / worktree 并行隔离 / codex_review"
                    )
                    collabStepRow(
                        num: "3",
                        color: Color(red: 0.20, green: 0.84, blue: 0.58),
                        title: "共享 AGENTS.md 回传验收",
                        detail: "遵守同一份项目规范，Codex 产出自动交回 Antigravity 交付"
                    )
                }
                .padding(.top, 2)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(act.mode == .idle ? Color.white.opacity(0.10) : act.badgeColor.opacity(0.45), lineWidth: 0.9)
                )
        )
    }

    private func statusHeadline(_ act: LiveActivitySnapshot) -> String {
        switch act.mode {
        case .collaborating: return "双 AI 实时协同中 (Antigravity ⇄ Codex)"
        case .antigravityBusy: return "当前干活中：Antigravity (\(act.agyModelShort ?? "运行中"))"
        case .codexBusy: return "当前干活中：OpenAI Codex"
        case .idle: return act.mcpConfigured ? "实时状态：双方待命 · MCP 协同就绪" : "实时状态：待命中"
        }
    }

    private func aiNodePill(title: String, subtitle: String, active: Bool, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(active ? accent : Color.white.opacity(0.28))
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white.opacity(active ? 1.0 : 0.72))
            }
            Text(subtitle)
                .font(.system(size: 9.2, weight: active ? .semibold : .regular))
                .foregroundColor(active ? accent : .white.opacity(0.48))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? accent.opacity(0.14) : Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(active ? accent.opacity(0.45) : Color.white.opacity(0.07), lineWidth: 0.8)
                )
        )
    }

    private func collabStepRow(num: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(num)
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .frame(width: 15, height: 15)
                .background(Circle().fill(color.opacity(0.85)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white.opacity(0.92))
                Text(detail)
                    .font(.system(size: 9.2))
                    .foregroundColor(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PoolCardView: View {
    let pool: PoolItem

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                RingGauge(
                    fraction: pool.minFraction,
                    size: 36,
                    lineWidth: 4.2,
                    centerText: pool.minPercent.map { "\($0)%" } ?? "--"
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(pool.shortTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.95))
                        .lineLimit(1)
                    Text("最低可用池")
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.50))
                }
                Spacer(minLength: 0)
            }

            Divider().background(Color.white.opacity(0.10))

            VStack(spacing: 5) {
                ForEach(pool.buckets) { b in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(b.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.75))
                            Spacer()
                            Text(b.percentText)
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundColor(quotaColor(b.fraction))
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule()
                                    .fill(quotaColor(b.fraction))
                                    .frame(width: max(3, geo.size.width * CGFloat(max(0, min(1, b.fraction ?? 0)))))
                            }
                        }
                        .frame(height: 4)

                        if let cd = b.countdown, !cd.isEmpty {
                            Text("↻ \(cd)后重置")
                                .font(.system(size: 9.2))
                                .foregroundColor(.white.opacity(0.45))
                                .lineLimit(1)
                        } else {
                            Text("满额待命")
                                .font(.system(size: 9.2))
                                .foregroundColor(.white.opacity(0.38))
                        }
                    }
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
    }
}

struct QuotaDashboardView: View {
    @ObservedObject var vm: QuotaViewModel
    var onCloseToMenuBar: () -> Void

    var body: some View {
        if vm.isCompact {
            compactCapsule
        } else {
            expandedDashboard
        }
    }

    private var compactCapsule: some View {
        HStack(spacing: 14) {
            // Live active AI pill (2x legible font + flying paperplane when collaborating)
            HStack(spacing: 7) {
                if vm.activity.mode == .collaborating {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { tl in
                        let p = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.0) / 2.0
                        let goRight = p < 0.5
                        let u = goRight ? p * 2.0 : (p - 0.5) * 2.0
                        let xOff = CGFloat((goRight ? (u - 0.5) : (0.5 - u)) * 12.0)
                        let rot = goRight ? 45.0 : -135.0
                        HStack(spacing: 6) {
                            Text("AGY")
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .foregroundColor(Color(red: 0.45, green: 0.74, blue: 1.0))
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(goRight ? Color(red: 0.55, green: 0.75, blue: 1.0) : Color(red: 0.24, green: 0.90, blue: 0.70))
                                .rotationEffect(.degrees(rot))
                                .offset(x: xOff, y: goRight ? -1.5 : 1.5)
                                .frame(width: 24)
                            Text("Codex")
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .foregroundColor(Color(red: 0.24, green: 0.90, blue: 0.70))
                        }
                    }
                    .fixedSize()
                } else {
                    Circle()
                        .fill(vm.errorMessage == nil ? vm.activity.badgeColor : Color.orange)
                        .frame(width: 11, height: 11)
                    Text(vm.activity.compactBadgeText)
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundColor(vm.activity.mode == .idle ? .white.opacity(0.75) : vm.activity.badgeColor)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(vm.activity.badgeColor.opacity(vm.activity.mode == .idle ? 0.12 : 0.20))
            )

            ForEach(vm.pools) { pool in
                HStack(spacing: 8) {
                    RingGauge(
                        fraction: pool.minFraction,
                        size: 34,
                        lineWidth: 4.5,
                        centerText: ""
                    )
                    Text(pool.key == "shared_gemini_main" ? "Gemini" : "Claude")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white.opacity(0.95))
                        .fixedSize()
                    Text(pool.minPercent.map { "\($0)%" } ?? "--")
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundColor(quotaColor(pool.minFraction))
                        .monospacedDigit()
                        .fixedSize()
                }
            }

            Spacer(minLength: 4)

            HeaderIconButton(
                systemName: "arrow.clockwise",
                helpText: "立即刷新额度",
                buttonSize: 34,
                iconSize: 16
            ) {
                vm.refresh()
            }
            HeaderIconButton(
                systemName: "chevron.down",
                helpText: "展开完整仪表盘",
                buttonSize: 34,
                iconSize: 16
            ) {
                vm.toggleCompact()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .fixedSize(horizontal: true, vertical: true)
        .background(glassBackground(cornerRadius: 32))
    }

    private var expandedDashboard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(vm.errorMessage == nil ? vm.activity.badgeColor : Color.orange)
                    .frame(width: 8, height: 8)
                Text("模型剩余额度")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)

                Text(vm.tierName.replacingOccurrences(of: "Google AI ", with: ""))
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundColor(Color(red: 0.45, green: 0.78, blue: 1.0))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(red: 0.25, green: 0.55, blue: 0.95).opacity(0.25)))

                Spacer(minLength: 4)

                Button(action: { vm.showEffectiveCap.toggle() }) {
                    Text(vm.showEffectiveCap ? "有效上限" : "单模型")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("切换显示『单模型窗口余量』或『叠加7天池后的实际可用上限』")

                HeaderIconButton(
                    systemName: vm.isLoading ? "ellipsis" : "arrow.clockwise",
                    helpText: "立即刷新"
                ) {
                    vm.refresh()
                }

                HeaderIconButton(
                    systemName: "minus",
                    helpText: "折叠为右上角迷你胶囊"
                ) {
                    vm.toggleCompact()
                }

                HeaderIconButton(
                    systemName: "xmark",
                    helpText: "收起至系统菜单栏（点击菜单栏 ⚡ 图标可随时重新打开）"
                ) {
                    onCloseToMenuBar()
                }
            }

            if let err = vm.errorMessage {
                Text("⚠️ \(err)")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
            }

            // Live AI Working Status & Collaboration Card
            LiveCollabCardView(vm: vm)

            if !vm.pools.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(vm.pools) { pool in
                        PoolCardView(pool: pool)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5.5) {
                HStack {
                    Text("各模型实时余量")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer()
                    Text(vm.showEffectiveCap ? "综合周池上限" : "模型5h窗口")
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.42))
                }
                .padding(.horizontal, 2)

                ForEach(vm.models) { m in
                    let dispFrac = vm.showEffectiveCap ? m.effectiveFraction : m.modelFraction
                    let dispPct  = vm.showEffectiveCap ? m.effectivePercent  : m.modelPercent
                    HStack(spacing: 7) {
                        Circle()
                            .fill(vendorBadgeColor(m.vendor))
                            .frame(width: 6, height: 6)

                        Text(m.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.92))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.11))
                                Capsule()
                                    .fill(quotaColor(dispFrac))
                                    .frame(width: max(3, geo.size.width * CGFloat(max(0, min(1, dispFrac ?? 0)))))
                            }
                        }
                        .frame(width: 68, height: 5)

                        Text(dispPct.map { "\($0)%" } ?? "--")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundColor(quotaColor(dispFrac))
                            .monospacedDigit()
                            .frame(width: 36, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.035))
                    )
                }
            }

            HStack {
                Button(action: { vm.revealEmail.toggle() }) {
                    let displayMail = vm.revealEmail ? vm.rawEmail : vm.maskedEmail
                    Text(displayMail.isEmpty ? "Antigravity Local Host" : displayMail)
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.46))
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击切换邮箱脱敏/完整显示")

                Spacer()
                Text("按住任意处拖动 · 更新 \(vm.updatedAt)")
                    .font(.system(size: 9.2, design: .monospaced))
                    .foregroundColor(.white.opacity(0.42))
            }
            .padding(.top, 2)
        }
        .padding(13)
        .frame(width: 376)
        .background(glassBackground(cornerRadius: 16))
    }

    private func glassBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(red: 0.09, green: 0.10, blue: 0.14).opacity(0.90))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            )
    }
}

// MARK: - First-Mouse Interactive HostingView & Smooth-Drag Floating Panel

final class InteractiveHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

final class FloatingQuotaPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onUserDraggedWindow: ((NSRect) -> Void)?
    private var mouseDownScreenPoint: NSPoint?
    private var mouseDownWindowOrigin: NSPoint?
    private var didDragBeyondThreshold = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDownScreenPoint = NSEvent.mouseLocation
            mouseDownWindowOrigin = frame.origin
            didDragBeyondThreshold = false
            super.sendEvent(event)

        case .leftMouseDragged:
            if let startMouse = mouseDownScreenPoint, let startOrigin = mouseDownWindowOrigin {
                let cur = NSEvent.mouseLocation
                let dx = cur.x - startMouse.x
                let dy = cur.y - startMouse.y
                if didDragBeyondThreshold || hypot(dx, dy) > 3.5 {
                    didDragBeyondThreshold = true
                    let nextOrigin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    setFrameOrigin(nextOrigin)
                    onUserDraggedWindow?(frame)
                    return
                }
            }
            super.sendEvent(event)

        case .leftMouseUp:
            let wasDragging = didDragBeyondThreshold
            mouseDownScreenPoint = nil
            mouseDownWindowOrigin = nil
            didDragBeyondThreshold = false
            if wasDragging {
                if let cancelEvent = NSEvent.mouseEvent(
                    with: .leftMouseUp,
                    location: NSPoint(x: -1000, y: -1000),
                    modifierFlags: [],
                    timestamp: event.timestamp,
                    windowNumber: windowNumber,
                    context: nil,
                    eventNumber: event.eventNumber,
                    clickCount: 0,
                    pressure: 0
                ) {
                    super.sendEvent(cancelEvent)
                }
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }
}

// MARK: - App Lifecycle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let vm = QuotaViewModel()
    var panel: FloatingQuotaPanel!
    var statusItem: NSStatusItem!
    let snapshotOutputPath: String? = ProcessInfo.processInfo.environment["QUOTA_HUD_SNAPSHOT"]

    private let kAnchorMaxX = "QuotaHUD_AnchorMaxX"
    private let kAnchorMaxY = "QuotaHUD_AnchorMaxY"
    private let kHasCustomAnchor = "QuotaHUD_HasCustomAnchor"

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupFloatingPanel()

        vm.onStatusSummaryChanged = { [weak self] text in
            self?.statusItem.button?.title = text
            self?.resizeKeepingCurrentTopRightAnchor(animated: false)
            if let snapPath = self?.snapshotOutputPath {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    self?.exportSnapshotAndExit(to: snapPath)
                }
            }
        }
        vm.onLayoutNeeded = { [weak self] animated in
            self?.resizeKeepingCurrentTopRightAnchor(animated: animated)
        }

        vm.startPolling()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        return true
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.title = "⚡ 加载中..."
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            btn.target = self
            btn.action = #selector(handleStatusBarClick(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanelVisibility()
            return
        }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: panel.isVisible ? "隐藏右上角悬浮盘" : "显示右上角悬浮盘", action: #selector(togglePanelVisibility), keyEquivalent: "")
            menu.addItem(withTitle: vm.isCompact ? "切换为完整仪表盘" : "折叠为迷你胶囊", action: #selector(toggleCompactFromMenu), keyEquivalent: "")
            menu.addItem(withTitle: "立即刷新额度", action: #selector(refreshFromMenu), keyEquivalent: "r")
            menu.addItem(withTitle: "重置回屏幕右上角", action: #selector(resetTopRightPosition), keyEquivalent: "")
            menu.addItem(NSMenuItem.separator())
            menu.addItem(withTitle: "退出模型余量仪表盘", action: #selector(quitApp), keyEquivalent: "q")
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePanelVisibility()
        }
    }

    @objc private func togglePanelVisibility() {
        if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }

    @objc private func toggleCompactFromMenu() {
        if !panel.isVisible { panel.orderFrontRegardless() }
        vm.toggleCompact()
    }

    @objc private func refreshFromMenu() { vm.refresh() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    private func setupFloatingPanel() {
        let rootView = QuotaDashboardView(vm: vm, onCloseToMenuBar: { [weak self] in
            self?.panel.orderOut(nil)
        })
        let hosting = InteractiveHostingView(rootView: rootView)
        hosting.sizingOptions = [.intrinsicContentSize]

        panel = FloatingQuotaPanel(
            contentRect: NSRect(x: 0, y: 0, width: 376, height: 560),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting

        panel.onUserDraggedWindow = { [weak self] newFrame in
            guard let self = self else { return }
            UserDefaults.standard.set(true, forKey: self.kHasCustomAnchor)
            UserDefaults.standard.set(Double(newFrame.maxX), forKey: self.kAnchorMaxX)
            UserDefaults.standard.set(Double(newFrame.maxY), forKey: self.kAnchorMaxY)
        }

        if UserDefaults.standard.bool(forKey: kHasCustomAnchor) {
            let maxX = CGFloat(UserDefaults.standard.double(forKey: kAnchorMaxX))
            let maxY = CGFloat(UserDefaults.standard.double(forKey: kAnchorMaxY))
            applyTopRightAnchor(maxX: maxX, maxY: maxY, animated: false)
        } else {
            resetTopRightPosition()
        }
        panel.orderFrontRegardless()
    }

    @objc private func resetTopRightPosition() {
        UserDefaults.standard.set(false, forKey: kHasCustomAnchor)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        applyTopRightAnchor(maxX: vf.maxX - 16, maxY: vf.maxY - 12, animated: true)
    }

    private func resizeKeepingCurrentTopRightAnchor(animated: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self = self else { return }
            let anchorX: CGFloat
            let anchorY: CGFloat
            if UserDefaults.standard.bool(forKey: self.kHasCustomAnchor) {
                anchorX = CGFloat(UserDefaults.standard.double(forKey: self.kAnchorMaxX))
                anchorY = CGFloat(UserDefaults.standard.double(forKey: self.kAnchorMaxY))
            } else {
                anchorX = self.panel.frame.maxX
                anchorY = self.panel.frame.maxY
            }
            self.applyTopRightAnchor(maxX: anchorX, maxY: anchorY, animated: animated)
        }
    }

    private func applyTopRightAnchor(maxX: CGFloat, maxY: CGFloat, animated: Bool) {
        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? NSSize(width: 376, height: 540)
        let w = max(fitting.width, vm.isCompact ? 360 : 376)
        let h = max(fitting.height, vm.isCompact ? 58 : 220)

        var x = maxX - w
        var y = maxY - h
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            x = min(max(x, vf.minX + 8), vf.maxX - w - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
        }
        panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true, animate: animated)
    }

    private func exportSnapshotAndExit(to path: String) {
        guard let view = panel.contentView else { NSApp.terminate(nil); return }
        panel.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let b = view.bounds
        if let rep = view.bitmapImageRepForCachingDisplay(in: b) {
            view.cacheDisplay(in: b, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
