import Foundation
import UIKit
import CellUse

/// 第三方模型的连接配置（OpenAI 兼容的 /chat/completions 接口）。
struct CustomAPIConfiguration: Codable, Equatable, Sendable {
    var baseURL: String = "https://openrouter.ai/api/v1"
    var apiKey: String = ""
    var model: String = ""
    var maxSteps: Int = 16

    static let storageKey = "skydive.customapi.configuration.v1"

    static func load(from defaults: UserDefaults = .standard) -> CustomAPIConfiguration {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(CustomAPIConfiguration.self, from: data) else {
            return CustomAPIConfiguration()
        }
        return value
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// 最终请求的地址。用户可以直接填 `.../v1`，也可以填完整 `.../chat/completions`。
    var endpointURL: URL? {
        let base = trimmedBaseURL
        guard !base.isEmpty else { return nil }
        let full = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        return url
    }

    var isValid: Bool {
        endpointURL != nil
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 走第三方视觉模型的代理：每一步截屏 → 发给 /chat/completions → 解析 JSON 动作。
actor CustomAPIAgent: PhoneAgent {
    let configuration: CustomAPIConfiguration
    let goal: String
    let update: @Sendable (String) async -> Void
    private var history: [String] = []

    init(configuration: CustomAPIConfiguration, goal: String,
         update: @escaping @Sendable (String) async -> Void) {
        self.configuration = configuration
        self.goal = goal
        self.update = update
    }

    struct Reply: Decodable {
        var summary: String?
        var thought: String?
        var action: String
        var x: Double?
        var y: Double?
        var fromX: Double?
        var fromY: Double?
        var toX: Double?
        var toY: Double?
        var text: String?
        var message: String?

        func validated() throws -> PhoneAction {
            switch action.lowercased() {
            case "tap", "click":
                guard let x, let y, (0..<1).contains(x), (0..<1).contains(y) else { throw Failure.invalid }
                return .tap(x: x, y: y)
            case "type", "type_text", "input":
                guard let text, (1...32).contains(text.utf8.count),
                      text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 && $0.value <= 0x7E }) else { throw Failure.invalid }
                return .typeText(text)
            case "swipe":
                guard let fromX, let fromY, let toX, let toY,
                      (0...1).contains(fromX), (0...1).contains(fromY),
                      (0...1).contains(toX), (0...1).contains(toY) else { throw Failure.invalid }
                return .swipe(fromX: fromX, fromY: fromY, toX: toX, toY: toY, duration: 0.35)
            case "scroll_down", "scroll":
                return .swipe(fromX: 0.5, fromY: 0.72, toX: 0.5, toY: 0.3, duration: 0.3)
            case "scroll_up":
                return .swipe(fromX: 0.5, fromY: 0.3, toX: 0.5, toY: 0.72, duration: 0.3)
            case "wait":
                return .wait(seconds: 1.5)
            case "finish", "done", "stop":
                return .finish
            default:
                throw Failure.invalid
            }
        }
    }

    enum Failure: Error {
        case invalid
        case http(Int, String)
        case transport
    }

    private static let instructions = """
    你是一个操作 iPhone 的视觉代理。你会看到当前手机屏幕的截图，并需要一步一步完成用户的目标。

    每一步只输出一个 JSON 对象，不要输出任何其他文字，格式如下：
    {"summary":"上一动作的结果（中文，简短）","thought":"你的判断（中文，一句话）","action":"tap","x":0.5,"y":0.5}

    可用动作（坐标都是 0~1 的相对比例，左上角是 (0,0)，右下角是 (1,1)）：
    - {"action":"tap","x":0.5,"y":0.5}                     点击屏幕上的某个位置
    - {"action":"type","text":"hello"}                       在当前输入框里输入文字（仅支持 ASCII 可打印字符、最长 32 个，先点击输入框；中文请先在备忘录里准备好再粘贴）
    - {"action":"swipe","fromX":0.5,"fromY":0.75,"toX":0.5,"toY":0.25}   平滑滑动（滚动列表时用短一点的滑动）
    - {"action":"scroll_down"} / {"action":"scroll_up"}      向下 / 向上滚动一屏
    - {"action":"finish","message":"已完成，结果是……"}       目标已经完成，或无法继续时结束（message 用中文说明）

    规则：
    - 点击目标要落在可见控件的中心，避免点到边角。坐标比例基于整张截图。
    - 每次只做一个动作，做完后会给你新的截图。不要假设结果，看清再动。
    - 如果页面在加载中，不要重复点击，先 {"action":"wait"} 等下一步再看。
    - 遇到密码、支付、删除等敏感操作一律 {"action":"finish"} 并说明。
    - 结束前确认屏幕确实显示了目标结果。
    """

    private func prompt(for observation: PhoneObservation) -> String {
        var lines: [String] = []
        lines.append("用户目标：\(goal)")
        lines.append("当前是第 \(observation.acceptedInputCount + 1) 步，最多 \(max(1, configuration.maxSteps)) 步。")
        lines.append("截图尺寸：\(observation.frame.width)×\(observation.frame.height) 像素。")
        if !history.isEmpty {
            lines.append("之前的步骤：")
            for item in history.suffix(6) { lines.append("- " + item) }
        }
        return lines.joined(separator: "\n")
    }

    private func screenshotDataURI(_ png: Data) -> String? {
        guard let image = UIImage(data: png) else { return nil }
        let maxEdge: CGFloat = 1100
        let longest = max(image.size.width, image.size.height)
        var output = image
        if longest > maxEdge {
            let scale = maxEdge / longest
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            output = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        guard let jpeg = output.jpegData(compressionQuality: 0.72) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }

    func nextAction(for observation: PhoneObservation) async throws -> PhoneDecision {
        if observation.acceptedInputCount >= max(1, configuration.maxSteps) {
            await update("已达到最大步数，已停止。")
            return PhoneDecision(observation: observation, action: .finish)
        }
        guard let url = configuration.endpointURL else { throw Failure.invalid }
        guard let imageURI = screenshotDataURI(observation.screenshotPNG) else { throw Failure.invalid }

        let system: [String: Any] = ["role": "system", "content": Self.instructions]
        let user: [String: Any] = [
            "role": "user",
            "content": [
                ["type": "text", "text": prompt(for: observation)],
                ["type": "image_url", "image_url": ["url": imageURI]]
            ]
        ]
        var data = Data()
        var http: HTTPURLResponse?
        for responseFormat in [true, false] {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 90
            request.setValue("Bearer " + configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                             forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Skydive/1.0", forHTTPHeaderField: "User-Agent")
            if url.host?.contains("openrouter.ai") == true {
                request.setValue("https://github.com/stitchcc626/skydive-zh", forHTTPHeaderField: "HTTP-Referer")
                request.setValue("Skydive", forHTTPHeaderField: "X-Title")
            }
            var payload: [String: Any] = [
                "model": configuration.model.trimmingCharacters(in: .whitespacesAndNewlines),
                "messages": [system, user],
                "temperature": 0,
                "stream": false
            ]
            if responseFormat { payload["response_format"] = ["type": "json_object"] }
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            let (responseData, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard let responseHTTP = response as? HTTPURLResponse else { throw Failure.transport }
            data = responseData
            http = responseHTTP
            if responseHTTP.statusCode == 400 || responseHTTP.statusCode == 422, responseFormat {
                // 有些提供方不支持 response_format，去掉再试一次。
                continue
            }
            break
        }
        do {
            guard let http else { throw Failure.transport }
            guard http.statusCode == 200 else {
                let reason = Self.errorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                throw Failure.http(http.statusCode, reason)
            }
            guard let content = Self.messageContent(from: data),
                  let json = Self.extractJSONObject(from: content) else {
                await update("模型返回的不是 JSON，无法解析。")
                throw Failure.invalid
            }
            let reply = try JSONDecoder().decode(Reply.self, from: Data(json.utf8))
            let decision = try reply.validated()
            let note = [reply.summary ?? "", reply.thought ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            let detail = note.isEmpty ? decision.kind : note
            history.append(detail)
            if case .finish = decision {
                await update(reply.message?.isEmpty == false ? "已完成：\(reply.message!) · \(note)" : "模型已结束。")
            } else {
                await update("步骤 \(observation.acceptedInputCount + 1)：\(detail)")
            }
            return PhoneDecision(observation: observation, action: decision)
        } catch let failure as Failure {
            switch failure {
            case .http(let code, let reason):
                await update("API 错误 \(code)：\(reason)")
            case .invalid:
                await update("API 返回格式无法识别。")
            case .transport:
                await update("网络连接失败，请检查 Base URL 和网络。")
            }
            throw failure
        }
    }

    private static func messageContent(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return text }
        if let parts = message["content"] as? [[String: Any]] {
            let texts = parts.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
        return nil
    }

    private static func extractJSONObject(from content: String) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.firstIndex(of: "{"), let last = trimmed.lastIndex(of: "}"), first < last {
            let candidate = String(trimmed[first...last])
            if (try? JSONSerialization.jsonObject(with: Data(candidate.utf8))) != nil { return candidate }
        }
        return nil
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(200), encoding: .utf8)
        }
        if let error = root["error"] as? [String: Any] {
            if let message = error["message"] as? String { return message }
        }
        if let message = root["error"] as? String { return message }
        if let message = root["message"] as? String { return message }
        return String(data: data.prefix(200), encoding: .utf8)
    }
}
