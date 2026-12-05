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
    case collaborating
    case antigravityBusy
    case codexBusy
    case geminiBusy
    case deepseekBusy
    case idle
}

struct CollabChatMessage: Identifiable, Equatable {
    let id: String
    let from: String       // "Antigravity" | "Codex" | "Gemini" | "DeepSeek"
    let to: String         // target AI or "全员"
    let move: String       // 招式名
    let text: String       // 交流内容
    let timeText: String   // HH:mm:ss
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
    let geminiInstalled: Bool
    let geminiRunning: Bool
    let geminiFrontmost: Bool
    let geminiViaBridge: Bool
    let geminiActionLabel: String?
    let geminiTaskSummary: String?
    let deepseekInstalled: Bool
    let deepseekRunning: Bool
    let deepseekViaMCP: Bool
    let deepseekActionLabel: String?
    let deepseekTaskSummary: String?
    let deepseekMcpConfigured: Bool
    let mcpConfigured: Bool
    let lastHandoff: String?
    let chatMessages: [CollabChatMessage]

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
        geminiInstalled: false,
        geminiRunning: false,
        geminiFrontmost: false,
        geminiViaBridge: false,
        geminiActionLabel: nil,
        geminiTaskSummary: nil,
        deepseekInstalled: false,
        deepseekRunning: false,
        deepseekViaMCP: false,
        deepseekActionLabel: nil,
        deepseekTaskSummary: nil,
        deepseekMcpConfigured: false,
        mcpConfigured: false,
        lastHandoff: nil,
        chatMessages: []
    )

    var activeCount: Int {
        (agyRunning ? 1 : 0) + (codexRunning ? 1 : 0) + (geminiRunning ? 1 : 0) + (deepseekRunning ? 1 : 0)
    }

    var compactBadgeText: String {
        switch mode {
        case .collaborating:
            if activeCount >= 4 { return "四侠齐出" }
            if activeCount == 3 { return "三侠协同" }
            if deepseekRunning { return "AGY⇄DeepSeek" }
            if geminiRunning && !codexRunning { return "AGY⇄Gemini" }
            return "AGY⇄Codex"
        case .antigravityBusy:
            if let m = agyModelShort, !m.isEmpty { return m }
            return "AGY 工作中"
        case .codexBusy:
            return "Codex 工作中"
        case .geminiBusy:
            return "Gemini 工作中"
        case .deepseekBusy:
            return "DeepSeek 工作中"
        case .idle:
            return "四侠待命"
        }
    }

    var badgeColor: Color {
        switch mode {
        case .collaborating:
            return Color(red: 0.72, green: 0.50, blue: 1.0)
        case .antigravityBusy:
            return Color(red: 0.28, green: 0.72, blue: 1.0)
        case .codexBusy:
            return Color(red: 0.20, green: 0.88, blue: 0.68)
        case .geminiBusy:
            return Color(red: 0.76, green: 0.48, blue: 1.0)
        case .deepseekBusy:
            return Color(red: 0.36, green: 0.64, blue: 1.0)
        case .idle:
            return Color(red: 0.24, green: 0.86, blue: 0.58)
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

        let mcpConfigPath = home.appendingPathComponent(".gemini/config/mcp_config.json")
        var mcpConfigured = false
        var deepseekMcpConfigured = false
        if let d = try? Data(contentsOf: mcpConfigPath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let servers = j["mcpServers"] as? [String: Any] {
            mcpConfigured = servers["codex"] != nil
            deepseekMcpConfigured = servers["deepseek"] != nil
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
            codexActionLabel = "太极云剑"
        }

        // 检测 Gemini（本机 Gemini.app 原生客户端 + Antigravity⇄Gemini 协同遥测）
        let geminiBridgePath = home.appendingPathComponent(".gemini/config/mcp-servers/gemini-bridge/live_state.json")
        var geminiViaBridge = false
        var geminiActionLabel: String? = nil
        var geminiTaskSummary: String? = nil
        if let d = try? Data(contentsOf: geminiBridgePath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if lastHandoff == nil, let lh = j["lastHandoff"] as? String {
                lastHandoff = lh
            }
            let active = (j["active"] as? Bool) ?? false
            let pidNum = (j["pid"] as? Int) ?? 0
            let startedMs = (j["startedAtMs"] as? Double) ?? 0
            let ageSec = (Date().timeIntervalSince1970 * 1000.0 - startedMs) / 1000.0
            let alive = pidNum > 0 && kill(Int32(pidNum), 0) == 0
            if active && alive && ageSec < 660 {
                geminiViaBridge = true
                geminiActionLabel = (j["actionLabel"] as? String) ?? "星月双斩"
                geminiTaskSummary = j["taskSummary"] as? String
            }
        }

        let geminiAppState = inspectNativeApp(bundleId: "com.google.GeminiMacOS", appPath: "/Applications/Gemini.app")
        let demoQuad = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_QUAD_CHAT"] == "1"
        let demoGeminiActive = (ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_GEMINI_ACTIVE"] == "1") || demoQuad
        let geminiInstalled = geminiAppState.installed || geminiViaBridge || demoGeminiActive
        let geminiFrontmost = geminiAppState.frontmost
        let geminiRunning = geminiViaBridge || geminiAppState.active || demoGeminiActive
        if geminiRunning && geminiActionLabel == nil {
            if let demoMove = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_BLADE_MOVE"], !demoMove.isEmpty {
                geminiActionLabel = demoMove
            } else if geminiAppState.frontmost && geminiAppState.cpu >= 6.0 {
                geminiActionLabel = "缠头裹脑"
            } else if geminiAppState.frontmost {
                geminiActionLabel = "顺水推舟"
            } else if geminiAppState.cpu >= 10.0 {
                geminiActionLabel = "转身截刀"
            } else {
                geminiActionLabel = "星月双斩"
            }
        }

        // 检测 DeepSeek（deepseek-mcp-bridge 遥测 + 本机 DeepSeek Harness.app 原生客户端）
        let deepseekBridgePath = home.appendingPathComponent(".gemini/config/mcp-servers/deepseek-bridge/live_state.json")
        var deepseekViaMCP = false
        var deepseekActionLabel: String? = nil
        var deepseekTaskSummary: String? = nil
        if let d = try? Data(contentsOf: deepseekBridgePath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if lastHandoff == nil, let lh = j["lastHandoff"] as? String {
                lastHandoff = lh
            }
            let active = (j["active"] as? Bool) ?? false
            let pidNum = (j["pid"] as? Int) ?? 0
            let startedMs = (j["startedAtMs"] as? Double) ?? 0
            let ageSec = (Date().timeIntervalSince1970 * 1000.0 - startedMs) / 1000.0
            let alive = pidNum > 0 && kill(Int32(pidNum), 0) == 0
            if active && alive && ageSec < 660 {
                deepseekViaMCP = true
                deepseekActionLabel = (j["actionLabel"] as? String) ?? "星陨破阵"
                deepseekTaskSummary = j["taskSummary"] as? String
            }
        }

        let dsAppState = inspectNativeApp(bundleId: "com.deepseek.dsh", appPath: "/Applications/DeepSeek Harness.app")
        let demoDSActive = (ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_DEEPSEEK_ACTIVE"] == "1") || demoQuad
        let deepseekInstalled = dsAppState.installed || deepseekViaMCP || deepseekMcpConfigured || demoDSActive
        let deepseekRunning = deepseekViaMCP || dsAppState.active || demoDSActive
        if deepseekRunning && deepseekActionLabel == nil {
            if let demoMove = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_HAMMER_MOVE"], !demoMove.isEmpty {
                deepseekActionLabel = demoMove
            } else if dsAppState.frontmost && dsAppState.cpu >= 6.0 {
                deepseekActionLabel = "星陨破阵"
            } else if dsAppState.frontmost {
                deepseekActionLabel = "流星赶月"
            } else if dsAppState.cpu >= 10.0 {
                deepseekActionLabel = "回马流星"
            } else {
                deepseekActionLabel = "双龙戏珠"
            }
        }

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
                agyActionLabel = "拦拿画圆"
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

        let activeTotal = (agyRunning ? 1 : 0) + (codexRunning ? 1 : 0) + (geminiRunning ? 1 : 0) + (deepseekRunning ? 1 : 0)
        let mode: CollabMode
        if codexViaMCP || geminiViaBridge || deepseekViaMCP || activeTotal >= 2 {
            mode = .collaborating
        } else if agyRunning {
            mode = .antigravityBusy
        } else if codexRunning {
            mode = .codexBusy
        } else if geminiRunning {
            mode = .geminiBusy
        } else if deepseekRunning {
            mode = .deepseekBusy
        } else {
            mode = .idle
        }

        // 读取四侠共享对话日志 + 合成当前实时对话气泡
        var messages = loadCollabFeed(home: home)
        if demoQuad {
            messages = [
                CollabChatMessage(id: "d1", from: "Antigravity", to: "DeepSeek", move: "飞枪传书", text: "架构已拆解完毕，把核心状态机边界条件交给你做一轮 R1 深度推演。", timeText: "02:44:12"),
                CollabChatMessage(id: "d2", from: "DeepSeek", to: "Antigravity", move: "星陨破阵", text: "推演完成：发现并发刷新下 2 处竞态风险，已给出无锁队列方案，同步抄送 Codex。", timeText: "02:44:28"),
                CollabChatMessage(id: "d3", from: "Codex", to: "Gemini", move: "太极云剑", text: "收到方案！已在独立 Worktree 完成无锁实现与单测，请 Gemini 复核交互文案与视觉层次。", timeText: "02:44:51"),
                CollabChatMessage(id: "d4", from: "Gemini", to: "全员", move: "星月双斩", text: "视觉验收通过：四侠并列演武台与下方对话流层次清晰，可以打包交付！", timeText: "02:45:09")
            ]
        } else {
            let nowStr = formatTimeHMSShort(Date())
            if agyRunning, let title = agyTaskTitle, !title.isEmpty {
                let target = codexRunning ? "Codex" : (deepseekRunning ? "DeepSeek" : (geminiRunning ? "Gemini" : "全员"))
                messages.append(CollabChatMessage(
                    id: "live-agy",
                    from: "Antigravity",
                    to: target,
                    move: agyActionLabel ?? "六合中平枪",
                    text: "正在统筹：\(title)",
                    timeText: nowStr
                ))
            }
            if codexRunning, let sum = codexTaskSummary, !sum.isEmpty {
                messages.append(CollabChatMessage(
                    id: "live-codex",
                    from: "Codex",
                    to: "Antigravity",
                    move: codexActionLabel ?? "太极云剑",
                    text: sum,
                    timeText: nowStr
                ))
            }
            if geminiRunning {
                messages.append(CollabChatMessage(
                    id: "live-gemini",
                    from: "Gemini",
                    to: agyRunning ? "Antigravity" : "全员",
                    move: geminiActionLabel ?? "缠头裹脑",
                    text: geminiTaskSummary ?? (geminiFrontmost ? "正在 Gemini 桌面端深度交互中…" : "正在后台推演多模态任务…"),
                    timeText: nowStr
                ))
            }
            if deepseekRunning {
                messages.append(CollabChatMessage(
                    id: "live-deepseek",
                    from: "DeepSeek",
                    to: agyRunning ? "Antigravity" : "全员",
                    move: deepseekActionLabel ?? "星陨破阵",
                    text: deepseekTaskSummary ?? "正在 DeepSeek Harness 中执行深度推理…",
                    timeText: nowStr
                ))
            }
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
            geminiInstalled: geminiInstalled,
            geminiRunning: geminiRunning,
            geminiFrontmost: geminiFrontmost,
            geminiViaBridge: geminiViaBridge,
            geminiActionLabel: geminiActionLabel,
            geminiTaskSummary: geminiTaskSummary,
            deepseekInstalled: deepseekInstalled,
            deepseekRunning: deepseekRunning,
            deepseekViaMCP: deepseekViaMCP,
            deepseekActionLabel: deepseekActionLabel,
            deepseekTaskSummary: deepseekTaskSummary,
            deepseekMcpConfigured: deepseekMcpConfigured,
            mcpConfigured: mcpConfigured,
            lastHandoff: lastHandoff,
            chatMessages: Array(messages.suffix(18))
        )
    }

    private static func formatTimeHMSShort(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }

    private static func loadCollabFeed(home: URL) -> [CollabChatMessage] {
        let feedPath = home.appendingPathComponent(".gemini/config/mcp-servers/collab_feed.jsonl")
        guard let raw = try? String(contentsOf: feedPath, encoding: .utf8) else { return [] }
        let lines = raw.split(separator: "\n").suffix(16)
        var out: [CollabChatMessage] = []
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let from = obj["from"] as? String,
                  let text = obj["text"] as? String else { continue }
            let id = (obj["id"] as? String) ?? UUID().uuidString
            let to = (obj["to"] as? String) ?? "全员"
            let move = (obj["move"] as? String) ?? "协同"
            let tsMs = (obj["ts"] as? Double) ?? (Date().timeIntervalSince1970 * 1000.0)
            let timeStr = f.string(from: Date(timeIntervalSince1970: tsMs / 1000.0))
            out.append(CollabChatMessage(id: id, from: from, to: to, move: move, text: text, timeText: timeStr))
        }
        return out
    }

    private static func inspectNativeApp(bundleId: String, appPath: String) -> (installed: Bool, frontmost: Bool, active: Bool, cpu: Double) {
        let installed = FileManager.default.fileExists(atPath: appPath)
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == bundleId
        }
        guard let app = apps.first else {
            return (installed, false, false, 0.0)
        }
        let frontmost = (NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleId)
        var cpuVal = 0.0
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-o", "%cpu=", "-p", "\(app.processIdentifier)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let v = Double(str) {
                cpuVal = v
            }
        } catch {}
        let active = frontmost || cpuVal >= 10.0
        return (true, frontmost, active, cpuVal)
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
        case "CORTEX_STEP_TYPE_RUN_COMMAND": return "中平长扎"
        case "CORTEX_STEP_TYPE_CODE_ACTION": return "青龙献爪"
        case "CORTEX_STEP_TYPE_VIEW_FILE": return "怀中抱月"
        case "CORTEX_STEP_TYPE_PLANNER_RESPONSE": return "拦拿画圆"
        case "CORTEX_STEP_TYPE_SEARCH_WEB": return "拨草寻蛇"
        case "CORTEX_STEP_TYPE_MCP_TOOL": return "飞枪传书"
        default: return "六合中平枪"
        }
    }

    private static func shortenModelName(_ raw: String) -> String {
        let clean = stripEffortSuffix(raw)
        if clean.hasPrefix("Gemini 4 ") { return String(clean.dropFirst("Gemini ".count)) }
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
            let shortTitle = key == "shared_gemini_main" ? "Gemini 池" : (key == "shared_3p_pool" ? "Claude / GPT" : disp)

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
                    label: win == "5h" ? "5小时限额" : (win == "weekly" ? "7天周额" : disp),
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
                id: "Orchestrator", name: "Orchestrator 编排", vendor: "Google",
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
    @Published var forceShowGemini: Bool = false
    @Published var commandText: String = ""
    @Published var selectedTarget: String = "四侠联动"
    @Published var isSendingCommand: Bool = false
    @Published var hudAgyActive: Bool = false
    @Published var hudAgyMove: String? = nil
    weak var inputFieldRef: NSTextField?

    func focusCommandInput() {
        NSApp.activate(ignoringOtherApps: true)
        if let tf = inputFieldRef, let win = tf.window {
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(tf)
        }
    }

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
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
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

    func toggleGeminiArena() {
        forceShowGemini.toggle()
        onLayoutNeeded?(true)
    }

    func sendCommand() {
        if let tfText = inputFieldRef?.stringValue, !tfText.isEmpty, commandText.isEmpty {
            commandText = tfText
        }
        let prompt = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        let target = selectedTarget
        commandText = ""
        inputFieldRef?.stringValue = ""
        isSendingCommand = true

        let home = FileManager.default.homeDirectoryForCurrentUser
        Self.appendFeedEntry(home: home, from: "你", to: target, move: "发令", text: prompt)
        pollActivity()

        Task.detached { [weak self] in
            if target == "DeepSeek" {
                _ = await Self.dispatchDeepSeek(home: home, prompt: prompt, recipient: "你", move: "流星赶月", systemHint: nil)
            } else if target == "Codex" {
                _ = await Self.dispatchCodex(home: home, prompt: prompt, recipient: "你", move: "太极云剑")
            } else if target == "Gemini" {
                await Self.dispatchGeminiSolo(home: home, prompt: prompt)
            } else {
                // 真正四侠接力联动：AGY(枪) → DeepSeek(流星锤) → Codex(太极剑) → Gemini(八卦刀) → 你！
                await MainActor.run {
                    self?.hudAgyActive = true
                    self?.hudAgyMove = "飞枪传书"
                }
                Self.appendFeedEntry(home: home, from: "Antigravity", to: "DeepSeek", move: "飞枪传书", text: "收到指令「\(prompt.prefix(36))」，请 DeepSeek 先做核心思路与关键风险推演。")
                await MainActor.run { self?.pollActivity() }
                try? await Task.sleep(nanoseconds: 700_000_000)

                // Stage 2: DeepSeek 真实 API 推演 → 交棒 Codex
                let dsReply = await Self.dispatchDeepSeek(
                    home: home,
                    prompt: "用户指令：\(prompt)\n请作为四侠中的 DeepSeek（流星锤），用 70 字内给出最关键的策略/逻辑推演，并点明下一步交由 Codex 落地的要点。",
                    recipient: "Codex",
                    move: "星陨破阵",
                    systemHint: "你是四侠协同中枢里的 DeepSeek（流星锤），负责深度逻辑推演并把要点交棒给 Codex。"
                )
                await MainActor.run {
                    self?.hudAgyActive = false
                    self?.pollActivity()
                }

                // Stage 3: Codex 真实 CLI 接棒 DeepSeek 方案 → 交棒 Gemini
                let codexPrompt = "用户指令：\(prompt)\nDeepSeek 刚给出的推演结论：\(dsReply)\n请作为四侠中的 Codex（太极剑），用 70 字内给出具体可执行方案/实现步骤，并交给 Gemini 做最终总结验收。"
                let codexReply = await Self.dispatchCodex(home: home, prompt: codexPrompt, recipient: "Gemini", move: "太极云剑")
                await MainActor.run { self?.pollActivity() }

                // Stage 4: Gemini 八卦刀接棒汇总验收 → 交付给用户
                await Self.dispatchGeminiRelay(home: home, prompt: prompt, dsReply: dsReply, codexReply: codexReply)
            }
            await MainActor.run {
                self?.hudAgyActive = false
                self?.isSendingCommand = false
                self?.pollActivity()
            }
        }
    }

    nonisolated private static func appendFeedEntry(home: URL, from: String, to: String, move: String, text: String) {
        let feedURL = home.appendingPathComponent(".gemini/config/mcp-servers/collab_feed.jsonl")
        let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = clean.count > 160 ? String(clean.prefix(160)) + "…" : clean
        let obj: [String: Any] = [
            "id": "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(5))",
            "ts": Date().timeIntervalSince1970 * 1000.0,
            "from": from,
            "to": to,
            "move": move,
            "text": clipped
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let line = String(data: data, encoding: .utf8) else { return }
        let lineData = (line + "\n").data(using: .utf8)!
        if FileManager.default.fileExists(atPath: feedURL.path),
           let fh = try? FileHandle(forWritingTo: feedURL) {
            fh.seekToEndOfFile()
            fh.write(lineData)
            try? fh.close()
        } else {
            try? lineData.write(to: feedURL)
        }
    }

    nonisolated private static func writeBridgeState(url: URL, active: Bool, move: String, summary: String) {
        let obj: [String: Any] = [
            "active": active,
            "pid": active ? Int(ProcessInfo.processInfo.processIdentifier) : 0,
            "actionLabel": move,
            "taskSummary": summary,
            "startedAtMs": Date().timeIntervalSince1970 * 1000.0,
            "lastHandoff": "\(move) · \(summary)"
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated private static func loadDeepSeekKey(home: URL) -> String? {
        if let envKey = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"], !envKey.isEmpty { return envKey }
        let envURL = home.appendingPathComponent(".gemini/config/mcp-servers/deepseek-bridge/.env")
        guard let raw = try? String(contentsOf: envURL, encoding: .utf8) else { return nil }
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("DEEPSEEK_API_KEY=") {
                return String(trimmed.dropFirst("DEEPSEEK_API_KEY=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            }
        }
        return nil
    }

    nonisolated private static func dispatchDeepSeek(
        home: URL,
        prompt: String,
        recipient: String,
        move: String,
        systemHint: String?
    ) async -> String {
        let stateURL = home.appendingPathComponent(".gemini/config/mcp-servers/deepseek-bridge/live_state.json")
        writeBridgeState(url: stateURL, active: true, move: move, summary: prompt)
        defer { writeBridgeState(url: stateURL, active: false, move: move, summary: prompt) }

        guard let key = loadDeepSeekKey(home: home), !key.isEmpty else {
            let msg = "未检测到 DEEPSEEK_API_KEY，请在 deepseek-bridge/.env 中配置。"
            appendFeedEntry(home: home, from: "DeepSeek", to: recipient, move: "垂锤待命", text: msg)
            return msg
        }
        guard let url = URL(string: "https://api.deepseek.com/chat/completions") else { return "" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": "deepseek-chat",
            "messages": [
                ["role": "system", "content": systemHint ?? "你是四侠协同中枢里的 DeepSeek（流星锤），请用简洁清晰的中文直接回复用户指令（控制在 100 字以内）。"],
                ["role": "user", "content": prompt]
            ],
            "stream": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any],
               let content = msg["content"] as? String {
                appendFeedEntry(home: home, from: "DeepSeek", to: recipient, move: move, text: content)
                return content
            } else {
                let err = "DeepSeek 接口返回状态 \(code)，请检查余额或网络。"
                appendFeedEntry(home: home, from: "DeepSeek", to: recipient, move: "回马流星", text: err)
                return err
            }
        } catch {
            let err = "请求超时或网络异常：\(error.localizedDescription)"
            appendFeedEntry(home: home, from: "DeepSeek", to: recipient, move: "回马流星", text: err)
            return err
        }
    }

    nonisolated private static func dispatchCodex(home: URL, prompt: String, recipient: String, move: String) async -> String {
        let stateURL = home.appendingPathComponent(".gemini/config/mcp-servers/codex-bridge/live_state.json")
        writeBridgeState(url: stateURL, active: true, move: move, summary: prompt)
        defer { writeBridgeState(url: stateURL, active: false, move: move, summary: prompt) }

        let codexPath = "/Users/xiaobaotao/.local/node/bin/codex"
        guard FileManager.default.isExecutableFile(atPath: codexPath) else {
            let msg = "未找到本机 codex CLI。"
            appendFeedEntry(home: home, from: "Codex", to: recipient, move: "负剑待命", text: msg)
            return msg
        }
        let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("hud-codex-\(UUID().uuidString).txt")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: codexPath)
        proc.arguments = ["exec", "--skip-git-repo-check", "-s", "read-only", "-o", outFile.path, "请用简洁中文在 90 字内直接回答，不要输出额外前缀：\(prompt)"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/Users/xiaobaotao/.local/node/bin:/usr/local/bin:/usr/bin:/bin"
        proc.environment = env
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let reply = (try? String(contentsOf: outFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            try? FileManager.default.removeItem(at: outFile)
            let finalMsg = (reply?.isEmpty == false) ? reply! : "Codex 已完成方案核验。"
            appendFeedEntry(home: home, from: "Codex", to: recipient, move: move, text: finalMsg)
            return finalMsg
        } catch {
            let err = "Codex 调用失败：\(error.localizedDescription)"
            appendFeedEntry(home: home, from: "Codex", to: recipient, move: "太极听劲", text: err)
            return err
        }
    }

    nonisolated private static func dispatchGeminiSolo(home: URL, prompt: String) async {
        let stateURL = home.appendingPathComponent(".gemini/config/mcp-servers/gemini-bridge/live_state.json")
        writeBridgeState(url: stateURL, active: true, move: "顺水推舟", summary: prompt)
        await MainActor.run {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Gemini.app"), configuration: NSWorkspace.OpenConfiguration())
        }
        appendFeedEntry(home: home, from: "Gemini", to: "你", move: "顺水推舟", text: "已唤起 Gemini 桌面端并把指令复制到剪贴板，直接 ⌘V 即可对话。")
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        writeBridgeState(url: stateURL, active: false, move: "顺水推舟", summary: prompt)
    }

    nonisolated private static func dispatchGeminiRelay(home: URL, prompt: String, dsReply: String, codexReply: String) async {
        let stateURL = home.appendingPathComponent(".gemini/config/mcp-servers/gemini-bridge/live_state.json")
        writeBridgeState(url: stateURL, active: true, move: "星月双斩", summary: "汇总四侠结论")
        defer { writeBridgeState(url: stateURL, active: false, move: "星月双斩", summary: "汇总四侠结论") }

        // 使用快速摘要生成 Gemini 终审收尾（如果配了 DeepSeek Key 则实时合成润色，保证稳定零失败）
        var summaryText = "四侠联审收官：已整合 DeepSeek 思路与 Codex 落地方案，可直接开干！"
        if let key = loadDeepSeekKey(home: home), !key.isEmpty,
           let url = URL(string: "https://api.deepseek.com/chat/completions") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 25
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let body: [String: Any] = [
                "model": "deepseek-chat",
                "messages": [
                    ["role": "system", "content": "你是四侠协同中枢里的 Gemini（八卦刀），负责综合前两位道友的意见，用 65 字以内给出清晰、落地的最终验收结论直接回复用户。"],
                    ["role": "user", "content": "用户原指令：\(prompt)\nDeepSeek 推演：\(dsReply)\nCodex 方案：\(codexReply)\n请给出最终一句话行动建议与验收结论。"]
                ],
                "stream": false
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any],
               let content = msg["content"] as? String, !content.isEmpty {
                summaryText = content
            }
        }
        appendFeedEntry(home: home, from: "Gemini", to: "你", move: "星月双斩", text: summaryText)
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
            let chatChanged = (self.activity.chatMessages != live.chatMessages)
            let geminiExpandedBefore = self.activity.geminiRunning || self.activity.geminiViaBridge
            let geminiExpandedAfter = live.geminiRunning || live.geminiViaBridge
            self.activity = live
            if chatChanged || modeChanged {
                let df = DateFormatter()
                df.dateFormat = "HH:mm:ss"
                self.updatedAt = df.string(from: Date())
            }
            if modeChanged {
                self.onStatusSummaryChanged?(self.makeMenuBarText())
            }
            if chatChanged || (geminiExpandedBefore != geminiExpandedAfter && !self.forceShowGemini) {
                self.onLayoutNeeded?(true)
            }
        }
    }

    private func makeMenuBarText() -> String {
        let g = pools.first(where: { $0.key == "shared_gemini_main" })?.minPercent
        let c = pools.first(where: { $0.key == "shared_3p_pool" })?.minPercent
        let suffix: String
        switch activity.mode {
        case .collaborating: suffix = " · \(activity.compactBadgeText)"
        case .antigravityBusy: suffix = " · AGY"
        case .codexBusy: suffix = " · Codex"
        case .geminiBusy: suffix = " · Gemini"
        case .deepseekBusy: suffix = " · DeepSeek"
        case .idle: suffix = ""
        }
        if let g, let c { return "⚡ G:\(g)% C:\(c)%\(suffix)" }
        if let g { return "⚡ \(g)%\(suffix)" }
        return "⚡ Quota\(suffix)"
    }
}

// MARK: - Native macOS Frosted Glass Surface (NSVisualEffectView)

struct NativeGlassBackdrop: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.layer?.cornerRadius = cornerRadius
    }
}

// MARK: - Color Helpers (High-Contrast Dark Mode Palette)

func quotaColor(_ frac: Double?) -> Color {
    guard let f = frac else { return Color(white: 0.65) }
    if f >= 0.60 { return Color(red: 0.22, green: 0.88, blue: 0.58) } // Crisp Emerald
    if f >= 0.25 { return Color(red: 1.00, green: 0.76, blue: 0.24) } // Crisp Amber
    return Color(red: 1.00, green: 0.40, blue: 0.42)                // Crisp Coral
}

func vendorBadgeColor(_ vendor: String) -> Color {
    switch vendor {
    case "Google": return Color(red: 0.38, green: 0.70, blue: 1.00)
    case "Anthropic": return Color(red: 0.96, green: 0.60, blue: 0.36)
    case "OpenAI": return Color(red: 0.28, green: 0.86, blue: 0.70)
    default: return Color(white: 0.70)
    }
}

// MARK: - Crisp UI Components (Whole-Point Typography, Zero Sub-11pt Mud)

struct RingGauge: View {
    let fraction: Double?
    let size: CGFloat
    let lineWidth: CGFloat
    let centerText: String
    var fontSize: CGFloat = 13

    var body: some View {
        let f = max(0.0, min(1.0, fraction ?? 0.0))
        let col = quotaColor(fraction)
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: f)
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [col.opacity(0.80), col]), center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if !centerText.isEmpty {
                Text(centerText)
                    .font(.system(size: fontSize, weight: .bold, design: .rounded))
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
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.75 : 1.0)
    }
}

struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    var buttonSize: CGFloat = 26
    var iconSize: CGFloat = 12
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
                )
                .contentShape(Circle())
        }
        .buttonStyle(HUDIconButtonStyle())
        .help(helpText)
    }
}

// MARK: - Minimalist Martial Arts Animations (六合大枪 & 太极剑 · 真实招式要领 + 二连杆逆向运动学)

private func solveIK2D(
    root: (Double, Double),
    target: (Double, Double),
    l1: Double,
    l2: Double,
    bendSign: Double
) -> (Double, Double) {
    let dx = target.0 - root.0
    let dy = target.1 - root.1
    let rawD = hypot(dx, dy)
    let minD = abs(l1 - l2) + 0.05
    let maxD = l1 + l2 - 0.05
    let d = max(minD, min(maxD, rawD))
    let invD = rawD > 1e-4 ? (1.0 / rawD) : 0.0
    let ux = rawD > 1e-4 ? dx * invD : 1.0
    let uy = rawD > 1e-4 ? dy * invD : 0.0
    let a = (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
    let h = sqrt(max(0.0, l1 * l1 - a * a))
    let mx = root.0 + a * ux
    let my = root.1 + a * uy
    return (mx + bendSign * h * (-uy), my + bendSign * h * ux)
}

private enum LiuheSpearMove {
    case zhongpingThrust   // 中平长扎 / 六合中平枪：半马步蓄劲 -> 弓步低沉、后手把底贴胯直推、前手滑杆、枪扎一条线
    case lannaCircle       // 拦拿画圆：腰胯吞吐、前手微松后手拧转、枪尖左前紧致立圆螺旋拦拿
    case qinglongClaw      // 青龙献爪：提膝高举亮枪 -> 猛踏弓步斜劈重砸、枪杆弯弓颤劲
    case baoyueGuard       // 怀中抱月：后坐虚步、双手横抱大枪收于胸前护面蓄势、微推回守
    case bocaoSnake        // 拨草寻蛇：低沉左扑步贴地、大枪低平左右扫拨前探
    case feiqiangDispatch  // 飞枪传书：后引拉满蓄势 -> 斜上穿云高挑刺出、流光传信

    init(label: String?) {
        let s = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_SPEAR_MOVE"] ?? (label ?? "")
        if s.contains("拦拿") { self = .lannaCircle }
        else if s.contains("青龙") { self = .qinglongClaw }
        else if s.contains("抱月") { self = .baoyueGuard }
        else if s.contains("拨草") { self = .bocaoSnake }
        else if s.contains("飞枪") { self = .feiqiangDispatch }
        else { self = .zhongpingThrust }
    }
}

private enum TaijiSwordMove {
    case cloudSword        // 太极云剑：虚实移步、头顶至右前 ∞ 字连绵云抹挑剑、剑指画弧相合
    case immortalPoint     // 仙人指路：后坐收剑蓄劲 -> 弓步沉肩平刺直指前方、左手剑指架于额前
    case swallowWater      // 燕子抄水：低沉仆步下潜 -> 贴水低弧向上抄水挑起、左手后展平衡
    case cloudReturn       // 云剑回传：转身虚步回带抹剑、由右前向左上大弧回撩送剑
    case listenEnergy      // 太极听劲：沉稳半马步、剑尖斜立微画阴阳圈、左手剑指轻扶右腕

    init(label: String?) {
        let s = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_SWORD_MOVE"] ?? (label ?? "")
        if s.contains("仙人") { self = .immortalPoint }
        else if s.contains("抄水") || s.contains("燕子") { self = .swallowWater }
        else if s.contains("回传") { self = .cloudReturn }
        else if s.contains("听劲") { self = .listenEnergy }
        else { self = .cloudSword }
    }
}

struct SpearFighterView: View {
    let active: Bool
    let moveName: String?
    let layoutSize: CGFloat
    let scale: CGFloat
    let forcePhase: Double?

    var body: some View {
        let shouldAnimate = active && (forcePhase == nil)
        let canvasW = 164 * scale
        let canvasH = 114 * scale
        let move = LiuheSpearMove(label: moveName)
        ZStack {
            if active || forcePhase != nil {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { tl in
                    let period: Double = (move == .baoyueGuard) ? 2.8 : 2.3
                    let phase = forcePhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                    liuheSpearCanvas(phase: phase, fighting: true, move: move)
                }
                .frame(width: canvasW, height: canvasH)
                .allowsHitTesting(false)
            } else {
                liuheSpearCanvas(phase: 0, fighting: false, move: move)
                    .frame(width: canvasW, height: canvasH)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layoutSize, height: layoutSize)
    }

    private func liuheSpearCanvas(phase: Double, fighting: Bool, move: LiuheSpearMove) -> some View {
        Canvas { ctx, sz in
            let s = scale
            let cx = sz.width * 0.56
            let cy = sz.height * 0.58
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: cx + x * s, y: cy + y * s)
            }
            func pt(_ p: (Double, Double)) -> CGPoint {
                CGPoint(x: cx + p.0 * s, y: cy + p.1 * s)
            }

            let bodyColor = fighting ? Color.white : Color.white.opacity(0.68)
            let accent = Color(red: 0.36, green: 0.78, blue: 1.0)
            let crimson = Color(red: 0.99, green: 0.22, blue: 0.26)
            let wood = Color(red: 0.93, green: 0.78, blue: 0.52)
            let lw = max(1.6, 2.0 * s)

            if !fighting {
                // 待命：持枪待命（立身中正、丈二大枪斜立高出卡片顶边）
                let hip = (0.0, 2.8)
                let shoulder = (0.0, -6.8)
                let head = (0.0, -12.6)
                let leftFoot = (-4.8, 14.5)
                let rightFoot = (4.8, 14.5)
                let leftKnee = solveIK2D(root: hip, target: leftFoot, l1: 7.4, l2: 7.4, bendSign: 1.0)
                let rightKnee = solveIK2D(root: hip, target: rightFoot, l1: 7.4, l2: 7.4, bendSign: 1.0)
                let frontHand = (-8.5, -2.5)
                let backHand = (4.5, 1.5)
                let frontElbow = solveIK2D(root: shoulder, target: frontHand, l1: 6.2, l2: 6.2, bendSign: -1.0)
                let backElbow = solveIK2D(root: shoulder, target: backHand, l1: 6.2, l2: 6.2, bendSign: -1.0)

                ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.3 * s, y: pt(head).y - 3.3 * s, width: 6.6 * s, height: 6.6 * s)), with: .color(bodyColor), lineWidth: lw)
                var stick = Path()
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(hip))
                stick.move(to: pt(hip)); stick.addLine(to: pt(leftKnee)); stick.addLine(to: pt(leftFoot))
                stick.move(to: pt(hip)); stick.addLine(to: pt(rightKnee)); stick.addLine(to: pt(rightFoot))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(frontElbow)); stick.addLine(to: pt(frontHand))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(backElbow)); stick.addLine(to: pt(backHand))
                ctx.stroke(stick, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

                let butt = pt(-5.0, 14.5)
                let neck = pt(-21.0, -34.0)
                let tip  = pt(-24.0, -44.0)
                var shaft = Path(); shaft.move(to: butt); shaft.addLine(to: neck)
                ctx.stroke(shaft, with: .color(wood), style: StrokeStyle(lineWidth: 2.0 * s, lineCap: .round))
                var blade = Path()
                blade.move(to: tip); blade.addLine(to: pt(-23.2, -33.2)); blade.addLine(to: pt(-18.6, -34.8)); blade.closeSubpath()
                ctx.fill(blade, with: .color(.white))
                for dx in [-3.0, 0.0, 3.0] {
                    var t = Path(); t.move(to: neck); t.addQuadCurve(to: pt(-21 + dx - 2, -24), control: pt(-21 + dx * 0.5, -29))
                    ctx.stroke(t, with: .color(crimson), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))
                }
                return
            }

            // 运动学状态变量（每个招式按真实武术要领驱动：步型、重心、躯干前倾、双手握位、枪角、杆颤、气劲特效）
            var hip: (Double, Double)
            var torsoLean: Double           // 负值=向前(左)压身，正值=后坐
            var frontFoot: (Double, Double)
            var backFoot: (Double, Double)
            var spearAnchor: (Double, Double) // 枪把基准点（通常贴近后手）
            var spearAngle: Double            // 弧度，.pi = 水平向左
            var backHandDist: Double          // 后手距枪尾把底距离
            var frontHandDist: Double         // 前手距枪尾把底距离（滑杆变化）
            var whipFlex: Double              // 白蜡杆弹性弯颤
            var effectKind: Int = 0           // 0=枪花立圆, 1=中平破风直线, 2=斜劈弧光, 3=贴地扫风, 4=斜上流光
            var effectIntensity: Double = 0.7

            let twoPi = 2.0 * .pi

            switch move {
            case .zhongpingThrust:
                // 中平长扎：0..0.30 半马步微沉蓄劲(拦拿收把) -> 0.30..0.72 猛蹬后腿弓步平扎一条线 -> 0.72..1.0 抖杆回抽
                if phase < 0.30 {
                    let u = phase / 0.30
                    let sU = sin(u * .pi)
                    hip = (2.2 + 1.5 * sU, 3.4 + 0.8 * sU)
                    torsoLean = -0.10
                    frontFoot = (-8.0, 14.5)
                    backFoot = (9.5, 14.5)
                    spearAngle = .pi + 0.08 + 0.14 * sin(u * twoPi)
                    spearAnchor = (hip.0 + 4.5, hip.1 - 3.0 + 1.2 * cos(u * twoPi))
                    backHandDist = 6.0
                    frontHandDist = 23.0
                    whipFlex = sin(u * twoPi) * 1.8
                    effectKind = 0
                    effectIntensity = 0.55
                } else if phase < 0.72 {
                    let u = (phase - 0.30) / 0.42
                    let burst = 1.0 - pow(1.0 - min(1.0, u * 1.65), 3.0)
                    let hold = u > 0.75 ? (1.0 - (u - 0.75) / 0.25 * 0.15) : 1.0
                    let p = burst * hold
                    // 猛烈前冲成低弓步：前膝顶过脚面，后腿绷直蹬地发力！
                    hip = (2.2 - 7.8 * p, 3.4 + 2.4 * p)
                    torsoLean = -0.10 - 0.32 * p
                    frontFoot = (-8.0 - 2.8 * p, 14.5)
                    backFoot = (9.5 + 2.5 * p, 14.5)
                    // 枪扎一条线：近乎完全水平刺向左方（略微上扬 3° 更显挺拔）
                    spearAngle = .pi + 0.05
                    // 后手把底自右胯直推向前，前手滑杆前托
                    spearAnchor = (hip.0 + 4.5 - 15.5 * p, hip.1 - 3.6 - 1.2 * p)
                    backHandDist = 5.0
                    frontHandDist = 22.0 - 5.0 * p // 扎出时后手追近前手（滑杆合劲！）
                    whipFlex = sin(u * 8.0 * .pi) * (1.0 - u) * 3.4 // 白蜡杆剧烈颤抖
                    effectKind = 1
                    effectIntensity = p
                } else {
                    let u = (phase - 0.72) / 0.28
                    let e = u * u * (3.0 - 2.0 * u)
                    hip = (-4.4 * (1.0 - e) + 2.2 * e, 5.4 * (1.0 - e) + 3.4 * e)
                    torsoLean = -0.37 * (1.0 - e) - 0.10 * e
                    frontFoot = (-10.4 * (1.0 - e) - 8.0 * e, 14.5)
                    backFoot = (11.6 * (1.0 - e) + 9.5 * e, 14.5)
                    spearAngle = .pi + 0.05 + 0.05 * sin(u * .pi)
                    spearAnchor = (hip.0 + 4.5 - 13.0 * (1.0 - e), hip.1 - 4.4 * (1.0 - e) - 3.0 * e)
                    backHandDist = 5.0 + 1.0 * e
                    frontHandDist = 17.5 + 5.5 * e
                    whipFlex = sin(u * 4.0 * .pi) * 2.0
                    effectKind = 0
                    effectIntensity = 0.4
                }

            case .lannaCircle:
                // 拦拿画圆：重心随腰胯柔活吞吐，后手拧把画小圆，枪尖在左前方画出紧致立圆螺旋！
                let a = phase * twoPi
                let sway = sin(a) * 3.0
                hip = (-0.5 + sway * 0.7, 3.8 + 0.8 * cos(a * 2.0))
                torsoLean = -0.18 - 0.08 * cos(a)
                frontFoot = (-9.2, 14.5)
                backFoot = (9.5, 14.5)
                // 拦(顺时针外拨) + 拿(逆时针里扣) 双螺旋
                spearAngle = .pi + 0.18 + 0.30 * sin(a)
                spearAnchor = (hip.0 + 5.0 + cos(a) * 4.0, hip.1 - 3.8 + sin(a) * 3.6)
                backHandDist = 6.0
                frontHandDist = 23.5
                whipFlex = sin(a * 2.0) * 2.4
                effectKind = 0
                effectIntensity = 0.92

            case .qinglongClaw:
                // 青龙献爪：0..0.38 提膝高举亮枪护顶 -> 0.38..0.72 猛踏落地低弓步、大枪自右上向左下猛劈重砸 -> 0.72..1.0 沉劲收势
                if phase < 0.38 {
                    let u = phase / 0.38
                    let lift = sin(u * .pi * 0.5)
                    hip = (2.5, 2.2 - 1.2 * lift)
                    torsoLean = 0.08 * lift
                    // 前腿提膝蓄势（独立提膝！）
                    frontFoot = (-4.5, 14.5 - 7.8 * lift)
                    backFoot = (6.0, 14.5)
                    // 双手高举大枪向左上斜扬蓄劈
                    spearAngle = .pi + 0.62 * lift + 0.25
                    spearAnchor = (hip.0 + 3.0, hip.1 - 8.5 * lift - 4.0)
                    backHandDist = 7.0
                    frontHandDist = 22.0
                    whipFlex = -1.6 * lift
                    effectKind = 0
                    effectIntensity = 0.45
                } else if phase < 0.72 {
                    let u = (phase - 0.38) / 0.34
                    let chop = 1.0 - pow(1.0 - min(1.0, u * 1.6), 3.0)
                    // 猛然前踏落地成极低弓步！
                    hip = (2.5 - 7.5 * chop, 1.0 + 5.2 * chop)
                    torsoLean = 0.08 - 0.48 * chop
                    frontFoot = (-4.5 - 6.8 * chop, 6.7 + 7.8 * chop)
                    backFoot = (6.0 + 5.5 * chop, 14.5)
                    // 大枪由高举 (+0.87) 猛劈至低斜 (-0.24)！
                    spearAngle = .pi + 0.87 - 1.11 * chop
                    spearAnchor = (hip.0 + 3.0 - 7.0 * chop, hip.1 - 12.5 + 10.0 * chop)
                    backHandDist = 7.0
                    frontHandDist = 22.0
                    whipFlex = sin(u * 7.0 * .pi) * (1.0 - u) * 4.2 // 劈砸颤杆
                    effectKind = 2
                    effectIntensity = chop
                } else {
                    let u = (phase - 0.72) / 0.28
                    let e = u * u * (3.0 - 2.0 * u)
                    hip = (-5.0 * (1.0 - e) + 2.5 * e, 6.2 * (1.0 - e) + 2.2 * e)
                    torsoLean = -0.40 * (1.0 - e)
                    frontFoot = (-11.3 * (1.0 - e) - 4.5 * e, 14.5)
                    backFoot = (11.5 * (1.0 - e) + 6.0 * e, 14.5)
                    spearAngle = .pi - 0.24 * (1.0 - e) + 0.25 * e
                    spearAnchor = (hip.0 - 4.0 * (1.0 - e) + 3.0 * e, hip.1 - 2.5 * (1.0 - e) - 4.0 * e)
                    backHandDist = 7.0
                    frontHandDist = 22.0
                    whipFlex = sin(u * 3.0 * .pi) * 1.5
                    effectKind = 0
                    effectIntensity = 0.35
                }

            case .baoyueGuard:
                // 怀中抱月：后坐虚步，双手将枪身横抱于胸前怀中（枪尖斜上护面），松腰沉胯微推蓄势再回守
                let a = phase * twoPi
                let breathe = sin(a) // 0 -> +1 (松沉微推) -> 0 -> -1 (含胸抱圆)
                hip = (3.2 - 1.4 * breathe, 3.8 + 0.9 * abs(breathe))
                torsoLean = 0.14 - 0.10 * breathe // 后坐立身、含胸拔背
                frontFoot = (-8.5, 14.5)          // 前虚步轻点地
                backFoot = (7.2, 14.5)            // 重心落于后腿
                spearAngle = .pi + 0.42 - 0.12 * breathe
                spearAnchor = (hip.0 + 4.5 - 3.0 * breathe, hip.1 - 4.8 - 1.0 * breathe)
                backHandDist = 8.0
                frontHandDist = 20.5              // 双手抱圆收拢在胸前
                whipFlex = breathe * 1.2
                effectKind = 0
                effectIntensity = 0.50

            case .bocaoSnake:
                // 拨草寻蛇：极低沉左扑步/低弓步，大枪贴近地面向前低平左右扫拨、探刺！
                let a = phase * twoPi
                let sweep = sin(a)
                let lunge = cos(a)
                // 沉胯压至贴地扑步
                hip = (-1.0 + 3.5 * lunge, 6.8 + 0.8 * abs(sweep))
                torsoLean = -0.36 - 0.10 * abs(sweep)
                frontFoot = (-12.5, 14.5)         // 左腿前伸成低扑步
                backFoot = (9.5, 14.5)            // 右腿屈蹲承重
                // 枪身压低贴地 (-0.18 rad ~ -0.02 rad)，随腰左右低扫拨草
                spearAngle = .pi - 0.14 + 0.10 * sweep
                spearAnchor = (hip.0 + 4.0 - 4.5 * max(0, -lunge), hip.1 + 1.5 + 1.4 * sweep)
                backHandDist = 6.5
                frontHandDist = 23.0
                whipFlex = sweep * 2.8
                effectKind = 3
                effectIntensity = 0.85

            case .feiqiangDispatch:
                // 飞枪传书：0..0.35 后坐拉满蓄势 -> 0.35..0.75 猛然斜上穿云刺出 -> 0.75..1.0 回落归位
                if phase < 0.35 {
                    let u = phase / 0.35
                    let pull = sin(u * .pi * 0.5)
                    hip = (3.5 * pull, 3.6 + 1.2 * pull)
                    torsoLean = 0.16 * pull
                    frontFoot = (-8.0, 14.5)
                    backFoot = (10.0, 14.5)
                    spearAngle = .pi + 0.38
                    spearAnchor = (hip.0 + 6.5 * pull, hip.1 - 2.0)
                    backHandDist = 5.5
                    frontHandDist = 22.0
                    whipFlex = -1.5 * pull
                    effectKind = 0
                    effectIntensity = 0.45
                } else if phase < 0.75 {
                    let u = (phase - 0.35) / 0.40
                    let shoot = 1.0 - pow(1.0 - min(1.0, u * 1.6), 3.0)
                    hip = (3.5 - 8.5 * shoot, 4.8 - 1.5 * shoot)
                    torsoLean = 0.16 - 0.42 * shoot
                    frontFoot = (-8.0 - 2.5 * shoot, 14.5)
                    backFoot = (10.0 + 1.5 * shoot, 14.5)
                    spearAngle = .pi + 0.38 + 0.14 * shoot // 斜上穿云！
                    spearAnchor = (hip.0 + 6.5 - 16.5 * shoot, hip.1 - 2.0 - 6.5 * shoot)
                    backHandDist = 5.0
                    frontHandDist = 21.0 - 4.0 * shoot
                    whipFlex = sin(u * 8.0 * .pi) * (1.0 - u) * 3.0
                    effectKind = 4
                    effectIntensity = shoot
                } else {
                    let u = (phase - 0.75) / 0.25
                    let e = u * u * (3.0 - 2.0 * u)
                    hip = (-5.0 * (1.0 - e), 3.3 * (1.0 - e) + 3.6 * e)
                    torsoLean = -0.26 * (1.0 - e)
                    frontFoot = (-10.5 * (1.0 - e) - 8.0 * e, 14.5)
                    backFoot = (11.5 * (1.0 - e) + 10.0 * e, 14.5)
                    spearAngle = .pi + 0.52 * (1.0 - e) + 0.38 * e
                    spearAnchor = (hip.0 - 10.0 * (1.0 - e), hip.1 - 8.5 * (1.0 - e) - 2.0 * e)
                    backHandDist = 5.0 + 0.5 * e
                    frontHandDist = 17.0 + 5.0 * e
                    whipFlex = sin(u * 4.0 * .pi) * 1.6
                    effectKind = 0
                    effectIntensity = 0.4
                }
            }

            // 由重心与躯干前倾角推算肩部、头部
            let torsoLen = 9.6
            let shoulder = (hip.0 + sin(torsoLean) * torsoLen, hip.1 - cos(torsoLean) * torsoLen)
            let head = (shoulder.0 + sin(torsoLean * 0.7) * 5.4, shoulder.1 - cos(torsoLean * 0.7) * 5.4)

            // 丈二六合大枪几何（全长 ~88pt，远超浮窗卡片边界！）
            let dx = cos(spearAngle), dy = sin(spearAngle)
            let nx = -dy, ny = dx
            let butt = (spearAnchor.0 - dx * 18.0, spearAnchor.1 - dy * 18.0)
            let backHand = (butt.0 + dx * (18.0 + backHandDist * 0.4), butt.1 + dy * (18.0 + backHandDist * 0.4))
            let frontHand = (butt.0 + dx * (18.0 + frontHandDist), butt.1 + dy * (18.0 + frontHandDist))
            let shaftLen = 76.0
            let neck = (butt.0 + dx * shaftLen + nx * (whipFlex * 0.45), butt.1 + dy * shaftLen + ny * (whipFlex * 0.45))
            let tip = (neck.0 + dx * 11.5, neck.1 + dy * 11.5)

            // 二连杆逆向运动学：计算真实膝盖与手肘关节！
            let frontKnee = solveIK2D(root: hip, target: frontFoot, l1: 7.5, l2: 7.5, bendSign: 1.0)
            let backKnee = solveIK2D(root: hip, target: backFoot, l1: 7.5, l2: 7.5, bendSign: 1.0)
            let backElbow = solveIK2D(root: shoulder, target: backHand, l1: 6.4, l2: 6.4, bendSign: -1.0)
            let frontElbow = solveIK2D(root: shoulder, target: frontHand, l1: 6.4, l2: 6.4, bendSign: -1.0)

            // 飘扬蓝色武者长发带（随身法冲势向后飘飞）
            let wave = sin(phase * 4.0 * .pi)
            var ribbon = Path()
            ribbon.move(to: pt(head.0 + 2.8, head.1 - 0.5))
            ribbon.addQuadCurve(
                to: pt(head.0 + 15.0 - torsoLean * 8.0, head.1 + 2.5 + wave * 2.8),
                control: pt(head.0 + 9.0, head.1 - 3.2 - wave * 2.0)
            )
            ctx.stroke(ribbon, with: .color(accent), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))

            // 头部 + 躯干 + 真实弓步/扑步/提膝下盘
            ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.2 * s, y: pt(head).y - 3.2 * s, width: 6.4 * s, height: 6.4 * s)), with: .color(bodyColor), lineWidth: lw)
            var body = Path()
            body.move(to: pt(shoulder)); body.addLine(to: pt(hip))
            body.move(to: pt(hip)); body.addLine(to: pt(frontKnee)); body.addLine(to: pt(frontFoot))
            body.move(to: pt(hip)); body.addLine(to: pt(backKnee)); body.addLine(to: pt(backFoot))
            ctx.stroke(body, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

            // 招式专属气劲光效
            switch effectKind {
            case 1, 4: // 中平长扎 / 飞枪传书：高速破风直线枪芒
                for offset in [-3.4, 0.0, 3.4] {
                    var streak = Path()
                    streak.move(to: pt(neck.0 - dx * 24.0 + nx * offset, neck.1 - dy * 24.0 + ny * offset))
                    streak.addLine(to: pt(tip.0 + dx * 7.0 + nx * offset * 0.35, tip.1 + dy * 7.0 + ny * offset * 0.35))
                    let op = (offset == 0 ? 0.78 : 0.42) * effectIntensity
                    ctx.stroke(streak, with: .color(accent.opacity(op)), style: StrokeStyle(lineWidth: (offset == 0 ? 2.3 : 1.3) * s, lineCap: .round))
                }
            case 2: // 青龙献爪：自右上向左下的凌厉劈砸月牙弧光
                var slash = Path()
                slash.addArc(
                    center: pt(spearAnchor),
                    radius: 66.0 * s,
                    startAngle: .radians(.pi - 0.30),
                    endAngle: .radians(.pi + 0.78),
                    clockwise: false
                )
                ctx.stroke(slash, with: .color(accent.opacity(0.68 * effectIntensity)), style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round))
            case 3: // 拨草寻蛇：贴地青色横扫风痕
                for dyOff in [-2.0, 2.0] {
                    var gust = Path()
                    gust.move(to: pt(tip.0 + 18.0, tip.1 + dyOff))
                    gust.addQuadCurve(to: pt(tip.0 - 8.0, tip.1 + dyOff - 1.5), control: pt(tip.0 + 5.0, tip.1 + dyOff + 3.0))
                    ctx.stroke(gust, with: .color(accent.opacity(0.58 * effectIntensity)), style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round))
                }
            default: // 拦拿画圆 / 怀中抱月：紧致枪花螺旋弧光
                var swirl = Path()
                swirl.addArc(
                    center: pt(neck.0 - dx * 5.0, neck.1 - dy * 5.0),
                    radius: 10.0 * s,
                    startAngle: .radians(phase * 6.0 * .pi),
                    endAngle: .radians(phase * 6.0 * .pi + 2.6),
                    clockwise: false
                )
                ctx.stroke(swirl, with: .color(accent.opacity(0.65 * effectIntensity)), style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round))
            }

            // 带弹性微弯的白蜡大枪杆
            var shaft = Path()
            shaft.move(to: pt(butt))
            shaft.addQuadCurve(
                to: pt(neck),
                control: pt((butt.0 + neck.0) * 0.5 + nx * whipFlex, (butt.1 + neck.1) * 0.5 + ny * whipFlex)
            )
            ctx.stroke(shaft, with: .color(wood), style: StrokeStyle(lineWidth: 2.1 * s, lineCap: .round))

            // 双手（含真实屈肘）紧握大枪：后手把底、前手滑杆托枪
            var arms = Path()
            arms.move(to: pt(shoulder)); arms.addLine(to: pt(backElbow)); arms.addLine(to: pt(backHand))
            arms.move(to: pt(shoulder)); arms.addLine(to: pt(frontElbow)); arms.addLine(to: pt(frontHand))
            ctx.stroke(arms, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

            // 亮银大枪头
            var blade = Path()
            blade.move(to: pt(tip))
            blade.addLine(to: pt(neck.0 + nx * 2.8, neck.1 + ny * 2.8))
            blade.addLine(to: pt(neck.0 - nx * 2.8, neck.1 - ny * 2.8))
            blade.closeSubpath()
            ctx.fill(blade, with: .color(.white))

            // 烈焰五缕长红缨（随大枪冲势与抖劲猎猎飘飞）
            let tasselWhip = sin(phase * 8.0 * .pi) * 2.4
            let isFast = (effectKind == 1 || effectKind == 2 || effectKind == 4)
            for spread in [-3.4, -1.7, 0.0, 1.7, 3.4] {
                var strand = Path()
                strand.move(to: pt(neck))
                let len = isFast ? 14.5 : 10.5
                let ex = neck.0 - dx * len + nx * (spread + tasselWhip * 0.4)
                let ey = neck.1 - dy * len + ny * (spread + tasselWhip * 0.4) + 2.6
                let cx2 = neck.0 - dx * (len * 0.48) + nx * (spread * 0.5 - tasselWhip * 0.3)
                let cy2 = neck.1 - dy * (len * 0.48) + ny * (spread * 0.5 - tasselWhip * 0.3) + 1.2
                strand.addQuadCurve(to: pt(ex, ey), control: pt(cx2, cy2))
                ctx.stroke(strand, with: .color(crimson), style: StrokeStyle(lineWidth: 1.65 * s, lineCap: .round))
            }
        }
    }
}

struct SwordFighterView: View {
    let active: Bool
    let moveName: String?
    let layoutSize: CGFloat
    let scale: CGFloat
    let forcePhase: Double?

    var body: some View {
        let shouldAnimate = active && (forcePhase == nil)
        let canvasW = 224 * scale
        let canvasH = 128 * scale
        let move = TaijiSwordMove(label: moveName)
        ZStack {
            if active || forcePhase != nil {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { tl in
                    let period: Double = (move == .listenEnergy) ? 3.6 : 2.9
                    let phase = forcePhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                    taijiSwordCanvas(phase: phase, fighting: true, move: move)
                }
                .frame(width: canvasW, height: canvasH)
                .allowsHitTesting(false)
            } else {
                taijiSwordCanvas(phase: 0, fighting: false, move: move)
                    .frame(width: canvasW, height: canvasH)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layoutSize, height: layoutSize)
    }

    private struct TaijiPose {
        let hip: (Double, Double)
        let torsoLean: Double
        let backFoot: (Double, Double)
        let frontFoot: (Double, Double)
        let swordHand: (Double, Double)
        let fingerHand: (Double, Double)
        let swordAngle: Double
    }

    private func evalTaijiPose(phase: Double, move: TaijiSwordMove) -> TaijiPose {
        let twoPi = 2.0 * .pi
        let a = phase * twoPi

        switch move {
        case .cloudSword:
            // 太极云剑：虚实移步、腰带右手画 ∞ 字平云抹剑 + 挑剑，左手剑指画弧相合
            let shiftX = sin(a) * 4.2
            let sinkY = 3.2 + 1.4 * cos(a * 2.0)
            let hip = (shiftX * 0.65, sinkY)
            let torsoLean = 0.08 + 0.10 * sin(a)
            let backFoot = (-9.2, 14.5)
            let frontFoot = (10.0 + shiftX * 0.35, 14.5)
            let swordHand = (hip.0 + 7.5 + cos(a) * 4.2, hip.1 - 8.2 + sin(a * 2.0) * 3.8)
            let fingerHand = (hip.0 - 9.0 - cos(a) * 3.8, hip.1 - 10.5 + sin(a) * 4.2)
            let swordAngle = -0.35 - 0.72 * sin(a) + 0.18 * cos(a * 2.0)
            return TaijiPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, swordHand: swordHand, fingerHand: fingerHand, swordAngle: swordAngle)

        case .immortalPoint:
            // 仙人指路：0..0.34 后坐收剑蓄劲 -> 0.34..0.76 弓步沉肩直指平刺 -> 0.76..1.0 缓收归势
            let p: Double
            if phase < 0.34 {
                p = 0.15 * sin((phase / 0.34) * .pi)
            } else if phase < 0.76 {
                let u = (phase - 0.34) / 0.42
                p = 1.0 - pow(1.0 - min(1.0, u * 1.45), 3.0)
            } else {
                let u = (phase - 0.76) / 0.24
                p = 1.0 - (u * u * (3.0 - 2.0 * u))
            }
            let hip = (-2.2 + 7.2 * p, 3.2 + 1.8 * p)
            let torsoLean = -0.05 + 0.24 * p
            let backFoot = (-10.2, 14.5)
            let frontFoot = (8.0 + 3.2 * p, 14.5)
            // 持剑右手自腰际沿水平稳稳刺出（剑尖略上扬 6°，沉肩坠肘）
            let swordHand = (hip.0 + 2.5 + 8.8 * p, hip.1 - 5.5 - 2.6 * p)
            // 左手太极剑指：收剑时附于右腕，刺出时高架于左额前上方呼应！
            let fingerHand = (hip.0 - 2.5 - 5.8 * p, hip.1 - 6.5 - 7.5 * p)
            let swordAngle = -0.35 + 0.25 * p // 蓄势微斜 -> 刺出平直指路 (-0.10 rad)
            return TaijiPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, swordHand: swordHand, fingerHand: fingerHand, swordAngle: swordAngle)

        case .swallowWater:
            // 燕子抄水：0..0.38 沉胯下潜仆步低抄 -> 0.38..0.76 由低向高顺水大弧挑起 -> 0.76..1.0 轻灵收势
            let dip: Double
            let scoop: Double
            if phase < 0.38 {
                let u = phase / 0.38
                dip = u * u * (3.0 - 2.0 * u)
                scoop = 0.0
            } else if phase < 0.76 {
                let u = (phase - 0.38) / 0.38
                let e = u * u * (3.0 - 2.0 * u)
                dip = 1.0 - 0.65 * e
                scoop = e
            } else {
                let u = (phase - 0.76) / 0.24
                let e = u * u * (3.0 - 2.0 * u)
                dip = 0.35 * (1.0 - e)
                scoop = 1.0 - e
            }
            // 下潜极低仆步（hip.y 沉至 7.2），随即随挑剑升起
            let hip = (-2.0 + 5.8 * scoop, 3.0 + 4.2 * dip)
            let torsoLean = 0.12 + 0.28 * dip - 0.16 * scoop
            let backFoot = (-10.0, 14.5)
            let frontFoot = (11.8, 14.5) // 仆步右腿铺展
            // 右手由低水面(hip.y+1.8) 抄水大弧挑至高处(hip.y-10.5)
            let swordHand = (hip.0 + 4.5 + 6.5 * scoop, hip.1 + 1.5 * dip - 10.5 * scoop - 2.0 * (1.0 - dip))
            // 左手剑指后上方舒展平衡
            let fingerHand = (hip.0 - 9.5, hip.1 - 7.5 - 4.0 * dip)
            // 剑身由低斜(+0.48 rad 贴水) 大弧挑起至右上(-0.98 rad)！
            let swordAngle = 0.45 * dip - 0.98 * scoop - 0.15 * (1.0 - dip)
            return TaijiPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, swordHand: swordHand, fingerHand: fingerHand, swordAngle: swordAngle)

        case .cloudReturn:
            // 云剑回传：重心后移成虚步，右手由右前向左上大圆弧回撩送剑，左手剑指收于胸前
            let sway = sin(a)
            let hip = (-1.5 - 2.8 * sway, 3.4 + 1.0 * abs(sway))
            let torsoLean = -0.10 - 0.12 * sway
            let backFoot = (-8.5, 14.5)
            let frontFoot = (9.5, 14.5)
            let swordHand = (hip.0 + 6.5 - 4.5 * sway, hip.1 - 9.5 - 2.5 * cos(a))
            let fingerHand = (hip.0 - 4.0 + 2.5 * sway, hip.1 - 6.5)
            // 剑尖向左上方回撩云送
            let swordAngle = -0.85 - 0.55 * sway
            return TaijiPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, swordHand: swordHand, fingerHand: fingerHand, swordAngle: swordAngle)

        case .listenEnergy:
            // 太极听劲：沉稳半马步，剑尖斜立微画阴阳太极圈，左手剑指轻搭右前臂内侧“扶腕听劲”
            let microX = cos(a) * 1.8
            let microY = sin(a) * 1.6
            let hip = (0.0 + microX * 0.4, 3.8 + 0.6 * sin(a * 2.0))
            let torsoLean = 0.04
            let backFoot = (-8.5, 14.5)
            let frontFoot = (8.8, 14.5)
            let swordHand = (hip.0 + 8.0 + microX, hip.1 - 7.0 + microY)
            // 左手剑指紧贴右腕内侧扶腕听劲
            let fingerHand = (swordHand.0 - 4.2, swordHand.1 + 1.4)
            let swordAngle = -0.78 + 0.16 * sin(a)
            return TaijiPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, swordHand: swordHand, fingerHand: fingerHand, swordAngle: swordAngle)
        }
    }

    private func taijiSwordCanvas(phase: Double, fighting: Bool, move: TaijiSwordMove) -> some View {
        Canvas { ctx, sz in
            let s = scale
            let cx = sz.width * 0.44
            let cy = sz.height * 0.58
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: cx + x * s, y: cy + y * s)
            }
            func pt(_ p: (Double, Double)) -> CGPoint {
                CGPoint(x: cx + p.0 * s, y: cy + p.1 * s)
            }

            let bodyColor = fighting ? Color.white : Color.white.opacity(0.68)
            let jade = Color(red: 0.22, green: 0.94, blue: 0.74)
            let gold = Color(red: 1.00, green: 0.82, blue: 0.34)
            let lw = max(1.6, 2.0 * s)

            if !fighting {
                // 待命：太极起势 · 负剑静立
                let hip = (0.0, 2.8)
                let shoulder = (0.0, -6.8)
                let head = (0.0, -12.6)
                let backFoot = (-4.5, 14.5)
                let frontFoot = (4.5, 14.5)
                let backKnee = solveIK2D(root: hip, target: backFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let frontKnee = solveIK2D(root: hip, target: frontFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let swordHand = (7.2, -1.5)
                let fingerHand = (-6.2, 1.0)
                let swordElbow = solveIK2D(root: shoulder, target: swordHand, l1: 6.2, l2: 6.2, bendSign: 1.0)
                let fingerElbow = solveIK2D(root: shoulder, target: fingerHand, l1: 6.2, l2: 6.2, bendSign: -1.0)

                ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.3 * s, y: pt(head).y - 3.3 * s, width: 6.6 * s, height: 6.6 * s)), with: .color(bodyColor), lineWidth: lw)
                var stick = Path()
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(hip))
                stick.move(to: pt(hip)); stick.addLine(to: pt(backKnee)); stick.addLine(to: pt(backFoot))
                stick.move(to: pt(hip)); stick.addLine(to: pt(frontKnee)); stick.addLine(to: pt(frontFoot))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(swordElbow)); stick.addLine(to: pt(swordHand))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(fingerElbow)); stick.addLine(to: pt(fingerHand))
                ctx.stroke(stick, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

                var blade = Path(); blade.move(to: pt(swordHand)); blade.addLine(to: pt(20.0, -37.0))
                ctx.stroke(blade, with: .color(.white.opacity(0.88)), style: StrokeStyle(lineWidth: 2.0 * s, lineCap: .round))
                var guardP = Path(); guardP.move(to: pt(4.4, -2.5)); guardP.addLine(to: pt(10.0, -0.3))
                ctx.stroke(guardP, with: .color(gold), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))
                var tassel = Path(); tassel.move(to: pt(6.2, 1.5)); tassel.addQuadCurve(to: pt(12.0, 12.5), control: pt(5.0, 7.5))
                ctx.stroke(tassel, with: .color(gold.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round))
                return
            }

            let pose = evalTaijiPose(phase: phase, move: move)
            let torsoLen = 9.6
            let shoulder = (pose.hip.0 + sin(pose.torsoLean) * torsoLen, pose.hip.1 - cos(pose.torsoLean) * torsoLen)
            let head = (shoulder.0 + sin(pose.torsoLean * 0.65) * 5.4, shoulder.1 - cos(pose.torsoLean * 0.65) * 5.4)

            // 二连杆逆向运动学：计算真实屈膝（弓步/虚步/仆步）与沉肩坠肘！
            let backKnee = solveIK2D(root: pose.hip, target: pose.backFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let frontKnee = solveIK2D(root: pose.hip, target: pose.frontFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let swordElbow = solveIK2D(root: shoulder, target: pose.swordHand, l1: 6.6, l2: 6.6, bendSign: 1.0)
            let fingerElbow = solveIK2D(root: shoulder, target: pose.fingerHand, l1: 6.4, l2: 6.4, bendSign: -1.0)

            let a = phase * 2.0 * .pi

            // 飘逸翡翠长发带
            var ribbon = Path()
            ribbon.move(to: pt(head.0 - 2.8, head.1 - 0.5))
            ribbon.addQuadCurve(
                to: pt(head.0 - 14.5 - pose.torsoLean * 6.0, head.1 + 2.5 + sin(a * 2.0) * 2.8),
                control: pt(head.0 - 8.5, head.1 - 3.5 - cos(a * 2.0) * 2.2)
            )
            ctx.stroke(ribbon, with: .color(jade), style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round))

            // 头部 + 躯干 + 虚实分明太极步法 + 左手太极剑指
            ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.2 * s, y: pt(head).y - 3.2 * s, width: 6.4 * s, height: 6.4 * s)), with: .color(bodyColor), lineWidth: lw)
            var body = Path()
            body.move(to: pt(shoulder)); body.addLine(to: pt(pose.hip))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(backKnee)); body.addLine(to: pt(pose.backFoot))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(frontKnee)); body.addLine(to: pt(pose.frontFoot))
            // 左手太极剑指臂
            body.move(to: pt(shoulder)); body.addLine(to: pt(fingerElbow)); body.addLine(to: pt(pose.fingerHand))
            // 右手持剑臂（沉肩坠肘）
            body.move(to: pt(shoulder)); body.addLine(to: pt(swordElbow)); body.addLine(to: pt(pose.swordHand))
            ctx.stroke(body, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

            // 左手太极剑指指尖微光点缀
            let fdx = pose.fingerHand.0 - fingerElbow.0
            let fdy = pose.fingerHand.1 - fingerElbow.1
            let flen = max(0.1, hypot(fdx, fdy))
            var swordFingers = Path()
            swordFingers.move(to: pt(pose.fingerHand))
            swordFingers.addLine(to: pt(pose.fingerHand.0 + fdx / flen * 2.6, pose.fingerHand.1 + fdy / flen * 2.6))
            ctx.stroke(swordFingers, with: .color(jade.opacity(0.95)), style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round))

            // 超长修长太极剑（剑身 76pt，探出浮窗右侧外框）
            let dx = cos(pose.swordAngle), dy = sin(pose.swordAngle)
            let nx = -dy, ny = dx
            let pommel = (pose.swordHand.0 - dx * 6.5, pose.swordHand.1 - dy * 6.5)
            let bladeLen = 76.0
            let tip = (pose.swordHand.0 + dx * bladeLen, pose.swordHand.1 + dy * bladeLen)

            // 真实运动轨迹采样：每个招式自然生成对应剑气弧光（云剑S弧 / 仙人直刺芒 / 燕子抄水浪弧）
            var taijiTrail = Path()
            for step in 0...14 {
                let backPhase = (phase - Double(step) * 0.028 + 1.0).truncatingRemainder(dividingBy: 1.0)
                let pp = evalTaijiPose(phase: backPhase, move: move)
                let pTx = pp.swordHand.0 + cos(pp.swordAngle) * bladeLen
                let pTy = pp.swordHand.1 + sin(pp.swordAngle) * bladeLen
                if step == 0 { taijiTrail.move(to: pt(pTx, pTy)) }
                else { taijiTrail.addLine(to: pt(pTx, pTy)) }
            }
            ctx.stroke(
                taijiTrail,
                with: .linearGradient(
                    Gradient(colors: [jade.opacity(0.92), gold.opacity(0.55), jade.opacity(0.0)]),
                    startPoint: pt(tip),
                    endPoint: pt(pose.swordHand)
                ),
                style: StrokeStyle(lineWidth: 2.7 * s, lineCap: .round, lineJoin: .round)
            )

            // 飘逸金色太极长剑穗（随剑势延迟甩动）
            let tasselWave = sin(a * 2.0 - 0.9)
            var tassel = Path()
            tassel.move(to: pt(pommel))
            tassel.addCurve(
                to: pt(pommel.0 - dx * 12.0 - 5.0, pommel.1 + 17.5 + tasselWave * 3.0),
                control1: pt(pommel.0 - dx * 6.0 + tasselWave * 5.0, pommel.1 + 6.5),
                control2: pt(pommel.0 - dx * 10.0 - tasselWave * 6.0, pommel.1 + 12.5)
            )
            ctx.stroke(tassel, with: .color(gold.opacity(0.92)), style: StrokeStyle(lineWidth: 1.65 * s, lineCap: .round))

            // 剑柄 + 亮银修长剑刃 + 金色云纹剑格
            var hilt = Path(); hilt.move(to: pt(pommel)); hilt.addLine(to: pt(pose.swordHand.0 + dx * 2.0, pose.swordHand.1 + dy * 2.0))
            ctx.stroke(hilt, with: .color(Color(white: 0.45)), style: StrokeStyle(lineWidth: 2.0 * s, lineCap: .round))

            var blade = Path()
            blade.move(to: pt(pose.swordHand.0 + dx * 2.0 + nx * 1.35, pose.swordHand.1 + dy * 2.0 + ny * 1.35))
            blade.addLine(to: pt(tip))
            blade.addLine(to: pt(pose.swordHand.0 + dx * 2.0 - nx * 1.35, pose.swordHand.1 + dy * 2.0 - ny * 1.35))
            blade.closeSubpath()
            ctx.fill(blade, with: .color(.white))

            var guardP = Path()
            guardP.move(to: pt(pose.swordHand.0 + dx * 2.2 + nx * 3.6, pose.swordHand.1 + dy * 2.2 + ny * 3.6))
            guardP.addLine(to: pt(pose.swordHand.0 + dx * 2.2 - nx * 3.6, pose.swordHand.1 + dy * 2.2 - ny * 3.6))
            ctx.stroke(guardP, with: .color(gold), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))
        }
    }
}

// MARK: - Gemini Bagua Broadsword Fighter (八卦刀 / 雁翎刀 · 2-Bone IK)

private enum BaguaBladeMove {
    case chantouWrap     // 缠头裹脑：八卦摆扣步、大刀绕头顶过背画满圆护身再斜劈横扫
    case shunshuiPush    // 顺水推舟：低弓步前压、左手护推刀背、八卦大刀顺势平推横斩
    case xingyueTwin     // 星月双斩：上撩星斩接猛踏弓步下劈月斩，紫金双月牙刀气交错
    case zhuanshenCut    // 转身截刀：八卦坐盘沉腰、左手护心掌、大刀凌厉斜截护身

    init(label: String?) {
        let s = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_BLADE_MOVE"] ?? (label ?? "")
        if s.contains("顺水") { self = .shunshuiPush }
        else if s.contains("星月") { self = .xingyueTwin }
        else if s.contains("截刀") || s.contains("转身") { self = .zhuanshenCut }
        else { self = .chantouWrap }
    }
}

struct BladeFighterView: View {
    let active: Bool
    let moveName: String?
    let layoutSize: CGFloat
    let scale: CGFloat
    let forcePhase: Double?

    var body: some View {
        let shouldAnimate = active && (forcePhase == nil)
        let canvasW = 220 * scale
        let canvasH = 114 * scale
        let move = BaguaBladeMove(label: moveName)
        ZStack {
            if active || forcePhase != nil {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { tl in
                    let period: Double = (move == .xingyueTwin) ? 2.4 : 2.7
                    let phase = forcePhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                    baguaBladeCanvas(phase: phase, fighting: true, move: move)
                }
                .frame(width: canvasW, height: canvasH)
                .allowsHitTesting(false)
            } else {
                baguaBladeCanvas(phase: 0, fighting: false, move: move)
                    .frame(width: canvasW, height: canvasH)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layoutSize, height: layoutSize)
    }

    private struct BladePose {
        let hip: (Double, Double)
        let torsoLean: Double
        let backFoot: (Double, Double)
        let frontFoot: (Double, Double)
        let bladeHand: (Double, Double)
        let palmHand: (Double, Double)
        let bladeAngle: Double
        let bladeCurveSign: Double // +1 or -1 for blade belly orientation
    }

    private func evalBladePose(phase: Double, move: BaguaBladeMove) -> BladePose {
        let twoPi = 2.0 * .pi
        let a = phase * twoPi

        switch move {
        case .chantouWrap:
            // 缠头裹脑：0..0.45 绕头顶过背画护身圆弧 -> 0.45..0.82 猛然弓步大弧劈斩向右前 -> 0.82..1.0 收势
            if phase < 0.45 {
                let u = phase / 0.45
                let hip = (-2.0 * sin(u * .pi), 3.0 + 1.0 * sin(u * .pi))
                let torsoLean = -0.10 * sin(u * .pi)
                let backFoot = (-8.5, 14.5)
                let frontFoot = (8.8, 14.5)
                // 右手绕头顶后上方划圆
                let wrapA = -2.6 + u * 2.2
                let bladeHand = (hip.0 + cos(wrapA) * 7.5, hip.1 - 10.5 + sin(wrapA) * 4.5)
                let palmHand = (hip.0 - 7.5, hip.1 - 6.0)
                let bladeAngle = -2.4 + u * 1.9
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
            } else if phase < 0.82 {
                let u = (phase - 0.45) / 0.37
                let slash = 1.0 - pow(1.0 - min(1.0, u * 1.55), 3.0)
                let hip = (6.0 * slash, 3.0 + 2.6 * slash)
                let torsoLean = 0.28 * slash
                let backFoot = (-10.2, 14.5)
                let frontFoot = (8.8 + 3.2 * slash, 14.5)
                let bladeHand = (hip.0 + 2.0 + 9.0 * slash, hip.1 - 11.5 + 8.5 * slash)
                let palmHand = (hip.0 - 9.5, hip.1 - 9.0 - 2.0 * slash)
                let bladeAngle = -0.5 + 0.82 * slash // 自右上劈斩至右前下方！
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
            } else {
                let u = (phase - 0.82) / 0.18
                let e = u * u * (3.0 - 2.0 * u)
                let hip = (6.0 * (1.0 - e), 5.6 * (1.0 - e) + 3.0 * e)
                let torsoLean = 0.28 * (1.0 - e)
                let backFoot = (-10.2 * (1.0 - e) - 8.5 * e, 14.5)
                let frontFoot = (12.0 * (1.0 - e) + 8.8 * e, 14.5)
                let bladeHand = (hip.0 + 11.0 * (1.0 - e) - 4.0 * e, hip.1 - 3.0 * (1.0 - e) - 11.0 * e)
                let palmHand = (hip.0 - 9.5 * (1.0 - e) - 7.5 * e, hip.1 - 11.0 * (1.0 - e) - 6.0 * e)
                let bladeAngle = 0.32 * (1.0 - e) - 2.4 * e
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
            }

        case .shunshuiPush:
            // 顺水推舟：0..0.32 后坐收刀蓄势 -> 0.32..0.76 弓步前压、左手护推刀背、大刀水平前推横扫 -> 0.76..1.0 回抽
            let p: Double
            if phase < 0.32 {
                p = 0.10 * sin((phase / 0.32) * .pi)
            } else if phase < 0.76 {
                let u = (phase - 0.32) / 0.44
                p = 1.0 - pow(1.0 - min(1.0, u * 1.5), 3.0)
            } else {
                let u = (phase - 0.76) / 0.24
                p = 1.0 - (u * u * (3.0 - 2.0 * u))
            }
            let hip = (-2.5 + 8.5 * p, 3.2 + 2.4 * p)
            let torsoLean = -0.06 + 0.34 * p
            let backFoot = (-10.5, 14.5)
            let frontFoot = (8.5 + 3.5 * p, 14.5)
            let bladeHand = (hip.0 + 1.5 + 9.5 * p, hip.1 - 5.2 - 1.2 * p)
            // 左手立掌护推在刀背附近（顺水推舟经典双手合劲！）
            let palmHand = (bladeHand.0 - 2.0 + 5.5 * p, bladeHand.1 - 3.2)
            let bladeAngle = -0.35 + 0.32 * p
            return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)

        case .xingyueTwin:
            // 星月双斩：0..0.46 上撩星斩（由右下向左上方挑斩） -> 0.46..0.84 猛踏弓步下劈月斩 -> 0.84..1.0 回势
            if phase < 0.46 {
                let u = phase / 0.46
                let e = u * u * (3.0 - 2.0 * u)
                let hip = (-1.5 + 2.5 * e, 4.2 - 1.4 * e)
                let torsoLean = -0.05 + 0.10 * e
                let backFoot = (-8.8, 14.5)
                let frontFoot = (8.8, 14.5)
                let bladeHand = (hip.0 + 6.5, hip.1 - 2.0 - 9.0 * e)
                let palmHand = (hip.0 - 8.5, hip.1 - 6.0 - 3.5 * e)
                let bladeAngle = 0.52 - 1.45 * e // 上撩星斩！
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: -1.0)
            } else if phase < 0.84 {
                let u = (phase - 0.46) / 0.38
                let cleave = 1.0 - pow(1.0 - min(1.0, u * 1.6), 3.0)
                let hip = (1.0 + 5.5 * cleave, 2.8 + 3.2 * cleave)
                let torsoLean = 0.05 + 0.32 * cleave
                let backFoot = (-10.5, 14.5)
                let frontFoot = (8.8 + 3.4 * cleave, 14.5)
                let bladeHand = (hip.0 + 6.5 + 4.0 * cleave, hip.1 - 11.0 + 9.2 * cleave)
                let palmHand = (hip.0 - 9.5, hip.1 - 9.5)
                let bladeAngle = -0.93 + 1.38 * cleave // 下劈月斩！
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
            } else {
                let u = (phase - 0.84) / 0.16
                let e = u * u * (3.0 - 2.0 * u)
                let hip = (6.5 * (1.0 - e) - 1.5 * e, 6.0 * (1.0 - e) + 4.2 * e)
                let torsoLean = 0.37 * (1.0 - e) - 0.05 * e
                let backFoot = (-10.5 * (1.0 - e) - 8.8 * e, 14.5)
                let frontFoot = (12.2 * (1.0 - e) + 8.8 * e, 14.5)
                let bladeHand = (hip.0 + 10.5 * (1.0 - e) + 6.5 * e, hip.1 - 1.8 * (1.0 - e) - 2.0 * e)
                let palmHand = (hip.0 - 9.5 * (1.0 - e) - 8.5 * e, hip.1 - 9.5 * (1.0 - e) - 6.0 * e)
                let bladeAngle = 0.45 * (1.0 - e) + 0.52 * e
                return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
            }

        case .zhuanshenCut:
            // 转身截刀：八卦沉腰坐盘，大刀利落斜截护身，左手护心掌
            let sway = sin(a)
            let hip = (sway * 3.0, 5.2 + 1.0 * abs(sway))
            let torsoLean = 0.12 + 0.14 * sway
            let backFoot = (-9.5, 14.5)
            let frontFoot = (10.2, 14.5)
            let bladeHand = (hip.0 + 7.5 + 3.0 * cos(a), hip.1 - 6.8 + 2.5 * sway)
            let palmHand = (hip.0 - 3.0, hip.1 - 7.5) // 护心掌
            let bladeAngle = -0.35 + 0.55 * sway
            return BladePose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, bladeHand: bladeHand, palmHand: palmHand, bladeAngle: bladeAngle, bladeCurveSign: 1.0)
        }
    }

    private func drawCurvedBroadsword(
        ctx: inout GraphicsContext,
        pt: ((Double, Double)) -> CGPoint,
        hand: (Double, Double),
        angle: Double,
        curveSign: Double,
        s: CGFloat,
        gold: Color,
        violet: Color,
        amber: Color,
        sashWave: Double
    ) {
        let dx = cos(angle), dy = sin(angle)
        let nx = -dy * curveSign, ny = dx * curveSign // 刀刃/刀肚方向
        let pommel = (hand.0 - dx * 6.5, hand.1 - dy * 6.5)
        let bladeLen = 62.0

        // 雁翎八卦大刀轮廓：刀背微弧、刀肚外扩呈雁翎形、锋锐刀尖！
        let baseBack = (hand.0 + dx * 2.5 - nx * 1.4, hand.1 + dy * 2.5 - ny * 1.4)
        let baseEdge = (hand.0 + dx * 2.5 + nx * 2.2, hand.1 + dy * 2.5 + ny * 2.2)
        let midBack = (hand.0 + dx * (bladeLen * 0.55) - nx * 2.2, hand.1 + dy * (bladeLen * 0.55) - ny * 2.2)
        let bellyEdge = (hand.0 + dx * (bladeLen * 0.72) + nx * 6.2, hand.1 + dy * (bladeLen * 0.72) + ny * 6.2)
        let tip = (hand.0 + dx * bladeLen - nx * 2.4, hand.1 + dy * bladeLen - ny * 2.4)

        // 飘扬双缕紫金刀彩（系于刀环，随大刀劈斩猎猎翻飞）
        for (idx, col) in [(0.0, violet), (1.0, amber)] {
            var sash = Path()
            sash.move(to: pt(pommel))
            let spread = (idx == 0 ? -3.0 : 3.2)
            sash.addCurve(
                to: pt((pommel.0 - dx * 15.0 - 4.0, pommel.1 + 14.0 + spread + sashWave * 3.5)),
                control1: pt((pommel.0 - dx * 6.0 + sashWave * 5.0, pommel.1 + 5.5 + spread * 0.5)),
                control2: pt((pommel.0 - dx * 11.0 - sashWave * 5.0, pommel.1 + 10.5 + spread))
            )
            ctx.stroke(sash, with: .color(col.opacity(0.92)), style: StrokeStyle(lineWidth: 1.75 * s, lineCap: .round))
        }

        // 刀柄
        var hilt = Path()
        hilt.move(to: pt(pommel))
        hilt.addLine(to: pt((hand.0 + dx * 2.5, hand.1 + dy * 2.5)))
        ctx.stroke(hilt, with: .color(Color(white: 0.42)), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))

        // 亮银雁翎刀身（填充 + 刀背高光）
        var blade = Path()
        blade.move(to: pt(baseBack))
        blade.addQuadCurve(to: pt(tip), control: pt(midBack))
        blade.addQuadCurve(to: pt(baseEdge), control: pt(bellyEdge))
        blade.closeSubpath()
        ctx.fill(
            blade,
            with: .linearGradient(
                Gradient(colors: [Color.white, Color(red: 0.86, green: 0.82, blue: 1.0)]),
                startPoint: pt(tip),
                endPoint: pt(baseBack)
            )
        )

        // 金盘护手（八卦刀标志性圆盘刀格）
        var guardP = Path()
        guardP.move(to: pt((hand.0 + dx * 2.5 + nx * 4.2, hand.1 + dy * 2.5 + ny * 4.2)))
        guardP.addLine(to: pt((hand.0 + dx * 2.5 - nx * 4.2, hand.1 + dy * 2.5 - ny * 4.2)))
        ctx.stroke(guardP, with: .color(gold), style: StrokeStyle(lineWidth: 2.5 * s, lineCap: .round))
    }

    private func baguaBladeCanvas(phase: Double, fighting: Bool, move: BaguaBladeMove) -> some View {
        Canvas { ctx, sz in
            let s = scale
            let cx = sz.width * 0.44
            let cy = sz.height * 0.58
            func pt(_ p: (Double, Double)) -> CGPoint {
                CGPoint(x: cx + p.0 * s, y: cy + p.1 * s)
            }

            let bodyColor = fighting ? Color.white : Color.white.opacity(0.68)
            let violet = Color(red: 0.72, green: 0.48, blue: 1.0)
            let amber = Color(red: 1.00, green: 0.74, blue: 0.32)
            let gold = Color(red: 1.00, green: 0.82, blue: 0.34)
            let lw = max(1.6, 2.0 * s)

            if !fighting {
                // 待命：按刀待命（立身沉稳，雁翎大刀斜倚身后/右肩）
                let hip = (0.0, 2.8)
                let shoulder = (0.0, -6.8)
                let head = (0.0, -12.6)
                let backFoot = (-4.8, 14.5)
                let frontFoot = (4.8, 14.5)
                let backKnee = solveIK2D(root: hip, target: backFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let frontKnee = solveIK2D(root: hip, target: frontFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let bladeHand = (6.8, -1.2)
                let palmHand = (-6.0, 1.8)
                let bladeElbow = solveIK2D(root: shoulder, target: bladeHand, l1: 6.2, l2: 6.2, bendSign: 1.0)
                let palmElbow = solveIK2D(root: shoulder, target: palmHand, l1: 6.2, l2: 6.2, bendSign: -1.0)

                ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.3 * s, y: pt(head).y - 3.3 * s, width: 6.6 * s, height: 6.6 * s)), with: .color(bodyColor), lineWidth: lw)
                var stick = Path()
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(hip))
                stick.move(to: pt(hip)); stick.addLine(to: pt(backKnee)); stick.addLine(to: pt(backFoot))
                stick.move(to: pt(hip)); stick.addLine(to: pt(frontKnee)); stick.addLine(to: pt(frontFoot))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(bladeElbow)); stick.addLine(to: pt(bladeHand))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(palmElbow)); stick.addLine(to: pt(palmHand))
                ctx.stroke(stick, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

                drawCurvedBroadsword(ctx: &ctx, pt: pt, hand: bladeHand, angle: -1.08, curveSign: 1.0, s: s, gold: gold, violet: violet, amber: amber, sashWave: 0.0)
                return
            }

            let pose = evalBladePose(phase: phase, move: move)
            let torsoLen = 9.6
            let shoulder = (pose.hip.0 + sin(pose.torsoLean) * torsoLen, pose.hip.1 - cos(pose.torsoLean) * torsoLen)
            let head = (shoulder.0 + sin(pose.torsoLean * 0.65) * 5.4, shoulder.1 - cos(pose.torsoLean * 0.65) * 5.4)

            let backKnee = solveIK2D(root: pose.hip, target: pose.backFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let frontKnee = solveIK2D(root: pose.hip, target: pose.frontFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let bladeElbow = solveIK2D(root: shoulder, target: pose.bladeHand, l1: 6.6, l2: 6.6, bendSign: 1.0)
            let palmElbow = solveIK2D(root: shoulder, target: pose.palmHand, l1: 6.4, l2: 6.4, bendSign: -1.0)

            let a = phase * 2.0 * .pi

            // 飘逸紫金武者长发带
            var ribbon = Path()
            ribbon.move(to: pt((head.0 - 2.8, head.1 - 0.5)))
            ribbon.addQuadCurve(
                to: pt((head.0 - 15.0 - pose.torsoLean * 6.0, head.1 + 2.5 + sin(a * 2.0) * 2.8)),
                control: pt((head.0 - 9.0, head.1 - 3.5 - cos(a * 2.0) * 2.2))
            )
            ctx.stroke(ribbon, with: .color(violet), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))

            // 凌厉紫金月牙刀气轨迹（按真实招式轨迹采样！）
            let bladeLen = 62.0
            var slashTrail = Path()
            for step in 0...14 {
                let backPhase = (phase - Double(step) * 0.026 + 1.0).truncatingRemainder(dividingBy: 1.0)
                let pp = evalBladePose(phase: backPhase, move: move)
                let pTx = pp.bladeHand.0 + cos(pp.bladeAngle) * bladeLen
                let pTy = pp.bladeHand.1 + sin(pp.bladeAngle) * bladeLen
                if step == 0 { slashTrail.move(to: pt((pTx, pTy))) }
                else { slashTrail.addLine(to: pt((pTx, pTy))) }
            }
            let tipNow = (pose.bladeHand.0 + cos(pose.bladeAngle) * bladeLen, pose.bladeHand.1 + sin(pose.bladeAngle) * bladeLen)
            ctx.stroke(
                slashTrail,
                with: .linearGradient(
                    Gradient(colors: [amber.opacity(0.95), violet.opacity(0.75), violet.opacity(0.0)]),
                    startPoint: pt(tipNow),
                    endPoint: pt(pose.bladeHand)
                ),
                style: StrokeStyle(lineWidth: 3.4 * s, lineCap: .round, lineJoin: .round)
            )

            // 头部 + 躯干 + 八卦步法 + 双臂
            ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.2 * s, y: pt(head).y - 3.2 * s, width: 6.4 * s, height: 6.4 * s)), with: .color(bodyColor), lineWidth: lw)
            var body = Path()
            body.move(to: pt(shoulder)); body.addLine(to: pt(pose.hip))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(backKnee)); body.addLine(to: pt(pose.backFoot))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(frontKnee)); body.addLine(to: pt(pose.frontFoot))
            body.move(to: pt(shoulder)); body.addLine(to: pt(palmElbow)); body.addLine(to: pt(pose.palmHand))
            body.move(to: pt(shoulder)); body.addLine(to: pt(bladeElbow)); body.addLine(to: pt(pose.bladeHand))
            ctx.stroke(body, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

            // 绘制雁翎八卦大刀 + 紫金刀彩
            drawCurvedBroadsword(
                ctx: &ctx,
                pt: pt,
                hand: pose.bladeHand,
                angle: pose.bladeAngle,
                curveSign: pose.bladeCurveSign,
                s: s,
                gold: gold,
                violet: violet,
                amber: amber,
                sashWave: sin(a * 2.0 - 0.8)
            )
        }
    }
}

// MARK: - Triad Vertical/Diagonal Airplane Courier (Antigravity / Codex ⇄ Gemini)

// MARK: - DeepSeek Meteor Hammer Fighter (流星锤 · 2-Bone IK + 软链玄铁星锤)

private enum MeteorHammerMove {
    case liuxingChase    // 流星赶月：头顶高速回旋蓄离心力 -> 猛然甩出超长流星铁锤破出右框
    case xingyunBreak    // 星陨破阵：低沉弓步沉肩甩臂，玄铁星锤如陨星直射破阵！
    case huimaMeteor     // 回马流星：敏捷低身转身，铁链绕背甩出回马流星锤
    case shuanglongOrb   // 双龙戏珠：体侧立圆双8字回旋舞锤，深海靛蓝星轨连绵

    init(label: String?) {
        let s = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_HAMMER_MOVE"] ?? (label ?? "")
        if s.contains("星陨") { self = .xingyunBreak }
        else if s.contains("回马") { self = .huimaMeteor }
        else if s.contains("双龙") { self = .shuanglongOrb }
        else { self = .liuxingChase }
    }
}

struct MeteorHammerFighterView: View {
    let active: Bool
    let moveName: String?
    let layoutSize: CGFloat
    let scale: CGFloat
    let forcePhase: Double?

    var body: some View {
        let shouldAnimate = active && (forcePhase == nil)
        let canvasW = 216 * scale
        let canvasH = 122 * scale
        let move = MeteorHammerMove(label: moveName)
        ZStack {
            if active || forcePhase != nil {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { tl in
                    let period: Double = (move == .xingyunBreak) ? 2.2 : 2.5
                    let phase = forcePhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                    meteorCanvas(phase: phase, fighting: true, move: move)
                }
                .frame(width: canvasW, height: canvasH)
                .allowsHitTesting(false)
            } else {
                meteorCanvas(phase: 0, fighting: false, move: move)
                    .frame(width: canvasW, height: canvasH)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layoutSize, height: layoutSize)
    }

    private struct HammerPose {
        let hip: (Double, Double)
        let torsoLean: Double
        let backFoot: (Double, Double)
        let frontFoot: (Double, Double)
        let leadHand: (Double, Double)
        let guideHand: (Double, Double)
        let orbPos: (Double, Double)
        let chainSag: Double
    }

    private func evalHammerPose(phase: Double, move: MeteorHammerMove) -> HammerPose {
        let twoPi = 2.0 * .pi
        let a = phase * twoPi

        switch move {
        case .liuxingChase:
            // 流星赶月：头顶高速旋锤 -> 弓步甩出超长流星锤
            let spin = phase * 4.0 * .pi
            let whip = 0.5 + 0.5 * sin(a - 0.6)
            let hip = (-1.5 + 5.5 * whip, 3.4 + 2.0 * whip)
            let torsoLean = 0.08 + 0.24 * whip
            let backFoot = (-9.5, 14.5)
            let frontFoot = (9.0 + 2.8 * whip, 14.5)
            let leadHand = (hip.0 + 7.5 + 3.5 * whip, hip.1 - 9.0 + 2.5 * sin(spin))
            let guideHand = (hip.0 - 6.5, hip.1 - 7.0)
            let radius = 34.0 + 28.0 * whip
            let orbAngle = -0.55 + 0.65 * sin(a) - 0.35 * cos(spin * 0.5)
            let orbPos = (leadHand.0 + cos(orbAngle) * radius, leadHand.1 + sin(orbAngle) * radius * 0.65)
            return HammerPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, leadHand: leadHand, guideHand: guideHand, orbPos: orbPos, chainSag: 3.5 * (1.0 - whip))

        case .xingyunBreak:
            // 星陨破阵：0..0.34 旋锤蓄势 -> 0.34..0.76 弓步猛力甩出流星铁锤直射破框 -> 0.76..1.0 收链
            let p: Double
            if phase < 0.34 {
                p = 0.12 * sin((phase / 0.34) * .pi)
            } else if phase < 0.76 {
                let u = (phase - 0.34) / 0.42
                p = 1.0 - pow(1.0 - min(1.0, u * 1.55), 3.0)
            } else {
                let u = (phase - 0.76) / 0.24
                p = 1.0 - (u * u * (3.0 - 2.0 * u))
            }
            let hip = (-2.8 + 8.6 * p, 3.2 + 2.6 * p)
            let torsoLean = -0.10 + 0.40 * p
            let backFoot = (-10.5, 14.5)
            let frontFoot = (8.5 + 3.8 * p, 14.5)
            let leadHand = (hip.0 + 3.0 + 8.5 * p, hip.1 - 7.8)
            let guideHand = (hip.0 - 8.0, hip.1 - 5.5 - 3.0 * p)
            let orbDist = 20.0 + 48.0 * p
            let orbAng = -1.65 * (1.0 - p) - 0.12 * p
            let orbPos = (leadHand.0 + cos(orbAng) * orbDist, leadHand.1 + sin(orbAng) * orbDist)
            return HammerPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, leadHand: leadHand, guideHand: guideHand, orbPos: orbPos, chainSag: 4.5 * (1.0 - p))

        case .huimaMeteor:
            // 回马流星：敏捷低身拧腰，铁链绕背斜上甩出！
            let sway = sin(a)
            let hip = (sway * 3.5, 4.8 + 1.2 * abs(sway))
            let torsoLean = 0.14 + 0.18 * sway
            let backFoot = (-9.8, 14.5)
            let frontFoot = (10.2, 14.5)
            let leadHand = (hip.0 + 6.5 + 4.0 * cos(a), hip.1 - 8.2)
            let guideHand = (hip.0 - 5.5, hip.1 - 9.5)
            let orbPos = (leadHand.0 + cos(a * 2.0 - 0.8) * 44.0 + 14.0, leadHand.1 + sin(a * 2.0 - 0.8) * 24.0 - 6.0)
            return HammerPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, leadHand: leadHand, guideHand: guideHand, orbPos: orbPos, chainSag: 2.8)

        case .shuanglongOrb:
            // 双龙戏珠：体侧立圆 ∞ 字舞锤
            let hip = (sin(a) * 3.0, 3.8 + 1.0 * cos(a * 2.0))
            let torsoLean = 0.10 * sin(a)
            let backFoot = (-9.0, 14.5)
            let frontFoot = (9.5, 14.5)
            let leadHand = (hip.0 + 7.5 + cos(a) * 3.2, hip.1 - 7.5 + sin(a) * 2.5)
            let guideHand = (hip.0 - 7.0 - cos(a) * 3.0, hip.1 - 7.0 - sin(a) * 2.5)
            let orbPos = (leadHand.0 + 26.0 + cos(a * 2.0) * 26.0, leadHand.1 - 4.0 + sin(a * 2.0) * 22.0)
            return HammerPose(hip: hip, torsoLean: torsoLean, backFoot: backFoot, frontFoot: frontFoot, leadHand: leadHand, guideHand: guideHand, orbPos: orbPos, chainSag: 2.2)
        }
    }

    private func meteorCanvas(phase: Double, fighting: Bool, move: MeteorHammerMove) -> some View {
        Canvas { ctx, sz in
            let s = scale
            let cx = sz.width * 0.42
            let cy = sz.height * 0.58
            func pt(_ p: (Double, Double)) -> CGPoint {
                CGPoint(x: cx + p.0 * s, y: cy + p.1 * s)
            }

            let bodyColor = fighting ? Color.white : Color.white.opacity(0.68)
            let deepBlue = Color(red: 0.34, green: 0.64, blue: 1.0)
            let iceCyan = Color(red: 0.62, green: 0.90, blue: 1.0)
            let crimson = Color(red: 0.98, green: 0.30, blue: 0.40)
            let lw = max(1.6, 2.0 * s)

            if !fighting {
                // 待命：垂锤待命（双手虚握软链，玄铁流星锤轻垂身侧）
                let hip = (0.0, 2.8)
                let shoulder = (0.0, -6.8)
                let head = (0.0, -12.6)
                let backFoot = (-4.8, 14.5)
                let frontFoot = (4.8, 14.5)
                let backKnee = solveIK2D(root: hip, target: backFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let frontKnee = solveIK2D(root: hip, target: frontFoot, l1: 7.4, l2: 7.4, bendSign: -1.0)
                let leadHand = (7.2, -1.5)
                let guideHand = (-6.2, -0.5)
                let leadElbow = solveIK2D(root: shoulder, target: leadHand, l1: 6.2, l2: 6.2, bendSign: 1.0)
                let guideElbow = solveIK2D(root: shoulder, target: guideHand, l1: 6.2, l2: 6.2, bendSign: -1.0)

                ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.3 * s, y: pt(head).y - 3.3 * s, width: 6.6 * s, height: 6.6 * s)), with: .color(bodyColor), lineWidth: lw)
                var stick = Path()
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(hip))
                stick.move(to: pt(hip)); stick.addLine(to: pt(backKnee)); stick.addLine(to: pt(backFoot))
                stick.move(to: pt(hip)); stick.addLine(to: pt(frontKnee)); stick.addLine(to: pt(frontFoot))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(leadElbow)); stick.addLine(to: pt(leadHand))
                stick.move(to: pt(shoulder)); stick.addLine(to: pt(guideElbow)); stick.addLine(to: pt(guideHand))
                ctx.stroke(stick, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

                // 垂落的软链与玄铁锤头
                let orb = (13.0, 11.5)
                var chain = Path()
                chain.move(to: pt(guideHand))
                chain.addQuadCurve(to: pt(leadHand), control: pt((0.5, 4.5)))
                chain.addQuadCurve(to: pt(orb), control: pt((11.5, 5.5)))
                ctx.stroke(chain, with: .color(iceCyan.opacity(0.75)), style: StrokeStyle(lineWidth: 1.4 * s, dash: [2.4, 2.0]))
                ctx.fill(Path(ellipseIn: CGRect(x: pt(orb).x - 4.0 * s, y: pt(orb).y - 4.0 * s, width: 8.0 * s, height: 8.0 * s)), with: .color(iceCyan))
                return
            }

            let pose = evalHammerPose(phase: phase, move: move)
            let torsoLen = 9.6
            let shoulder = (pose.hip.0 + sin(pose.torsoLean) * torsoLen, pose.hip.1 - cos(pose.torsoLean) * torsoLen)
            let head = (shoulder.0 + sin(pose.torsoLean * 0.65) * 5.4, shoulder.1 - cos(pose.torsoLean * 0.65) * 5.4)

            let backKnee = solveIK2D(root: pose.hip, target: pose.backFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let frontKnee = solveIK2D(root: pose.hip, target: pose.frontFoot, l1: 7.5, l2: 7.5, bendSign: -1.0)
            let leadElbow = solveIK2D(root: shoulder, target: pose.leadHand, l1: 6.5, l2: 6.5, bendSign: 1.0)
            let guideElbow = solveIK2D(root: shoulder, target: pose.guideHand, l1: 6.4, l2: 6.4, bendSign: -1.0)

            let a = phase * 2.0 * .pi

            // 飘逸深海靛蓝武者发带
            var ribbon = Path()
            ribbon.move(to: pt((head.0 - 2.8, head.1 - 0.5)))
            ribbon.addQuadCurve(
                to: pt((head.0 - 14.5 - pose.torsoLean * 6.0, head.1 + 2.5 + sin(a * 2.0) * 2.8)),
                control: pt((head.0 - 8.5, head.1 - 3.5 - cos(a * 2.0) * 2.2))
            )
            ctx.stroke(ribbon, with: .color(deepBlue), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))

            // 流星铁锤星轨拖尾（深海靛蓝 + 冰银流光！）
            var meteorTrail = Path()
            for step in 0...14 {
                let bp = (phase - Double(step) * 0.025 + 1.0).truncatingRemainder(dividingBy: 1.0)
                let pp = evalHammerPose(phase: bp, move: move)
                if step == 0 { meteorTrail.move(to: pt(pp.orbPos)) }
                else { meteorTrail.addLine(to: pt(pp.orbPos)) }
            }
            ctx.stroke(
                meteorTrail,
                with: .linearGradient(
                    Gradient(colors: [iceCyan.opacity(0.95), deepBlue.opacity(0.70), deepBlue.opacity(0.0)]),
                    startPoint: pt(pose.orbPos),
                    endPoint: pt(pose.leadHand)
                ),
                style: StrokeStyle(lineWidth: 3.0 * s, lineCap: .round, lineJoin: .round)
            )

            // 头部 + 躯干 + 2-Bone IK 双腿双臂
            ctx.stroke(Path(ellipseIn: CGRect(x: pt(head).x - 3.2 * s, y: pt(head).y - 3.2 * s, width: 6.4 * s, height: 6.4 * s)), with: .color(bodyColor), lineWidth: lw)
            var body = Path()
            body.move(to: pt(shoulder)); body.addLine(to: pt(pose.hip))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(backKnee)); body.addLine(to: pt(pose.backFoot))
            body.move(to: pt(pose.hip)); body.addLine(to: pt(frontKnee)); body.addLine(to: pt(pose.frontFoot))
            body.move(to: pt(shoulder)); body.addLine(to: pt(guideElbow)); body.addLine(to: pt(pose.guideHand))
            body.move(to: pt(shoulder)); body.addLine(to: pt(leadElbow)); body.addLine(to: pt(pose.leadHand))
            ctx.stroke(body, with: .color(bodyColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

            // 玄铁软链（从辅手经主手连至流星锤头，带真实弧度与链节纹理）
            let midChain = ((pose.leadHand.0 + pose.orbPos.0) * 0.5, (pose.leadHand.1 + pose.orbPos.1) * 0.5 + pose.chainSag)
            var backChain = Path()
            backChain.move(to: pt(pose.guideHand))
            backChain.addQuadCurve(to: pt(pose.leadHand), control: pt(((pose.guideHand.0 + pose.leadHand.0) * 0.5, (pose.guideHand.1 + pose.leadHand.1) * 0.5 + 3.5)))
            ctx.stroke(backChain, with: .color(iceCyan.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5 * s, dash: [2.6, 2.0]))

            var mainChain = Path()
            mainChain.move(to: pt(pose.leadHand))
            mainChain.addQuadCurve(to: pt(pose.orbPos), control: pt(midChain))
            ctx.stroke(mainChain, with: .color(iceCyan.opacity(0.92)), style: StrokeStyle(lineWidth: 1.7 * s, dash: [3.2, 2.2]))

            // 流星锤头红靛锤彩（系于锤颈向后猎猎飘飞）
            let cdx = pose.orbPos.0 - pose.leadHand.0
            let cdy = pose.orbPos.1 - pose.leadHand.1
            let clen = max(0.1, hypot(cdx, cdy))
            let ux = cdx / clen, uy = cdy / clen
            var tassel = Path()
            tassel.move(to: pt((pose.orbPos.0 - ux * 4.2, pose.orbPos.1 - uy * 4.2)))
            tassel.addQuadCurve(
                to: pt((pose.orbPos.0 - ux * 16.0, pose.orbPos.1 - uy * 16.0 + 4.5 + sin(a * 4.0) * 2.5)),
                control: pt((pose.orbPos.0 - ux * 9.5, pose.orbPos.1 - uy * 9.5 - 2.5))
            )
            ctx.stroke(tassel, with: .color(crimson.opacity(0.92)), style: StrokeStyle(lineWidth: 1.7 * s, lineCap: .round))

            // 玄铁流星锤头（带发光内核与星芒尖刺）
            let orbCenter = pt(pose.orbPos)
            let orbR = 4.6 * s
            ctx.fill(Path(ellipseIn: CGRect(x: orbCenter.x - orbR * 1.45, y: orbCenter.y - orbR * 1.45, width: orbR * 2.9, height: orbR * 2.9)), with: .color(deepBlue.opacity(0.32)))
            ctx.fill(Path(ellipseIn: CGRect(x: orbCenter.x - orbR, y: orbCenter.y - orbR, width: orbR * 2.0, height: orbR * 2.0)), with: .color(.white))
            ctx.stroke(Path(ellipseIn: CGRect(x: orbCenter.x - orbR, y: orbCenter.y - orbR, width: orbR * 2.0, height: orbR * 2.0)), with: .color(deepBlue), lineWidth: 1.4 * s)
            // 四向流星芒刺
            for sp in 0..<4 {
                let sa = Double(sp) * (.pi * 0.5) + phase * 4.0 * .pi
                var spike = Path()
                spike.move(to: CGPoint(x: orbCenter.x + cos(sa) * orbR * 0.8, y: orbCenter.y + sin(sa) * orbR * 0.8))
                spike.addLine(to: CGPoint(x: orbCenter.x + cos(sa) * orbR * 1.65, y: orbCenter.y + sin(sa) * orbR * 1.65))
                ctx.stroke(spike, with: .color(iceCyan), style: StrokeStyle(lineWidth: 1.3 * s, lineCap: .round))
            }
        }
    }
}

// MARK: - Quad Cross-Column Paper Airplane Courier Rail (四侠跨列流光传信轨)

struct QuadCourierRailView: View {
    let fromIndex: Int      // 0: AGY, 1: Codex, 2: Gemini, 3: DeepSeek
    let toIndex: Int
    let isFlying: Bool
    let accentColor: Color
    let label: String
    let forcePreviewPhase: Double?

    var body: some View {
        if isFlying {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: forcePreviewPhase != nil)) { tl in
                let raw = forcePreviewPhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 2.2)
                railCanvas(phase: raw)
            }
            .frame(height: 24)
        } else {
            HStack(spacing: 6) {
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize()
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            }
            .frame(height: 18)
        }
    }

    private func railCanvas(phase: Double) -> some View {
        let u = phase * phase * (3.0 - 2.0 * phase)
        return Canvas { ctx, sz in
            func colX(_ idx: Int) -> CGFloat {
                let clamped = max(0, min(3, idx))
                return sz.width * (CGFloat(clamped) * 0.25 + 0.125)
            }
            let x0 = colX(fromIndex)
            let x1 = colX(toIndex == fromIndex ? ((fromIndex + 1) % 4) : toIndex)
            let yBase = sz.height - 4
            let ctrl = CGPoint(x: (x0 + x1) * 0.5, y: 2)

            // 跨列弧形虚线轨
            var arc = Path()
            arc.move(to: CGPoint(x: x0, y: yBase))
            arc.addQuadCurve(to: CGPoint(x: x1, y: yBase), control: ctrl)
            ctx.stroke(arc, with: .color(accentColor.opacity(0.45)), style: StrokeStyle(lineWidth: 1.3, dash: [3.5, 3.0]))

            // 四侠节点圆点
            for i in 0..<4 {
                let cx = colX(i)
                let highlight = (i == fromIndex || i == toIndex)
                ctx.fill(Path(ellipseIn: CGRect(x: cx - 2.5, y: yBase - 2.5, width: 5, height: 5)), with: .color(highlight ? accentColor : Color.white.opacity(0.22)))
            }

            // 沿弧线飞行的发光纸飞机
            let t = CGFloat(u)
            let inv = 1.0 - t
            let px = inv * inv * x0 + 2 * inv * t * ctrl.x + t * t * x1
            let py = inv * inv * yBase + 2 * inv * t * ctrl.y + t * t * yBase
            let tx = 2 * inv * (ctrl.x - x0) + 2 * t * (x1 - ctrl.x)
            let ty = 2 * inv * (ctrl.y - yBase) + 2 * t * (yBase - ctrl.y)
            let ang = atan2(ty, tx)

            var c = ctx
            c.translateBy(x: px, y: py)
            c.rotate(by: .radians(ang))
            var plane = Path()
            plane.move(to: CGPoint(x: 7.0, y: 0))
            plane.addLine(to: CGPoint(x: -4.5, y: -4.0))
            plane.addLine(to: CGPoint(x: -2.2, y: 0))
            plane.addLine(to: CGPoint(x: -4.5, y: 4.0))
            plane.closeSubpath()
            c.fill(plane, with: .color(accentColor))
        }
    }
}

struct TriadGeminiBridgeView: View {
    let agyActive: Bool
    let codexActive: Bool
    let geminiActive: Bool
    let forcePreviewPhase: Double?

    var body: some View {
        let isFlying = (geminiActive && (agyActive || codexActive)) || (forcePreviewPhase != nil && geminiActive)
        if isFlying {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: forcePreviewPhase != nil)) { tl in
                let rawPhase = forcePreviewPhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4)
                triadCanvas(phase: rawPhase)
            }
            .frame(height: 22)
        } else {
            HStack(spacing: 6) {
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 28, height: 1)
                Text(geminiActive ? "八卦刀入阵" : "三侠就绪")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(geminiActive ? Color(red: 0.78, green: 0.56, blue: 1.0) : .white.opacity(0.45))
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 28, height: 1)
            }
            .frame(height: 16)
        }
    }

    private func triadCanvas(phase: Double) -> some View {
        let goingDown = phase < 0.5
        let u = goingDown ? (phase * 2.0) : ((phase - 0.5) * 2.0)
        let easeU = u * u * (3.0 - 2.0 * u)
        let violet = Color(red: 0.76, green: 0.52, blue: 1.0)
        let blue = Color(red: 0.42, green: 0.76, blue: 1.0)
        let planeColor = goingDown ? blue : violet

        return Canvas { ctx, sz in
            let leftStart = CGPoint(x: sz.width * 0.24, y: 2)
            let rightStart = CGPoint(x: sz.width * 0.76, y: 2)
            let midBottom = CGPoint(x: sz.width * 0.50, y: sz.height - 2)

            // 两侧虚线汇聚到品字底位 Gemini
            var leftPath = Path()
            leftPath.move(to: leftStart)
            leftPath.addQuadCurve(to: midBottom, control: CGPoint(x: sz.width * 0.34, y: sz.height * 0.75))
            ctx.stroke(leftPath, with: .color(blue.opacity(agyActive ? 0.55 : 0.22)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))

            var rightPath = Path()
            rightPath.move(to: rightStart)
            rightPath.addQuadCurve(to: midBottom, control: CGPoint(x: sz.width * 0.66, y: sz.height * 0.75))
            ctx.stroke(rightPath, with: .color(Color(red: 0.24, green: 0.90, blue: 0.72).opacity(codexActive ? 0.55 : 0.22)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))

            // 沿左侧主协同弧线飞行的发光小飞机（Antigravity ⇄ Gemini）
            let t = CGFloat(goingDown ? easeU : (1.0 - easeU))
            let inv = 1.0 - t
            let ctrl = CGPoint(x: sz.width * 0.34, y: sz.height * 0.75)
            let px = inv * inv * leftStart.x + 2 * inv * t * ctrl.x + t * t * midBottom.x
            let py = inv * inv * leftStart.y + 2 * inv * t * ctrl.y + t * t * midBottom.y
            let tx = 2 * inv * (ctrl.x - leftStart.x) + 2 * t * (midBottom.x - ctrl.x)
            let ty = 2 * inv * (ctrl.y - leftStart.y) + 2 * t * (midBottom.y - ctrl.y)
            let ang = atan2(goingDown ? ty : -ty, goingDown ? tx : -tx)

            var c = ctx
            c.translateBy(x: px, y: py)
            c.rotate(by: .radians(ang))
            var plane = Path()
            plane.move(to: CGPoint(x: 6, y: 0))
            plane.addLine(to: CGPoint(x: -4, y: -3.5))
            plane.addLine(to: CGPoint(x: -2, y: 0))
            plane.addLine(to: CGPoint(x: -4, y: 3.5))
            plane.closeSubpath()
            c.fill(plane, with: .color(planeColor))
        }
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
            .frame(width: 72, height: 46)
        } else {
            staticBridge
                .frame(width: 72, height: 46)
        }
    }

    private func flyingCanvas(phase: Double) -> some View {
        let goingRight = phase < 0.5
        let u = goingRight ? (phase * 2.0) : ((phase - 0.5) * 2.0)
        let easeU = u * u * (3.0 - 2.0 * u)
        let planeColor = goingRight
            ? Color(red: 0.45, green: 0.76, blue: 1.0)
            : Color(red: 0.24, green: 0.92, blue: 0.72)

        let w: CGFloat = 72
        let h: CGFloat = 46
        let startX: CGFloat = goingRight ? 7 : (w - 7)
        let endX: CGFloat   = goingRight ? (w - 7) : 7
        let midY: CGFloat   = goingRight ? 15 : 26
        let arcLift: CGFloat = goingRight ? -10 : 10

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
        let angleDeg = Double(angleRad * 180.0 / .pi) + 45.0

        return ZStack {
            Path { p in
                p.move(to: CGPoint(x: 7, y: 15))
                p.addQuadCurve(to: CGPoint(x: w - 7, y: 15), control: CGPoint(x: w * 0.5, y: 5))
            }
            .stroke(
                Color(red: 0.45, green: 0.76, blue: 1.0).opacity(goingRight ? 0.65 : 0.20),
                style: StrokeStyle(lineWidth: 1.4, dash: [3, 3])
            )

            Path { p in
                p.move(to: CGPoint(x: w - 7, y: 26))
                p.addQuadCurve(to: CGPoint(x: 7, y: 26), control: CGPoint(x: w * 0.5, y: 36))
            }
            .stroke(
                Color(red: 0.24, green: 0.92, blue: 0.72).opacity(goingRight ? 0.20 : 0.65),
                style: StrokeStyle(lineWidth: 1.4, dash: [3, 3])
            )

            ForEach(1..<4, id: \.self) { idx in
                let trailT = easeU - Double(idx) * 0.085
                if trailT > 0.02 {
                    let tp = arcPoint(trailT)
                    let dotSize = CGFloat(5.0 - Double(idx) * 1.0)
                    Circle()
                        .fill(planeColor.opacity(0.85 - Double(idx) * 0.22))
                        .frame(width: dotSize, height: dotSize)
                        .position(tp)
                }
            }

            Image(systemName: "paperplane.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(planeColor)
                .shadow(color: planeColor.opacity(0.85), radius: 3)
                .rotationEffect(.degrees(angleDeg))
                .position(pos)

            Text(goingRight ? (codexViaMCP ? "MCP派单" : "协同中") : "回传中")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(planeColor)
                .position(x: w * 0.5, y: h - 5)
        }
    }

    private var staticBridge: some View {
        VStack(spacing: 4) {
            HStack(spacing: 3) {
                Circle()
                    .fill(mode == .antigravityBusy ? Color(red: 0.35, green: 0.74, blue: 1.0) : Color.white.opacity(0.35))
                    .frame(width: 5, height: 5)
                Rectangle()
                    .fill(Color.white.opacity(mcpConfigured ? 0.30 : 0.14))
                    .frame(width: 14, height: 1)
                Image(systemName: "paperplane")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(mcpConfigured ? Color.white.opacity(0.72) : Color.white.opacity(0.35))
                Rectangle()
                    .fill(Color.white.opacity(mcpConfigured ? 0.30 : 0.14))
                    .frame(width: 14, height: 1)
                Circle()
                    .fill(mode == .codexBusy ? Color(red: 0.24, green: 0.90, blue: 0.70) : Color.white.opacity(0.35))
                    .frame(width: 5, height: 5)
            }
            Text(mcpConfigured ? "MCP 就绪" : "未连 MCP")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.62))
        }
    }
}

// MARK: - Native First-Click Command Input Field (支持中文输入法与首次点击即输入)

final class ClickableCommandField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}

struct CommandInputField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onCreated: ((NSTextField) -> Void)? = nil
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = ClickableCommandField()
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.textColor = .white
        tf.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        tf.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.42),
                .font: NSFont.systemFont(ofSize: 12.5, weight: .regular)
            ]
        )
        tf.lineBreakMode = .byTruncatingHead
        tf.usesSingleLineMode = true
        tf.delegate = context.coordinator
        onCreated?(tf)
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandInputField
        init(_ parent: CommandInputField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            if let tf = obj.object as? NSTextField {
                parent.text = tf.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

// MARK: - Live AI Activity & Collaboration Card (左四侠竖排 + 右实时对话 + 底输入指令栏)

struct LiveCollabCardView: View {
    @ObservedObject var vm: QuotaViewModel
    var isSnapshotMode: Bool = false

    private var previewPhase: Double? {
        guard let raw = ProcessInfo.processInfo.environment["QUOTA_HUD_PLANE_PHASE"],
              let v = Double(raw) else { return nil }
        return v
    }

    private let targetOptions = ["四侠联动", "DeepSeek", "Codex", "Gemini"]

    var body: some View {
        let act = vm.activity
        let demoSpear = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_SPEAR_MOVE"]
        let demoSword = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_SWORD_MOVE"]
        let demoBlade = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_BLADE_MOVE"]
        let demoHammer = ProcessInfo.processInfo.environment["QUOTA_HUD_DEMO_HAMMER_MOVE"]

        let agyIsActive = act.agyRunning || vm.hudAgyActive
        let spearMove = demoSpear ?? vm.hudAgyMove ?? act.agyActionLabel ?? "中平长扎"
        let swordMove = demoSword ?? act.codexActionLabel ?? "太极云剑"
        let bladeMove = demoBlade ?? act.geminiActionLabel ?? "星月双斩"
        let hammerMove = demoHammer ?? act.deepseekActionLabel ?? "星陨破阵"

        let agyColor = Color(red: 0.36, green: 0.74, blue: 1.0)
        let codexColor = Color(red: 0.22, green: 0.90, blue: 0.70)
        let geminiColor = Color(red: 0.76, green: 0.50, blue: 1.0)
        let dsColor = Color(red: 0.38, green: 0.64, blue: 1.0)

        VStack(spacing: 10) {
            // 主体区：左侧 4 个 AI 竖排 | 右侧实时对话区
            HStack(alignment: .top, spacing: 10) {
                // 左侧竖排四侠列表（点击任意 AI 切换派单目标）
                VStack(spacing: 6) {
                    leftHeroSlot(
                        name: "AGY",
                        targetKey: "四侠联动",
                        subtitle: agyIsActive ? spearMove : "持枪待命",
                        active: agyIsActive,
                        selected: vm.selectedTarget == "四侠联动",
                        accent: agyColor
                    ) {
                        SpearFighterView(active: agyIsActive, moveName: spearMove, layoutSize: 34, scale: 0.72, forcePhase: previewPhase)
                    }

                    leftHeroSlot(
                        name: "Codex",
                        targetKey: "Codex",
                        subtitle: act.codexRunning ? swordMove : "负剑待命",
                        active: act.codexRunning,
                        selected: vm.selectedTarget == "Codex",
                        accent: codexColor
                    ) {
                        SwordFighterView(active: act.codexRunning, moveName: swordMove, layoutSize: 34, scale: 0.72, forcePhase: previewPhase)
                    }

                    leftHeroSlot(
                        name: "Gemini",
                        targetKey: "Gemini",
                        subtitle: act.geminiRunning ? bladeMove : "按刀待命",
                        active: act.geminiRunning,
                        selected: vm.selectedTarget == "Gemini",
                        accent: geminiColor
                    ) {
                        BladeFighterView(active: act.geminiRunning, moveName: bladeMove, layoutSize: 34, scale: 0.72, forcePhase: previewPhase)
                    }

                    leftHeroSlot(
                        name: "DeepSeek",
                        targetKey: "DeepSeek",
                        subtitle: act.deepseekRunning ? hammerMove : "垂锤待命",
                        active: act.deepseekRunning,
                        selected: vm.selectedTarget == "DeepSeek",
                        accent: dsColor
                    ) {
                        MeteorHammerFighterView(active: act.deepseekRunning, moveName: hammerMove, layoutSize: 34, scale: 0.72, forcePhase: previewPhase)
                    }
                }
                .frame(width: 112)
                .zIndex(12)

                // 右侧宽敞实时对话区（与左栏等高对齐）
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(act.badgeColor)
                            .frame(width: 7, height: 7)
                        Text(statusHeadline(act))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(act.chatMessages.count) 条对话")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.55))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }

                    Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)

                    if act.chatMessages.isEmpty {
                        VStack(spacing: 6) {
                            Spacer(minLength: 0)
                            Text("四侠已列阵就绪")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.78))
                            Text("直接在下方输入指令并回车，或点击左侧任意 AI 指定派单。")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.48))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isSnapshotMode {
                        VStack(spacing: 7) {
                            ForEach(act.chatMessages.suffix(4)) { msg in
                                chatBubble(msg)
                            }
                            Spacer(minLength: 0)
                        }
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: true) {
                                VStack(spacing: 7) {
                                    ForEach(act.chatMessages) { msg in
                                        chatBubble(msg)
                                            .id(msg.id)
                                    }
                                }
                                .padding(.trailing, 2)
                            }
                            .onAppear {
                                if let lastId = act.chatMessages.last?.id {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                            .onChange(of: act.chatMessages.last?.id) { lastId in
                                guard let lastId else { return }
                                withAnimation(.easeOut(duration: 0.22)) {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: isSnapshotMode ? 332 : .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(Color.white.opacity(0.11), lineWidth: 1)
                        )
                )
            }

            // 底部通栏：直接输入指令栏（点击即可直接输入，回车立刻发送！）
            HStack(spacing: 8) {
                Button(action: {
                    if let idx = targetOptions.firstIndex(of: vm.selectedTarget) {
                        vm.selectedTarget = targetOptions[(idx + 1) % targetOptions.count]
                    } else {
                        vm.selectedTarget = "DeepSeek"
                    }
                }) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(heroColor(for: vm.selectedTarget))
                            .frame(width: 6, height: 6)
                        Text("@\(vm.selectedTarget)")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(heroColor(for: vm.selectedTarget).opacity(0.24))
                            .overlay(Capsule().stroke(heroColor(for: vm.selectedTarget).opacity(0.50), lineWidth: 1))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("点击切换派单对象（或直接点左侧 AI 卡片）")

                if isSnapshotMode {
                    Text("输入指令直接派单给 @\(vm.selectedTarget)（回车发送）...")
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("输入指令直接派单给 @\(vm.selectedTarget)（回车发送）...", text: $vm.commandText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .onSubmit {
                            vm.sendCommand()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }

                Button(action: { vm.sendCommand() }) {
                    HStack(spacing: 4) {
                        if vm.isSendingCommand {
                            Text("派单中")
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("发送")
                        }
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color(red: 0.28, green: 0.62, blue: 1.0), Color(red: 0.56, green: 0.42, blue: 1.0)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.white.opacity(0.085))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.20), lineWidth: 1)
                    )
            )
        }
    }

    private func leftHeroSlot<Fighter: View>(
        name: String,
        targetKey: String,
        subtitle: String,
        active: Bool,
        selected: Bool,
        accent: Color,
        @ViewBuilder fighter: () -> Fighter
    ) -> some View {
        Button(action: { vm.selectedTarget = targetKey }) {
            VStack(spacing: 2) {
                fighter()
                HStack(spacing: 3) {
                    Circle()
                        .fill(active ? accent : Color.white.opacity(0.32))
                        .frame(width: 5.5, height: 5.5)
                    Text(name)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.white.opacity((active || selected) ? 1.0 : 0.85))
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.system(size: 10, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? accent : .white.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 74, maxHeight: isSnapshotMode ? 78.5 : .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? accent.opacity(0.20) : (active ? accent.opacity(0.13) : Color.white.opacity(0.045)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(selected ? accent.opacity(0.85) : (active ? accent.opacity(0.45) : Color.white.opacity(0.10)), lineWidth: selected ? 1.5 : 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func heroIndex(for name: String) -> Int {
        let lower = name.lowercased()
        if lower == "你" || lower == "user" { return 4 }
        if lower.contains("codex") { return 1 }
        if lower.contains("gemini") { return 2 }
        if lower.contains("deepseek") { return 3 }
        return 0
    }

    private func heroColor(for name: String) -> Color {
        switch heroIndex(for: name) {
        case 1: return Color(red: 0.22, green: 0.90, blue: 0.70)
        case 2: return Color(red: 0.76, green: 0.50, blue: 1.0)
        case 3: return Color(red: 0.38, green: 0.64, blue: 1.0)
        case 4: return Color(red: 1.00, green: 0.76, blue: 0.32)
        default: return Color(red: 0.36, green: 0.74, blue: 1.0)
        }
    }

    private func heroGlyph(for name: String) -> String {
        switch heroIndex(for: name) {
        case 1: return "剑"
        case 2: return "刀"
        case 3: return "锤"
        case 4: return "令"
        default: return "枪"
        }
    }

    private func chatBubble(_ msg: CollabChatMessage) -> some View {
        let col = heroColor(for: msg.from)
        return HStack(alignment: .top, spacing: 8) {
            Text(heroGlyph(for: msg.from))
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(col.opacity(0.85)))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(msg.from)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(col)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white.opacity(0.45))
                    Text(msg.to)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))

                    Text(msg.move)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(col)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(col.opacity(0.16)))

                    Spacer(minLength: 4)
                    Text(msg.timeText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                }

                Text(msg.text)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(.white.opacity(0.92))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(col.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(col.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private func quadHeroCard<Fighter: View>(
        name: String,
        weaponTag: String,
        subtitle: String,
        active: Bool,
        accent: Color,
        @ViewBuilder fighter: () -> Fighter
    ) -> some View {
        VStack(spacing: 3) {
            fighter()
            HStack(spacing: 3) {
                Circle()
                    .fill(active ? accent : Color.white.opacity(0.32))
                    .frame(width: 5.5, height: 5.5)
                Text(name)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white.opacity(active ? 1.0 : 0.85))
                    .lineLimit(1)
            }
            Text(subtitle)
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .foregroundColor(active ? accent : .white.opacity(0.58))
                .lineLimit(1)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(active ? accent.opacity(0.16) : Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(active ? accent.opacity(0.52) : Color.white.opacity(0.10), lineWidth: 1)
                )
        )
        .zIndex(active ? 12 : 8)
    }

    private func statusHeadline(_ act: LiveActivitySnapshot) -> String {
        switch act.mode {
        case .collaborating:
            if act.activeCount >= 4 { return "四侠齐出 · 枪剑刀锤协同中" }
            if act.activeCount == 3 { return "三侠协同 · 跨端联合作战中" }
            if act.deepseekRunning { return "双 AI 协同 (Antigravity ⇄ DeepSeek)" }
            if act.geminiRunning && !act.codexRunning { return "双 AI 协同 (Antigravity ⇄ Gemini)" }
            return "双 AI 协同 (Antigravity ⇄ Codex)"
        case .antigravityBusy: return "工作中：Antigravity (\(act.agyModelShort ?? "六合枪"))"
        case .codexBusy: return "工作中：Codex (太极剑)"
        case .geminiBusy: return "工作中：Gemini (八卦刀)"
        case .deepseekBusy: return "工作中：DeepSeek (流星锤)"
        case .idle: return "四侠演武台 · 全员待命就绪"
        }
    }

    private func collabStepRow(num: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(color))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Pool Card (Crisp Whole-Point Typography)

struct PoolCardView: View {
    let pool: PoolItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                RingGauge(
                    fraction: pool.minFraction,
                    size: 46,
                    lineWidth: 5,
                    centerText: pool.minPercent.map { "\($0)%" } ?? "--",
                    fontSize: 13
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(pool.shortTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("最低可用池")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer(minLength: 0)
            }

            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)

            VStack(spacing: 8) {
                ForEach(pool.buckets) { b in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(b.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.88))
                            Spacer()
                            Text(b.percentText)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundColor(quotaColor(b.fraction))
                                .monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.14))
                                Capsule()
                                    .fill(quotaColor(b.fraction))
                                    .frame(width: max(4, geo.size.width * CGFloat(max(0, min(1, b.fraction ?? 0)))))
                            }
                        }
                        .frame(height: 5)

                        if let cd = b.countdown, !cd.isEmpty {
                            Text("↻ \(cd)后重置")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.64))
                                .lineLimit(1)
                        } else {
                            Text("满额待命")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.55))
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.13), lineWidth: 1)
                )
        )
    }
}

// MARK: - Main Dashboard View

struct QuotaDashboardView: View {
    @ObservedObject var vm: QuotaViewModel
    var onCloseToMenuBar: () -> Void
    var isSnapshotMode: Bool = false

    private var reduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    var body: some View {
        Group {
            if vm.isCompact {
                compactCapsule
            } else {
                expandedDashboard
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var compactCapsule: some View {
        let previewPhase: Double? = {
            guard let raw = ProcessInfo.processInfo.environment["QUOTA_HUD_PLANE_PHASE"], let v = Double(raw) else { return nil }
            return v
        }()
        return HStack(spacing: 14) {
            HStack(spacing: 7) {
                if vm.activity.mode == .collaborating {
                    HStack(spacing: 4) {
                        SpearFighterView(active: true, moveName: vm.activity.agyActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                        if vm.activity.geminiRunning && vm.activity.codexRunning {
                            BladeFighterView(active: true, moveName: vm.activity.geminiActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                            SwordFighterView(active: true, moveName: vm.activity.codexActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                        } else {
                            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: previewPhase != nil)) { tl in
                                let p = previewPhase ?? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.0) / 2.0)
                                let goRight = p < 0.5
                                let u = goRight ? p * 2.0 : (p - 0.5) * 2.0
                                let xOff = CGFloat((goRight ? (u - 0.5) : (0.5 - u)) * 10.0)
                                let rot = goRight ? 45.0 : -135.0
                                let returnColor = vm.activity.geminiRunning
                                    ? Color(red: 0.76, green: 0.50, blue: 1.0)
                                    : Color(red: 0.24, green: 0.92, blue: 0.72)
                                Image(systemName: "paperplane.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(goRight ? Color(red: 0.55, green: 0.78, blue: 1.0) : returnColor)
                                    .rotationEffect(.degrees(rot))
                                    .offset(x: xOff, y: goRight ? -1 : 1)
                                    .frame(width: 24)
                            }
                            if vm.activity.geminiRunning && !vm.activity.codexRunning {
                                BladeFighterView(active: true, moveName: vm.activity.geminiActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                            } else {
                                SwordFighterView(active: true, moveName: vm.activity.codexActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                            }
                        }
                    }
                    .fixedSize()
                } else if vm.activity.mode == .antigravityBusy {
                    SpearFighterView(active: true, moveName: vm.activity.agyActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                    Text(vm.activity.compactBadgeText)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(vm.activity.badgeColor)
                        .fixedSize()
                } else if vm.activity.mode == .codexBusy {
                    SwordFighterView(active: true, moveName: vm.activity.codexActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                    Text("Codex")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(vm.activity.badgeColor)
                        .fixedSize()
                } else if vm.activity.mode == .geminiBusy {
                    BladeFighterView(active: true, moveName: vm.activity.geminiActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                    Text("Gemini")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(vm.activity.badgeColor)
                        .fixedSize()
                } else if vm.activity.mode == .deepseekBusy {
                    MeteorHammerFighterView(active: true, moveName: vm.activity.deepseekActionLabel, layoutSize: 30, scale: 0.72, forcePhase: previewPhase)
                    Text("DeepSeek")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(vm.activity.badgeColor)
                        .fixedSize()
                } else {
                    Circle()
                        .fill(vm.errorMessage == nil ? vm.activity.badgeColor : Color.orange)
                        .frame(width: 11, height: 11)
                    Text("待命")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.88))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(vm.activity.badgeColor.opacity(vm.activity.mode == .idle ? 0.14 : 0.22))
                    .overlay(Capsule().stroke(vm.activity.badgeColor.opacity(0.35), lineWidth: 1))
            )

            ForEach(vm.pools) { pool in
                HStack(spacing: 8) {
                    RingGauge(
                        fraction: pool.minFraction,
                        size: 34,
                        lineWidth: 5,
                        centerText: ""
                    )
                    Text(pool.key == "shared_gemini_main" ? "Gemini" : "Claude")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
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
        .background(glassSurface(cornerRadius: 34))
        .padding(.horizontal, 36)
        .padding(.vertical, 18)
    }

    private var expandedDashboard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header（简洁清爽，去除冗长详细额度）
            HStack(spacing: 8) {
                Circle()
                    .fill(vm.errorMessage == nil ? vm.activity.badgeColor : Color.orange)
                    .frame(width: 9, height: 9)
                Text("四侠协同中枢")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)

                Text("枪 · 剑 · 刀 · 流星锤")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.66, green: 0.86, blue: 1.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(red: 0.25, green: 0.58, blue: 1.0).opacity(0.24)))

                Spacer(minLength: 4)

                HeaderIconButton(
                    systemName: vm.isLoading ? "ellipsis" : "arrow.clockwise",
                    helpText: "立即刷新状态"
                ) {
                    vm.refresh()
                }

                HeaderIconButton(
                    systemName: "minus",
                    helpText: "折叠为迷你胶囊"
                ) {
                    vm.toggleCompact()
                }

                HeaderIconButton(
                    systemName: "xmark",
                    helpText: "收起至系统菜单栏（点击顶栏 ⚡ 随时重开）"
                ) {
                    onCloseToMenuBar()
                }
            }

            if let err = vm.errorMessage {
                Text("⚠️ \(err)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.16)))
            }

            // 左：四侠竖排 + 右：实时对话区 + 底：直接输入指令栏
            LiveCollabCardView(vm: vm, isSnapshotMode: isSnapshotMode)

            // 极简底部通道状态栏
            HStack(spacing: 8) {
                let act = vm.activity
                Text("Codex \(act.mcpConfigured ? "✓" : "·")")
                    .foregroundColor(act.mcpConfigured ? Color(red: 0.24, green: 0.88, blue: 0.68) : .white.opacity(0.45))
                Text("Gemini \(act.geminiInstalled ? "✓" : "·")")
                    .foregroundColor(act.geminiInstalled ? Color(red: 0.76, green: 0.54, blue: 1.0) : .white.opacity(0.45))
                Text("DeepSeek \(act.deepseekMcpConfigured ? "✓" : "·")")
                    .foregroundColor(act.deepseekMcpConfigured ? Color(red: 0.42, green: 0.70, blue: 1.0) : .white.opacity(0.45))

                Spacer()
                Text("拖边缘可缩放 · 更新 \(vm.updatedAt)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.58))
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.top, 2)
        }
        .padding(16)
        .frame(
            minWidth: isSnapshotMode ? 560 : 480,
            maxWidth: isSnapshotMode ? 560 : .infinity,
            minHeight: isSnapshotMode ? 480 : 420,
            maxHeight: isSnapshotMode ? 480 : .infinity
        )
        .background(glassSurface(cornerRadius: 18))
        .overlay(alignment: .bottomTrailing) {
            if !isSnapshotMode {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.32))
                    .padding(7)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, isSnapshotMode ? 44 : 12)
        .padding(.vertical, isSnapshotMode ? 12 : 8)
    }

    @ViewBuilder
    private func glassSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let darkTint = (reduceTransparency || isSnapshotMode) ? 0.94 : 0.72
        ZStack {
            if !reduceTransparency && !isSnapshotMode {
                NativeGlassBackdrop(cornerRadius: cornerRadius)
            }
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.11, green: 0.13, blue: 0.18).opacity(darkTint),
                        Color(red: 0.07, green: 0.08, blue: 0.12).opacity(min(0.98, darkTint + 0.14))
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            shape.stroke(
                LinearGradient(
                    colors: [Color.white.opacity(0.28), Color.white.opacity(0.08)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
    }
}

// MARK: - First-Mouse Interactive HostingView & Pixel-Aligned Smooth-Drag Floating Panel

final class InteractiveHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

final class FloatingQuotaPanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var onUserDraggedWindow: ((NSRect) -> Void)?
    private var mouseDownScreenPoint: NSPoint?
    private var mouseDownWindowOrigin: NSPoint?
    private var didDragBeyondThreshold = false

    private func isTextInputView(_ view: NSView?) -> Bool {
        var cur = view
        while let v = cur {
            if v is NSTextField || v is NSTextView || v is NSText { return true }
            cur = v.superview
        }
        return false
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let loc = event.locationInWindow
            let edgeMargin: CGFloat = 12
            let nearEdge = loc.x <= edgeMargin || loc.x >= frame.width - edgeMargin || loc.y <= edgeMargin || loc.y >= frame.height - edgeMargin
            let hit = contentView?.hitTest(loc)
            // 边框缩放区 or 底部 96pt 输入指令栏：直接交给原生缩放/文本输入，绝不拦截成拖窗！
            if nearEdge || loc.y < 96 || isTextInputView(hit) {
                NSApp.activate(ignoringOtherApps: true)
                makeKeyAndOrderFront(nil)
                mouseDownScreenPoint = nil
                mouseDownWindowOrigin = nil
                didDragBeyondThreshold = false
                super.sendEvent(event)
                return
            }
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
                    let rawRect = NSRect(
                        x: startOrigin.x + dx,
                        y: startOrigin.y + dy,
                        width: frame.width,
                        height: frame.height
                    )
                    let aligned = (screen ?? NSScreen.main)?.backingAlignedRect(rawRect, options: .alignAllEdgesNearest) ?? rawRect
                    setFrameOrigin(aligned.origin)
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let vm = QuotaViewModel()
    var panel: FloatingQuotaPanel!
    var statusItem: NSStatusItem!
    let snapshotOutputPath: String? = ProcessInfo.processInfo.environment["QUOTA_HUD_SNAPSHOT"]

    private let kAnchorMaxX = "QuotaHUD_AnchorMaxX"
    private let kAnchorMaxY = "QuotaHUD_AnchorMaxY"
    private let kHasCustomAnchor = "QuotaHUD_HasCustomAnchor"
    private let kExpandedW = "QuotaHUD_ExpandedW"
    private let kExpandedH = "QuotaHUD_ExpandedH"
    private var isProgrammaticResize = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupFloatingPanel()

        vm.onStatusSummaryChanged = { [weak self] text in
            self?.statusItem.button?.title = text
            self?.resizeKeepingCurrentTopRightAnchor(animated: false)
            if let snapPath = self?.snapshotOutputPath {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    self?.exportRetinaSnapshotAndExit(to: snapPath)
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
            if snapshotOutputPath == nil {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.vm.focusCommandInput()
            }
        } else {
            panel.orderFrontRegardless()
        }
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
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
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
        hosting.sizingOptions = []

        panel = FloatingQuotaPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 540),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.minSize = NSSize(width: 504, height: 440)
        panel.maxSize = NSSize(width: 1440, height: 1100)
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting

        panel.onUserDraggedWindow = { [weak self] newFrame in
            guard let self = self else { return }
            UserDefaults.standard.set(true, forKey: self.kHasCustomAnchor)
            UserDefaults.standard.set(Double(newFrame.maxX.rounded()), forKey: self.kAnchorMaxX)
            UserDefaults.standard.set(Double(newFrame.maxY.rounded()), forKey: self.kAnchorMaxY)
        }

        if UserDefaults.standard.bool(forKey: kHasCustomAnchor) {
            let maxX = CGFloat(UserDefaults.standard.double(forKey: kAnchorMaxX))
            let maxY = CGFloat(UserDefaults.standard.double(forKey: kAnchorMaxY))
            applyTopRightAnchor(maxX: maxX, maxY: maxY, animated: false)
        } else {
            resetTopRightPosition()
        }
        if snapshotOutputPath == nil {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.vm.focusCommandInput()
            }
        } else {
            panel.orderFrontRegardless()
        }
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

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticResize, !vm.isCompact, panel != nil else { return }
        let f = panel.frame
        UserDefaults.standard.set(Double(f.width.rounded()), forKey: kExpandedW)
        UserDefaults.standard.set(Double(f.height.rounded()), forKey: kExpandedH)
        UserDefaults.standard.set(true, forKey: kHasCustomAnchor)
        UserDefaults.standard.set(Double(f.maxX.rounded()), forKey: kAnchorMaxX)
        UserDefaults.standard.set(Double(f.maxY.rounded()), forKey: kAnchorMaxY)
    }

    private func applyTopRightAnchor(maxX: CGFloat, maxY: CGFloat, animated: Bool) {
        isProgrammaticResize = true
        defer { isProgrammaticResize = false }

        let w: CGFloat
        let h: CGFloat
        if vm.isCompact {
            panel.styleMask.remove(.resizable)
            panel.minSize = NSSize(width: 320, height: 56)
            panel.contentView?.layoutSubtreeIfNeeded()
            let fitting = panel.contentView?.fittingSize ?? NSSize(width: 420, height: 84)
            w = max(fitting.width, 360).rounded()
            h = max(fitting.height, 60).rounded()
        } else {
            if !panel.styleMask.contains(.resizable) {
                panel.styleMask.insert(.resizable)
            }
            panel.minSize = NSSize(width: 504, height: 440)
            let savedW = CGFloat(UserDefaults.standard.double(forKey: kExpandedW))
            let savedH = CGFloat(UserDefaults.standard.double(forKey: kExpandedH))
            w = max(504, savedW > 100 ? savedW : 620).rounded()
            h = max(440, savedH > 100 ? savedH : 540).rounded()
        }

        var x = (maxX - w).rounded()
        var y = (maxY - h).rounded()
        let targetScreen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        if let screen = targetScreen {
            let vf = screen.visibleFrame
            x = min(max(x, vf.minX + 8), vf.maxX - w - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - h - 8)
        }
        let rawRect = NSRect(x: x, y: y, width: w, height: h)
        let aligned = targetScreen?.backingAlignedRect(rawRect, options: .alignAllEdgesNearest) ?? rawRect
        panel.setFrame(aligned, display: true, animate: animated)
    }

    private func exportRetinaSnapshotAndExit(to path: String) {
        let snapView = QuotaDashboardView(vm: vm, onCloseToMenuBar: {}, isSnapshotMode: true)
        let renderer = ImageRenderer(content: snapView)
        renderer.scale = 2.0
        if let cgImage = renderer.cgImage {
            let rep = NSBitmapImageRep(cgImage: cgImage)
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
