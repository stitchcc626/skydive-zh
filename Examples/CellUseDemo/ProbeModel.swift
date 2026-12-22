import CellUseTunnel
import DeviceHubClient
import DeviceHubCore
import DeviceHubDiagnostics
import DeviceHubLive
import DeviceHubMedia
import DeviceHubPersistence
import DeviceHubTransport
import Foundation
import Observation
import PhoneProbeCore
import CellUse
import UIKit
import UserNotifications
import Vision

@MainActor @Observable
final class ProbeModel {
    @ObservationIgnored let localConnection = CellUseTunnelController(
        providerBundleIdentifier: (Bundle.main.bundleIdentifier ?? "com.example.skydive") + ".tunnel")
    private(set) var advertising = false
    private(set) var pairedNow = false
    private(set) var justPairedDevice: DeviceSummary?
    var phoneReady: Bool {
        canArmControlDemo && latestFrame?.metadata.orientation == .portrait && latestFrame != nil
    }
    private(set) var evidence = ProbeEvidence()
    private(set) var devices: [DeviceSummary] = []
    private(set) var message = "正在准备原生运行时…"
    private(set) var pairingCode: String?
    private(set) var challenge = ProbeModel.newChallenge()
    private(set) var pairing = false
    private(set) var connecting = false
    private(set) var closing = false
    private(set) var testing = false
    private(set) var inputReady = false
    private(set) var initialized = false
    private(set) var backgrounded = false
    @ObservationIgnored private(set) var previousFrameTime = Date.distantPast
    @ObservationIgnored var liveFrameSignal: AsyncStream<Void>.Continuation?
    private(set) var latestFrame: RemoteDisplayFrame?
    private(set) var receivedFrameCount = 0
    private(set) var lastSelfTapBlocker: String?
    private(set) var targetVisibleAtLastAttempt: Bool?
    private(set) var targetGeometryStatus: ProbeTargetGeometry.Status?
    private(set) var lastFailure: DeviceHubError?
    private(set) var notificationsAvailable = false
    private(set) var discoveryActive = false
    private(set) var discoveryMessage = "发现尚未开始。"
    private(set) var discoveryStarts = 0
    private(set) var discoverySnapshots = 0
    private(set) var discoveryEndReason: AvailabilityObserver<[DeviceSummary]>.EndReason?
    private(set) var transportEvents: [TransportEvent] = []
    private(set) var mediaFailures: [MediaFailureProbe.Event] = []
    private(set) var decoderConfigurations: [MediaFailureProbe.DecoderConfiguration] = []
    private(set) var backgroundSample: RemoteDisplayFrame?
    private(set) var backgroundFrameTimings: [Double] = []
    private(set) var backgroundSampleDelay: Double?
    private(set) var lifecycleEvents: [LifecycleEvent] = []
    let continuedWork = ContinuedWork.shared
    private(set) var extendedRun = false
    private(set) var calculator = CalculatorEvidence()
    struct CalculatorEvidence: Encodable {
        var status = "notArmed"
        var matchingZeroFrames = 0
        var commandSubmitted = false
        var resultVerified = false
        var commandDelay: Double?
        var verificationDelay: Double?
        var recognition: CalculatorOCR.Diagnostics?
        var recognitionDurationSeconds: Double?
        var staleRecognitionFrames = 0
        var recognitionErrorStage: String?
        var recognitionErrorCode: Int?
    }
    private(set) var selectedTap = SelectedTapEvidence()
    private(set) var selectedReference: RemoteDisplayFrame?
    private(set) var selectedPoint: CGPoint?
    private(set) var selectedResult: RemoteDisplayFrame?
    @ObservationIgnored private var selectedSignature: ScreenMatch.Signature?
    @ObservationIgnored private var selectedGate = SelectedTapGate()
    @ObservationIgnored private var selectedAcceptedAt: Date?
    @ObservationIgnored private var selectedBackgroundEntry: Double?
    struct SelectedTapEvidence: Encodable {
        var status = "captureCalculatorFirst"
        var targetSelected = false
        var armed = false
        var matchingFrames = 0
        var comparison: ScreenMatch.Comparison?
        var commandAttempted = false
        var commandAccepted = false
        var minimumBackgroundSeconds: Double?
        var commandBackgroundSeconds: Double?
        var afterImageBackgroundSeconds: Double?
        var afterImageReceived = false
        var afterImageChanged = false
        var userConfirmedZeroToSeven = false
        let verificationMethod = "userSelectedTargetAndVisualComparison"
    }
    struct SequenceActionEvidence: Encodable {
        let step: Int
        var freshFramesBeforeCommand = 0
        var commandAttempted = false
        var commandAccepted = false
        var commandBackgroundSeconds: Double?
        var acceptedBackgroundSeconds: Double?
        var afterImageBackgroundSeconds: Double?
    }
    struct SequenceEvidence: Encodable {
        var status = "notArmed"
        var consecutiveFreshFrames = 0
        var intermediateImageReceived = false
        var finalImageReceived = false
        var userConfirmedZeroSevenSeventySeven = false
        var stopReason: String?
        var actions = [SequenceActionEvidence(step: 1), SequenceActionEvidence(step: 2)]
        let minimumBackgroundSeconds = 3
        let mode = "transportOnly"
        let verificationMethod = "orderedAcknowledgedTapsWithFreshFramesAndUserConfirmed77"
    }
    private(set) var sequence = SequenceEvidence()
    private(set) var sequenceIntermediate: RemoteDisplayFrame?
    private(set) var sequenceResult: RemoteDisplayFrame?
    @ObservationIgnored private var sequenceGate = SelectedSequenceGate(mode: .transportOnly)
    @ObservationIgnored private var sequenceAcceptedAt: Date?
    @ObservationIgnored private var sequenceBackgroundEntry: Double?

    private(set) var agentRun: OnDeviceAgentRun?
    var canArmAgentDemo: Bool { agentRun == nil && canArmSelectedTap }
    var agentHint: String {
        if let agentRun {
            if agentRun.demo != "calculator" {
                return agentRun.active ? (agentRun.demo == "swipe" ? "已就绪。请在竖屏下打开“设置”主列表，20 秒内不要触碰。" : "已就绪。请打开空白的备忘录草稿，光标激活并使用英文（美国）键盘，保持 20 秒不动。") : "请查看下方控制结果，重新连接可测试另一项。"
            }
            return agentRun.active ? (extendedRun ? "已就绪。现在打开计算器（显示 0）并保持 110 秒不动，首个决策将在 60 秒后开始。" : "已就绪。请在计算器上显示 0，25 秒内不要触碰。") : "请查看下方运行结果，重新连接可再运行一次。"
        }
        if selectedPoint == nil { return "先截取显示 0 的计算器画面，并选中数字 7 键。" }
        if extendedRun && (!continuedWork.running || ProcessInfo.processInfo.systemUptime - runStartedAt > 25) {
            return "请开始一次新的“扩展运行”，并在 25 秒内就绪。"
        }
        if !hasSession || evidence.ended { return "已保存目标。请重新连接，然后让代理演示就绪。" }
        if !inputReady { return "正在等待输入通道就绪。" }
        return "代理演示已就绪：点击、等待、点击、结束。就绪后请在计算器上显示 0。"
    }
    func armAgentDemo() {
        guard canArmAgentDemo, let session, let point = selectedPoint else { message = agentHint; return }
        if extendedRun && !continuedWork.requireAgentRun() { message = "扩展任务已停止运行，请重新开始一次运行。"; return }
        let agent = ScriptedPhoneAgent(actions: [.tap(x: point.x, y: point.y), .wait(seconds: 1),
                                                .tap(x: point.x, y: point.y), .finish])
        armRuntime(session: session, agent: agent, provider: "ScriptedPhoneAgent.tapWaitTapFinish", demo: "calculator")
    }
    var canArmControlDemo: Bool {
        !extendedRun && agentRun == nil && hasSession && inputReady && !backgrounded && !evidence.ended &&
        !selectedGate.attempted && !selectedGate.armed && sequenceGate.stage == .idle
    }
    var glideStatus = ""
    var agentRunning: Bool { agentRun != nil }
    var customGoal = ""
    func armGlide(goal: String, key: String?) {
        guard canArmControlDemo, let session else { return }
        let agent: any PhoneAgent
        if let key {
            agent = GlideAgent(key: key, goal: goal) { [weak self] message in
                await self?.setGlideStatus(message)
            }
        } else if let name = LabelAgent.label(goal) {
            agent = LabelAgent(target: name)
        } else if let action = GlideCommand.local(goal) {
            agent = ScriptedPhoneAgent(actions: [action, .finish])
        } else { return }
        armRuntime(session: session, agent: agent, provider: key == nil ? "Local" : "OpenAI", demo: "Glide")
        message = "现在请切换到目标 App；回到 Skydive 即可取消。"
        glideStatus = ""
    }
    private func setGlideStatus(_ text: String) { glideStatus = text }
    func armCustomGlide(goal: String, configuration: CustomAPIConfiguration) {
        guard canArmControlDemo, let session else { return }
        let agent = CustomAPIAgent(configuration: configuration, goal: goal) { [weak self] message in
            await self?.setGlideStatus(message)
        }
        armRuntime(session: session, agent: agent, provider: "CustomAPI", demo: "CustomAPI")
        message = "已开始，请切换到目标 App。回到 Skydive 可取消。"
        glideStatus = ""
    }
    func armControlDemo(_ demo: String) {
        guard canArmControlDemo, let session, ["swipe", "text"].contains(demo) else { return }
        let action: PhoneAction = demo == "swipe"
            ? .swipe(fromX: 0.5, fromY: 0.75, toX: 0.5, toY: 0.3, duration: 0.6)
            : .typeText("手机测试工具 20")
        armRuntime(session: session, agent: ScriptedPhoneAgent(actions: [action, .finish]),
                   provider: "ScriptedPhoneAgent." + demo, demo: demo)
    }
    private func armRuntime(session: DeviceSession, agent: any PhoneAgent, provider: String, demo: String) {
        let generation = evidence.generation
        agentRun = OnDeviceAgentRun(runID: generation, session: session, agent: agent, providerName: provider, extended: extendedRun, demo: demo) { [weak self] in
            Task { @MainActor in
                guard let self, self.evidence.generation == generation else { return }
                if self.extendedRun, self.continuedWork.running, let result = self.agentRun?.report.runner {
                    let completed = result.status == .completed
                    self.continuedWork.updateAgentProgress(resolvedDecisions: result.observations.filter { $0.resolvedSeconds != nil }.count, completed: completed)
                    if completed && !self.continuedWork.agentWorkComplete {
                        self.message = "代理动作已完成，正在补齐剩余截图证据。"
                        return
                    }
                    self.continuedWork.finish(success: completed)
                }
                await self.closeSession(generation: generation)
                self.message = "代理运行已结束，请查看结果和报告。"
            }
        }
        message = agentHint
    }

    var canArmSequence: Bool { !extendedRun && canArmSelectedTap }
    var sequenceHint: String {
        if selectedPoint == nil { return "截取显示 0 的计算器画面，然后在其图像中选中 7 的中心。" }
        if sequenceGate.active { return "已就绪。请在计算器上显示 0，15 秒内不要触碰。" }
        if sequenceGate.stage == .complete { return "请查看两张结果图像，确认是否依次看到 0、7、77。" }
        if sequenceGate.stage == .stopped { return "序列已停止：\(sequenceGate.stopReason ?? "未知")。请重新连接后再试。" }
        if extendedRun { return "此快速测试使用普通“连接”。请先停止、重试发现，再连接。" }
        if !hasSession || evidence.ended { return "已保存目标。请用普通“连接”重连，然后准备两次点击。" }
        if !inputReady { return "正在等待输入通道就绪。" }
        return "将执行两次点击，然后打开计算器（显示 0）保持 15 秒。两次点击之间会截图，截图内容不会阻止下一步动作。"
    }

    var selectedTapHint: String {
        if sequenceGate.active || sequenceGate.attemptedActions > 0 { return "本次运行由两步测试占用输入，请在下方查看结果。" }
        if selectedSignature == nil { return "先截取显示 0 的计算器画面，再用下方“在此图中选择 7”。" }
        if selectedGate.attempted { return "本次运行已尝试过一次点击，请查看点击后的图像或重新开始。" }
        if selectedGate.armed { return extendedRun ? "已就绪。请在计算器上显示 0，90 秒内不要触碰。" : "已就绪。请在计算器上显示 0，保持 15 秒。" }
        if !hasSession || evidence.ended { return "已保存目标，请开始“扩展运行”以进行 60 秒测试。" }
        if extendedRun && ProcessInfo.processInfo.systemUptime - runStartedAt > 25 {
            return "已超过本次运行两分钟的就绪时限。请停止、重试发现，然后重新开始“扩展运行”。"
        }
        if !inputReady { return "正在等待输入通道就绪。" }
        return extendedRun ? "现在点就绪，再打开显示 0 的计算器，保持 90 秒。点击会等待至少连续 60 秒后台时间。" : "已保存目标。延迟测试请选上方“扩展运行”，短测试可在此就绪。"
    }
    var canArmSelectedTap: Bool {
        agentRun == nil && hasSession && inputReady && !evidence.ended && !backgrounded && selectedSignature != nil && !selectedGate.attempted && !selectedGate.armed && sequenceGate.stage == .idle &&
        (!extendedRun || (continuedWork.running && ProcessInfo.processInfo.systemUptime - runStartedAt <= 25))
    }

    var routeMode: ConnectionRoute.Mode = .localVPN
    var vpnPeer = "10.7.0.1"
    private(set) var routeSnapshot = RouteDiagnostics.Snapshot(mode: .localVPN)
    private(set) var routeMessage = "请启用 LocalDevVPN，并保持 Wi-Fi 开启以便发现设备。"
    private(set) var applyingRoute = false

    struct TransportEvent: Encodable {
        let sequence: UInt64
        let timestamp: Date
        let stage: DiagnosticStage
        let kind: DiagnosticEventKind
        let failureCode: DiagnosticFailureCode?
    }

    struct LifecycleEvent: Encodable {
        enum Kind: String, Encodable {
            case enteredBackground, enteredForeground, backgroundLeaseStarted
            case firstBackgroundFrame, sessionFailed, sessionEnded, backgroundLeaseExpired
        }
        let kind: Kind
        let elapsedSeconds: Double
        let backgrounded: Bool
        let receivedFrames: Int
        let backgroundSecondsRemaining: Double?
    }

    @ObservationIgnored private var client: DeviceHubClient?
    @ObservationIgnored private var diagnosticsRecorder: DiagnosticRecorder?
    @ObservationIgnored private var routeDiagnostics: RouteDiagnostics?
    @ObservationIgnored private let availability = AvailabilityObserver<[DeviceSummary]>()
    @ObservationIgnored private var discoveryStoppedByUser = false
    @ObservationIgnored private(set) var session: DeviceSession?
    @ObservationIgnored private var nativeGeneration: SessionGeneration?
    @ObservationIgnored private var runStartedAt = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var backgroundStartedAt: Double?
    @ObservationIgnored private var pairingTask: Task<Void, Never>?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var framesTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundLease: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var pendingTargetActivation = false
    @ObservationIgnored private var probeDeadline: Date?
    @ObservationIgnored private var calculatorSentAt: Date?
    @ObservationIgnored private var calculatorZeroLayout: CalculatorScreen?
    @ObservationIgnored private var calculatorArmed = false

    var hasSession: Bool { session != nil }
    var canStart: Bool { initialized && !pairing && !connecting && !closing && !hasSession && !applyingRoute && !continuedWork.pending }

    var canStartExtended: Bool {
        canStart || (initialized && hasSession && !extendedRun && !pairing && !connecting && !closing && !testing && !applyingRoute && !continuedWork.pending && selectedSignature != nil)
    }

    func startExtended(to device: DeviceSummary) {
        guard canStartExtended, !backgrounded else { return }
        if hasSession {
            let generation = evidence.generation
            closing = true
            Task {
                await closeSession(generation: generation)
                guard evidence.generation == generation, !discoveryStoppedByUser, !backgrounded else { return }
                startExtended(to: device)
            }
            return
        }
        continuedWork.submit(start: { [weak self] in
            guard let self, !self.backgrounded else {
                ContinuedWork.shared.finish(success: false)
                return
            }
            self.connect(to: device, extended: true)
        }, expire: { [weak self] in
            guard let self else { return }
            self.calculatorArmed = false
            self.calculator.status = "backgroundWorkExpired"
            self.agentRun?.cancel("backgroundWorkExpired", notify: false)
            Task { await self.stop() }
        })
    }

    func prepare() async {
        guard !initialized else { return }
        routeMode = .localVPN
        vpnPeer = TunnelConfiguration.standard.deviceAddress
        await configureClient()
    }

    private func configureClient() async {
        do {
            let route = try ConnectionRoute(mode: routeMode, peer: vpnPeer)
            let directory = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let diagnostics = try DeviceHubDiagnosticsRuntime.live(applicationSupportDirectory: directory)
            diagnosticsRecorder = diagnostics.recorder
            let routeRecorder = RouteDiagnostics(mode: route.mode)
            routeDiagnostics = routeRecorder
            // Use only the screenshot service. Starting the display stream
            // coincided with loss of microphone input across apps on iOS.
            let native = RoutedNativeClient.wrap(try NativeSessionClient.deviceHubLive(probeScreenshots: true),
                route: route, diagnostics: routeRecorder)
            let configuration = try DeviceHubTransportConfiguration(
                controllerDisplayName: "Skydive", controllerModel: "Mac17,7",
                remoteTargetPolicy: .authenticatedDevices)
            let persistence = PairingPersistenceClient.live(
                descriptor: .pairingVault(service: "\(Bundle.main.bundleIdentifier ?? "PhoneProbe").pairing"))
            client = DeviceHubClient.live(nativeSessions: native, configuration: configuration,
                diagnostics: diagnostics.recorder, pairingPersistence: persistence)
            devices = try await client!.pairedDevices()
            initialized = true
            message = "请保持 LocalDevVPN 开启，已保存的配对将通过所选路由验证。"
            await refreshRouteDiagnostics()
            startDiscovery()
        } catch {
            message = "无法准备连接，请检查设备 IP 和内置运行时。"
        }
    }

    func applyRoute() async {
        guard !pairing, !connecting, !closing, !hasSession, !applyingRoute else { return }
        guard (try? ConnectionRoute(mode: routeMode, peer: vpnPeer)) != nil else {
            routeMessage = "请输入 LocalDevVPN 里的私有 IPv4 设备 IP（可带 /32）。"
            return
        }
        applyingRoute = true
        defer { applyingRoute = false }
        await availability.stop()
        client = nil
        initialized = false
        discoveryStarts = 0
        discoverySnapshots = 0
        transportEvents = []
        newRun()
        UserDefaults.standard.set(routeMode.rawValue, forKey: "probe.routeMode")
        UserDefaults.standard.set(vpnPeer, forKey: "probe.vpnPeer")
        await configureClient()
    }

    func refreshRouteDiagnostics() async {
        guard let routeDiagnostics else { return }
        let snapshot = await routeDiagnostics.snapshot()
        // An older client may still finish a verification while a route changes.
        guard self.routeDiagnostics === routeDiagnostics else { return }
        routeSnapshot = snapshot
        if snapshot.verificationSuccesses > 0 {
            routeMessage = "此路由配对验证成功，点“连接”测试下一阶段。"
        } else if let event = snapshot.events.last, event.outcome == "failed" {
            routeMessage = "验证失败：\(event.code ?? "未知")（阶段：\(event.stage ?? "未知")）。"
        } else {
            switch snapshot.path {
            case .direct: routeMessage = "已选择直连 Wi-Fi 路由用于对比。"
            case .tunnel: routeMessage = "检测到 VPN 路由，正在等待配对验证…"
            case .localAddress: routeMessage = "这是接口地址，请用 LocalDevVPN 的“设备 IP”，不是“隧道 IP”。"
            case .otherInterface: routeMessage = "流量没有走 VPN，请启用 LocalDevVPN 并检查设备 IP。"
            case .unavailable: routeMessage = "正在等待发现，请保持 Wi-Fi 和 LocalDevVPN 开启。"
            }
        }
    }

    func startPairing() {
        guard canStart, let client else { return }
        startDiscovery()
        newRun()
        pairedNow = false
        justPairedDevice = nil
        advertising = false
        pairing = true
        evidence.stage(.pairing, generation: evidence.generation)
        message = "请打开本机“设置 → 隐私与安全性 → 开发者模式”，选择 Skydive。"
        let generation = evidence.generation
        pairingTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.evidence.generation == generation {
                    self.pairing = false
                    self.pairingCode = nil
                    self.endBackgroundLease()
                    self.clearPairingNotification()
                }
            }
            do {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                notificationsAvailable = settings.authorizationStatus == .authorized
                guard !Task.isCancelled else { return }
                for try await event in client.pair(PairingRequest()) {
                    guard !Task.isCancelled, evidence.generation == generation else { return }
                    switch event {
                    case .advertising:
                        advertising = true
                        message = "配对可被发现，请在本机设置的“开发者模式”中查看。"
                    case .waitingForCodeEntry(let code):
                        // First event displays the fresh code before leaving the app.
                        // The second is the same challenge when Settings connects.
                        let repeated = pairingCode == code.displayValue
                        pairingCode = code.displayValue
                        if repeated && backgrounded { await showPairingNotification(code.displayValue) }
                    case .saving:
                        pairingCode = nil
                        message = "正在将配对保存到本应用钥匙串…"
                        clearPairingNotification()
                    case .paired(let device):
                        pairedNow = true
                        justPairedDevice = device
                        // Keep current discovery results: pairedDevices() only
                        // returns saved records with unavailable reachability.
                        if !devices.contains(where: { $0.id == device.id }) {
                            devices.append(device)
                        }
                        message = "配对已保存，请返回此处连接这台 iPhone。"
                    }
                }
            } catch {
                if !Task.isCancelled, evidence.generation == generation { fail(error) }
            }
        }
    }

    /// Discovery is owned by the model, not the view task or report sheet.
    func startDiscovery() {
        guard initialized, let client, !availability.isRunning else { return }
        discoveryStoppedByUser = false
        discoveryActive = true
        discoveryStarts += 1
        discoveryEndReason = nil
        discoveryMessage = "正在搜索已配对设备…"
        availability.start(source: { client.availability() }, onValue: { [weak self] snapshot in
            guard let self else { return }
            self.devices = snapshot
            self.discoverySnapshots += 1
            self.discoveryMessage = snapshot.contains(where: { $0.reachability == .reachable })
                ? "已配对设备可达。" : "正在搜索已配对设备…"
        }, onEnd: { [weak self] reason in
            guard let self else { return }
            self.discoveryActive = false
            self.discoveryEndReason = reason
            self.devices = self.devices.map { device in
                var copy = device
                copy.reachability = .unavailable
                return copy
            }
            self.discoveryMessage = reason == .cancelled
                ? "已取消发现，点“重试发现”可重新开始。"
                : "发现已结束。点“查看报告”看传输详情，或“重试发现”。"
            Task { [weak self] in await self?.refreshDiagnostics() }
        })
    }

    func refreshDiagnostics() async {
        await refreshRouteDiagnostics()
        if let nativeGeneration {
            mediaFailures = MediaFailureProbe.shared.snapshot(generation: nativeGeneration)
            decoderConfigurations = MediaFailureProbe.shared.decoderConfigurations(generation: nativeGeneration)
        }
        guard let diagnosticsRecorder else { return }
        let snapshot = await diagnosticsRecorder.snapshot()
        // Export only typed event metadata, never recorder context, identifiers,
        // addresses, pairing material, or screen contents.
        transportEvents = snapshot.events.suffix(24).map {
            TransportEvent(sequence: $0.sequence, timestamp: $0.timestamp,
                stage: $0.stage, kind: $0.kind, failureCode: $0.fields.failureCode)
        }
    }

    func connect(to device: DeviceSummary, extended: Bool = false) {
        guard canStart, let client else { return }
        guard discoveryActive,
              devices.contains(where: { $0.id == device.id && $0.reachability == .reachable }) else {
            message = "正在等待设备被发现。配对已保存，但尚未找到可达连接。"
            return
        }
        newRun()
        extendedRun = extended
        calculator.status = "manualSelectionMode"
        calculatorArmed = false
        connecting = true
        let generation = evidence.generation
        evidence.stage(.locating, generation: generation)
        message = "正在连接所选配对设备…"
        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let opened = try await client.connect(device.id)
                guard !Task.isCancelled, evidence.generation == generation else {
                    await opened.disconnect()
                    return
                }
                session = opened
                nativeGeneration = SessionGeneration(rawValue: opened.id.rawValue)
                connecting = false
                evidence.connect(generation: generation)
                eventsTask = Task { [weak self] in
                    do {
                        for try await update in opened.events {
                            guard !Task.isCancelled, let self,
                                  self.evidence.generation == generation,
                                  update.generation.rawValue == opened.id.rawValue else { return }
                            self.handle(update.event, generation: generation)
                        }
                        if !Task.isCancelled, let self, self.evidence.generation == generation {
                            await self.closeSession(generation: generation)
                        }
                    } catch {
                        if !Task.isCancelled, let self, self.evidence.generation == generation {
                            self.fail(error)
                            await self.closeSession(generation: generation)
                        }
                    }
                }
                framesTask = Task { [weak self] in
                    for await frame in opened.frames {
                        guard !Task.isCancelled, let self,
                              self.evidence.generation == generation,
                              frame.metadata.generation.rawValue == opened.id.rawValue else { return }
                        self.previousFrameTime = self.latestFrame?.metadata.receivedAt ?? .distantPast
                        self.latestFrame = frame
                        self.liveFrameSignal?.yield(())
                        self.receivedFrameCount += 1
                        // Voice sessions consume the latest image directly. Skip
                        // development-only sample collection and target probes.
                        if self.liveFrameSignal != nil { continue }
                        if self.backgrounded, !self.evidence.ended,
                           let startedAt = self.backgroundStartedAt {
                            let delay = ProcessInfo.processInfo.systemUptime - startedAt
                            self.backgroundFrameTimings.append(delay)
                            self.backgroundFrameTimings = Array(self.backgroundFrameTimings.suffix(45))
                            // Keep one recent image from beyond the app-switch transition.
                            // It is memory-only and never included in the exported report.
                            if delay >= 2 {
                                self.backgroundSample = frame
                                self.backgroundSampleDelay = delay
                            }
                        }
                        if self.backgrounded && self.evidence.framesReceivedInBackground == 0 {
                            self.recordLifecycle(.firstBackgroundFrame)
                        }
                        self.evidence.image(generation: generation, whileBackgrounded: self.backgrounded)
                        if self.backgrounded { self.agentRun?.receive(frame, inputReady: self.inputReady) }
                        if self.extendedRun, let result = self.agentRun?.report.runner {
                            self.continuedWork.updateAgentProgress(resolvedDecisions: result.observations.filter { $0.resolvedSeconds != nil }.count, completed: result.status == .completed)
                        }
                        await self.checkSequence(frame, generation: generation)
                        guard !Task.isCancelled, self.evidence.generation == generation else { return }
                        await self.checkSelectedTap(frame, generation: generation)
                        guard !Task.isCancelled, self.evidence.generation == generation else { return }
                        if self.extendedRun && self.continuedWork.receivedImage(selectedInputFinished:
                            self.sequenceGate.stage == .complete ||
                            (self.selectedTap.commandAccepted && self.selectedTap.afterImageReceived &&
                            (self.selectedTap.commandBackgroundSeconds ?? 0) >= 60)) {
                            self.continuedWork.finish(success: true)
                            await self.closeSession(generation: generation)
                            self.message = "Extended job completed. Inspect any after-image and View report; completion still requires your confirmation of the Calculator result."
                            return
                        }
                    }
                }
            } catch {
                if !Task.isCancelled, evidence.generation == generation {
                    connecting = false
                    fail(error)
                    if extendedRun { continuedWork.finish(success: false) }
                }
            }
        }
    }

    func runSelfTap(target: ProbeTargetControl) {
        guard !testing else { return }
        lastSelfTapBlocker = nil
        let geometry = target.measure()
        targetGeometryStatus = geometry.status
        targetVisibleAtLastAttempt = geometry.status == .valid
        guard !backgrounded else {
            blockSelfTap("backgrounded", message: "请先返回 cell-use 再测试，未发送点击。")
            return
        }
        guard let session else {
            blockSelfTap("noSession", message: "请先连接这台 iPhone，未发送点击。")
            return
        }
        guard inputReady else {
            blockSelfTap("inputNotReady", message: "输入通道尚未就绪，未发送点击。")
            return
        }
        guard let frame = latestFrame else {
            blockSelfTap("noFrame", message: "尚未收到屏幕图像，未发送点击。")
            return
        }
        guard frame.metadata.orientation == .portrait else {
            blockSelfTap("notPortrait", message: "截取的屏幕不是竖屏，请竖持手机后重试。")
            return
        }
        guard let normalizedPoint = geometry.normalizedCenter else {
            switch geometry.status {
            case .unavailable, .invalidBounds:
                blockSelfTap("targetGeometryUnavailable", message: "无法测量目标的屏幕位置，未发送点击。")
            case .occluded:
                blockSelfTap("targetOccluded", message: "目标被其他视图遮挡或已隐藏，未发送点击。")
            case .clipped:
                blockSelfTap("targetOffscreen", message: "请滚动到顶部让“测试目标”完整可见，再使用其下方的“运行自点击”。")
            case .valid: break
            }
            return
        }
        guard ProbeChecks.isFresh(receivedAt: frame.metadata.receivedAt, now: Date()) else {
            blockSelfTap("staleFrame", message: "最新屏幕图像已过期，未发送点击。报告中有帧龄和帧数。")
            return
        }
        testing = true
        let generation = evidence.generation
        let expectedChallenge = challenge
        evidence.stage(.verifyingSelfScreen, generation: generation)
        message = "正在检查截取屏幕中的随机标记，请不要触碰测试目标。"
        probeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.evidence.generation == generation {
                    self.testing = false
                    self.pendingTargetActivation = false
                    self.probeDeadline = nil
                }
            }
            do {
                let matches = try await Self.recognizeChallenge(frame, expected: expectedChallenge)
                guard !Task.isCancelled, evidence.generation == generation else { return }
                guard matches else {
                    blockSelfTap("markerNotFound", message: "截取的图像中没有本次运行的标记，未发送点击。")
                    return
                }
                guard !backgrounded, inputReady else {
                    blockSelfTap("readinessChanged", message: "验证过程中 App 或输入通道不可用，未发送点击。")
                    return
                }
                guard ProbeChecks.isFresh(receivedAt: frame.metadata.receivedAt, now: Date()) else {
                    blockSelfTap("frameExpiredDuringOCR", message: "标记验证期间屏幕图像过期，未发送点击。")
                    return
                }
                let currentGeometry = target.measure()
                targetGeometryStatus = currentGeometry.status
                targetVisibleAtLastAttempt = currentGeometry.status == .valid
                guard currentGeometry == geometry else {
                    blockSelfTap("targetMovedDuringOCR", message: "验证期间目标移动或不可用，未发送点击。")
                    return
                }
                evidence.verifySelfScreen(generation: generation)
                guard evidence.submitInput(generation: generation) else { return }
                let point = TargetPixelPoint(
                    x: Double(normalizedPoint.x) * Double(frame.image.width),
                    y: Double(normalizedPoint.y) * Double(frame.image.height))
                pendingTargetActivation = true
                probeDeadline = Date().addingTimeInterval(3)
                try await session.command(.tap(point))
                guard !Task.isCancelled, evidence.generation == generation else { return }
                try await Task.sleep(for: .seconds(2))
                if !evidence.targetActivated {
                    message = "已提交输入，但目标未激活，本次不算通过。"
                }
            } catch {
                if !Task.isCancelled, evidence.generation == generation { fail(error) }
            }
        }
    }

    private func blockSelfTap(_ code: String, message: String) {
        lastSelfTapBlocker = code
        self.message = message
    }

    func testTargetActivated() {
        guard pendingTargetActivation, let deadline = probeDeadline, Date() <= deadline else {
            message = "已手动按下目标。请用“运行自点击”测试自动化连接。"
            return
        }
        pendingTargetActivation = false
        evidence.receiveTargetActivation(generation: evidence.generation)
        message = "Target activation observed after the submitted tap. Same-app probe passed; cross-app control is still untested."
    }

    func sceneChanged(isBackground: Bool, streamingAudio: Bool = false) {
        let returnedFromBackground = backgrounded && !isBackground
        if backgrounded != isBackground {
            backgrounded = isBackground
            backgroundStartedAt = isBackground ? ProcessInfo.processInfo.systemUptime : nil
            recordLifecycle(isBackground ? .enteredBackground : .enteredForeground)
        }
        backgrounded = isBackground
        if isBackground, hasSession || pairing || connecting {
            if let started = backgroundStartedAt { agentRun?.beginBackground(at: started) }
            evidence.stage(.background, generation: evidence.generation)
            if !streamingAudio && (!extendedRun || !continuedWork.running) { beginBackgroundLease() }
        } else if !isBackground {
            if returnedFromBackground { agentRun?.cancel("returnedToForeground") }
            if returnedFromBackground { stopSequence("returnedToForegroundBeforeCompletion") }
            if returnedFromBackground, selectedGate.armed { disarmSelectedTap(status: "returnedBeforeTap") }
            if calculator.commandSubmitted && !calculator.resultVerified { calculator.status = "returnedBeforeVerification" }
            endBackgroundLease()
            if !discoveryStoppedByUser { startDiscovery() }
        }
    }

    func stop() async {
        agentRun?.cancel("stoppedByUser", notify: false)
        stopSequence("stoppedByUser")
        disarmSelectedTap(status: "stopped")
        calculatorArmed = false
        continuedWork.finish(success: false)
        closing = true
        discoveryStoppedByUser = true
        await availability.stop()
        let generation = evidence.generation
        pairingTask?.cancel()
        connectTask?.cancel()
        probeTask?.cancel()
        eventsTask?.cancel()
        framesTask?.cancel()
        pairing = false
        connecting = false
        testing = false
        pendingTargetActivation = false
        pairingCode = nil
        clearPairingNotification()
        evidence.finish(generation: generation, cancelled: true)
        await closeSession(generation: generation)
        message = "已停止。保存的证据仅包含实际观察到的阶段。"
    }

    var report: String {
        struct Report: Encodable {
            let schema = 20
            let build = "20"
            let runtime = "device-hub-ios@1fcdfb0a6799b62f05625d0cbb359bec57256b94+probe-png-input-v2"
            let observationMode = "pngWithTapInput"
            let extendedRun: Bool
            let continuedWork: ContinuedWork.Snapshot
            let calculator: CalculatorEvidence
            let selectedTap: SelectedTapEvidence
            let sequence: SequenceEvidence
            let agentRun: OnDeviceAgentRun.Report?
            let backgroundObservationBeyond60Seconds: Bool
            let osVersion: String
            let evidence: ProbeEvidence
            let failure: DeviceHubError?
            let discoveryActive: Bool
            let discoveryStarts: Int
            let discoverySnapshots: Int
            let discoveryEndReason: AvailabilityObserver<[DeviceSummary]>.EndReason?
            let backgrounded: Bool
            let initialized: Bool
            let transportEvents: [TransportEvent]
            let mediaFailures: [MediaFailureProbe.Event]
            let backgroundFrameTimings: [Double]
            let backgroundSampleDelay: Double?
            let decoderConfigurations: [MediaFailureProbe.DecoderConfiguration]
            let lifecycleEvents: [LifecycleEvent]
            let route: RouteDiagnostics.Snapshot
            let pairedDeviceCount: Int
            let reachableDeviceCount: Int
            let inputReady: Bool
            let receivedFrameCount: Int
            let latestFrameAgeSeconds: Double?
            let latestFrameOrientation: ScreenOrientation?
            let lastSelfTapBlocker: String?
            let targetVisibleAtLastAttempt: Bool?
            let targetGeometryStatus: ProbeTargetGeometry.Status?
            let latestFrameKind: ScreenMetadata.Kind?
            let crossAppControlTested: Bool
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload = Report(extendedRun: extendedRun, continuedWork: continuedWork.snapshot,
            calculator: calculator, selectedTap: selectedTap, sequence: sequence, agentRun: agentRun?.report, backgroundObservationBeyond60Seconds: backgroundFrameTimings.contains { $0 >= 60 },
            osVersion: UIDevice.current.systemVersion, evidence: evidence, failure: lastFailure,
            discoveryActive: discoveryActive, discoveryStarts: discoveryStarts,
            discoverySnapshots: discoverySnapshots, discoveryEndReason: discoveryEndReason,
            backgrounded: backgrounded, initialized: initialized, transportEvents: transportEvents,
            mediaFailures: mediaFailures, backgroundFrameTimings: backgroundFrameTimings,
            backgroundSampleDelay: backgroundSampleDelay,
            decoderConfigurations: decoderConfigurations, lifecycleEvents: lifecycleEvents,
            route: routeSnapshot,
            pairedDeviceCount: devices.count,
            reachableDeviceCount: devices.filter { $0.reachability == .reachable }.count,
            inputReady: inputReady, receivedFrameCount: receivedFrameCount,
            latestFrameAgeSeconds: latestFrame.map { Date().timeIntervalSince($0.metadata.receivedAt) },
            latestFrameOrientation: latestFrame?.metadata.orientation,
            lastSelfTapBlocker: lastSelfTapBlocker,
            targetVisibleAtLastAttempt: targetVisibleAtLastAttempt,
            targetGeometryStatus: targetGeometryStatus, latestFrameKind: latestFrame?.metadata.kind,
            crossAppControlTested: (agentRun?.report.runner.inputs.isEmpty == false) || sequence.actions.contains(where: { $0.commandAttempted }) || selectedTap.commandAttempted || calculator.commandSubmitted)
        return (try? String(decoding: encoder.encode(payload), as: UTF8.self)) ?? "报告编码失败"
    }

    private func newRun() {
        agentRun?.cancel("replacedByNewRun", notify: false)
        agentRun = nil
        evidence = ProbeEvidence()
        runStartedAt = ProcessInfo.processInfo.systemUptime
        nativeGeneration = nil
        mediaFailures = []
        decoderConfigurations = []
        lifecycleEvents = []
        latestFrame = nil
        backgroundSample = nil
        backgroundSampleDelay = nil
        backgroundFrameTimings = []
        backgroundStartedAt = nil
        receivedFrameCount = 0
        calculator = CalculatorEvidence()
        sequence = SequenceEvidence()
        sequenceGate = SelectedSequenceGate(mode: .transportOnly)
        sequenceAcceptedAt = nil
        sequenceBackgroundEntry = nil
        sequenceIntermediate = nil
        sequenceResult = nil
        selectedTap = SelectedTapEvidence()
        selectedTap.targetSelected = selectedSignature != nil
        selectedGate = SelectedTapGate()
        selectedAcceptedAt = nil
        selectedBackgroundEntry = nil
        selectedResult = nil
        calculatorSentAt = nil
        calculatorZeroLayout = nil
        calculatorArmed = false
        lastSelfTapBlocker = nil
        targetVisibleAtLastAttempt = nil
        targetGeometryStatus = nil
        inputReady = false
        lastFailure = nil
        challenge = Self.newChallenge()
    }

    private func handle(_ event: DeviceSessionEvent, generation: UUID) {
        switch event {
        case .phaseChanged(let phase):
            evidence.stage(ProbeEvidence.Stage(rawValue: phase.rawValue) ?? .locating, generation: generation)
            message = phase.title
        case .hidReadinessChanged(let readiness):
            inputReady = readiness == .ready
            agentRun?.updateInputReadiness(inputReady)
        case .ended(let error):
            agentRun?.cancel("sessionEnded", notify: false)
            stopSequence("sessionEndedBeforeCompletion")
            if selectedGate.armed { disarmSelectedTap(status: "sessionEndedBeforeTap") }
            if extendedRun && continuedWork.running { continuedWork.finish(success: false) }
            if let error { fail(error) }
            else if !evidence.backgroundLeaseExpired {
                message = "截图实验已结束，请检查后台采样并查看报告。"
            }
            evidence.finish(generation: generation, cancelled: false)
            inputReady = false
        default: break
        }
    }

    private func fail(_ error: Error) {
        recordLifecycle(.sessionFailed)
        lastFailure = error as? DeviceHubError
        evidence.stage(.failed, generation: evidence.generation)
        if let error = lastFailure {
            if case .decoderFailed = error {
                message = "屏幕流已停止，请打开报告查看媒体失败详情，然后重连重试。"
            } else {
                message = "\(error.userFacing.title). \(error.userFacing.message)"
            }
        } else {
            message = "探测在此阶段失败，不视为已完成。"
        }
    }

    private func closeSession(generation: UUID) async {
        guard evidence.generation == generation else { return }
        agentRun?.cancel("sessionEnded", notify: false)
        stopSequence("sessionEndedBeforeCompletion")
        if selectedGate.armed { disarmSelectedTap(status: "sessionEndedBeforeTap") }
        recordLifecycle(.sessionEnded)
        if extendedRun && (continuedWork.running || continuedWork.pending) { continuedWork.finish(success: false) }
        closing = true
        inputReady = false
        let oldSession = session
        session = nil
        framesTask?.cancel()
        endBackgroundLease()
        if let oldSession { await oldSession.disconnect() }
        // Avoid changing a new run while old transport teardown was awaiting.
        if evidence.generation == generation {
            evidence.finish(generation: generation, cancelled: false)
            closing = false
        }
    }

    private func beginBackgroundLease() {
        guard backgroundLease == .invalid else { return }
        let generation = evidence.generation
        backgroundLease = UIApplication.shared.beginBackgroundTask(withName: "PhoneProbe") { [weak self] in
            Task { @MainActor in
                guard let self, self.evidence.generation == generation else { return }
                self.recordLifecycle(.backgroundLeaseExpired)
                self.evidence.expireBackgroundLease(generation: generation)
                self.pairingTask?.cancel()
                self.connectTask?.cancel()
                self.probeTask?.cancel()
                self.eventsTask?.cancel()
                self.framesTask?.cancel()
                self.endBackgroundLease()
                await self.closeSession(generation: generation)
                self.message = "iOS 已结束后台配额，尚未建立持久执行。"
            }
        }
        recordLifecycle(.backgroundLeaseStarted)
    }

    private func recordLifecycle(_ kind: LifecycleEvent.Kind) {
        let remaining = UIApplication.shared.backgroundTimeRemaining
        lifecycleEvents.append(LifecycleEvent(kind: kind,
            elapsedSeconds: ProcessInfo.processInfo.systemUptime - runStartedAt,
            backgrounded: backgrounded, receivedFrames: receivedFrameCount,
            backgroundSecondsRemaining: remaining.isFinite && remaining >= 0 && remaining < 86400
                ? remaining : nil))
        lifecycleEvents = Array(lifecycleEvents.suffix(24))
    }

    private func endBackgroundLease() {
        guard backgroundLease != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundLease)
        backgroundLease = .invalid
    }

    private func showPairingNotification(_ code: String) async {
        guard notificationsAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = "Skydive 配对码"
        content.body = code
        let request = UNNotificationRequest(identifier: "phone-probe-pairing", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func clearPairingNotification() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["phone-probe-pairing"])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["phone-probe-pairing"])
    }

    private static func newChallenge() -> String {
        "PROBE" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
    }

    nonisolated private static func recognizeChallenge(_ frame: RemoteDisplayFrame, expected: String) async throws -> Bool {
        try await Task.detached {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: frame.image).perform([request])
            let observations = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return ProbeChecks.containsChallenge(observations, challenge: expected)
        }.value
    }

    func selectTarget(frame: RemoteDisplayFrame, x: Double, y: Double) {
        guard !backgrounded, agentRun == nil, !sequenceGate.active, frame.metadata.orientation == .portrait,
              x.isFinite, y.isFinite, (0.03...0.75).contains(x), (0.42...0.90).contains(y),
              let signature = ScreenMatch.signature(frame.image),
              ScreenMatch.compare(signature, signature).matches else {
            message = "请在清晰的竖屏计算器图像中选择 7 的中心。"
            return
        }
        disarmSelectedTap(status: "targetSelected")
        selectedReference = frame
        selectedPoint = CGPoint(x: x, y: y)
        selectedSignature = signature
        selectedTap.targetSelected = true
        message = "已保存目标。准备两次点击，然后打开显示 0 的计算器并保持 15 秒。"
    }

    func armSelectedTap() {
        guard canArmSelectedTap else { message = selectedTapHint; return }
        let timing: SelectedTapGate.Timing = extendedRun ? .after60Seconds : .immediate
        if extendedRun && !continuedWork.requireSelectedInput() { message = "扩展任务已停止运行，请重新开始一次运行。"; return }
        guard selectedGate.arm(generation: evidence.generation, timing: timing) else { return }
        selectedTap.minimumBackgroundSeconds = timing.earliest
        selectedTap.armed = true
        selectedTap.matchingFrames = 0
        selectedTap.status = "armedReturnToCalculator"
        message = extendedRun ? "已就绪：等待 60 秒后台后再点击。请打开显示 0 的计算器并保持 90 秒。" : "已就绪：单次点击。请打开同样的显示 0 的计算器画面并保持 15 秒。"
    }

    func confirmSelectedResult() {
        guard selectedTap.commandAccepted, selectedTap.afterImageReceived else { return }
        selectedTap.userConfirmedZeroToSeven = true
        selectedTap.status = "userConfirmedZeroToSeven"
    }

    private func disarmSelectedTap(status: String) {
        selectedGate.disarm()
        selectedTap.armed = false
        if !selectedTap.commandAttempted { selectedTap.status = status }
    }

    private func checkSelectedTap(_ frame: RemoteDisplayFrame, generation: UUID) async {
        guard sequenceGate.stage == .idle, backgrounded, !evidence.ended, (!extendedRun || continuedWork.running),
              generation == evidence.generation, let reference = selectedSignature,
              let point = selectedPoint, let began = backgroundStartedAt else { return }
        let fresh = ProbeChecks.isFresh(receivedAt: frame.metadata.receivedAt, now: Date())
        let portrait = frame.metadata.orientation == .portrait
        if selectedTap.commandAttempted {
            if selectedTap.commandAccepted, !selectedTap.afterImageReceived, selectedBackgroundEntry == began,
               fresh, portrait, let accepted = selectedAcceptedAt,
               frame.metadata.receivedAt.timeIntervalSince(accepted) >= 1 {
                selectedResult = frame
                selectedTap.afterImageReceived = true
                selectedTap.afterImageBackgroundSeconds = ProcessInfo.processInfo.systemUptime - began
                if let image = ScreenMatch.signature(frame.image) {
                    selectedTap.afterImageChanged = !ScreenMatch.compare(reference, image).matches
                }
                if !selectedTap.userConfirmedZeroToSeven { selectedTap.status = "inspectAfterImage" }
            }
            return
        }
        guard selectedGate.armed else { return }
        let delay = ProcessInfo.processInfo.systemUptime - began
        if delay > selectedGate.timing.deadline {
            disarmSelectedTap(status: "matchingScreenTimedOut")
            if extendedRun { await closeSession(generation: generation) }
            return
        }
        let comparison = ScreenMatch.signature(frame.image).map { ScreenMatch.compare(reference, $0) }
        selectedTap.comparison = comparison
        let eligible = fresh && portrait && inputReady
        let submit = selectedGate.observe(generation: generation, eligible: eligible, matches: comparison?.matches == true, backgroundSeconds: delay)
        selectedTap.matchingFrames = selectedGate.matchingFrames
        selectedTap.status = delay < selectedGate.timing.earliest ? "waitingForMinimumBackgroundTime" :
            (eligible ? (comparison?.matches == true ? "matchingReference" : "screenDoesNotMatchReference") : "waitingForFreshInputReadyFrame")
        guard submit, let session else { return }
        // Mark the attempt before awaiting transport; never retry uncertain delivery.
        selectedTap.armed = false
        selectedTap.commandAttempted = true
        selectedTap.commandBackgroundSeconds = ProcessInfo.processInfo.systemUptime - began
        selectedTap.status = "sendingSelectedTap"
        selectedBackgroundEntry = began
        do {
            try await session.command(.tap(TargetPixelPoint(x: point.x * Double(frame.image.width),
                                                           y: point.y * Double(frame.image.height))))
            guard !Task.isCancelled, evidence.generation == generation else { return }
            selectedAcceptedAt = Date()
            selectedTap.commandAccepted = true
            selectedTap.status = "tapAcceptedAwaitingImage"
        } catch {
            if evidence.generation == generation { selectedTap.status = "commandFailedNoRetry" }
        }
    }

    func armSequence() {
        guard canArmSequence else { message = sequenceHint; return }
        guard sequenceGate.arm(generation: evidence.generation) else { return }
        syncSequence()
        message = "已就绪：在所选的 7 键上点击两次。请打开显示 0 的计算器并保持 15 秒。"
    }

    func confirmSequenceResult() {
        guard sequenceGate.stage == .complete, sequence.finalImageReceived,
              sequence.actions.allSatisfy({ $0.commandAccepted }), sequence.intermediateImageReceived else { return }
        sequence.userConfirmedZeroSevenSeventySeven = true
        sequence.status = "userConfirmedZeroSevenSeventySeven"
    }

    private func syncSequence() {
        if !sequence.userConfirmedZeroSevenSeventySeven { sequence.status = sequenceGate.stage.rawValue }
        sequence.consecutiveFreshFrames = sequenceGate.matchingFrames
        sequence.stopReason = sequenceGate.stopReason
    }

    private func stopSequence(_ reason: String) {
        guard sequenceGate.active else { return }
        sequenceGate.stop(reason)
        syncSequence()
    }

    private func checkSequence(_ frame: RemoteDisplayFrame, generation: UUID) async {
        guard sequenceGate.active, backgrounded, !evidence.ended, !extendedRun,
              generation == evidence.generation, let reference = selectedReference,
              let point = selectedPoint, let began = backgroundStartedAt else { return }
        if let entry = sequenceBackgroundEntry, entry != began { stopSequence("backgroundVisitChanged"); return }
        sequenceBackgroundEntry = began
        let now = Date()
        let delay = ProcessInfo.processInfo.systemUptime - began
        let decision = sequenceGate.observe(generation: generation, backgroundSeconds: delay,
            frameTimestamp: frame.metadata.receivedAt.timeIntervalSinceReferenceDate,
            eligible: ProbeChecks.isFresh(receivedAt: frame.metadata.receivedAt, now: now) &&
                frame.metadata.orientation == .portrait && inputReady &&
                frame.image.width == reference.image.width && frame.image.height == reference.image.height,
            afterAcceptance: sequenceAcceptedAt.map { frame.metadata.receivedAt.timeIntervalSince($0) >= 1 } ?? false,
            matchesZero: false, matchesSeven: false)
        syncSequence()
        if sequenceGate.stage == .stopped {
            await closeSession(generation: generation)
            return
        }
        switch decision {
        case .none: return
        case .captureFinalImage:
            sequenceResult = frame
            sequence.finalImageReceived = true
            sequence.actions[1].afterImageBackgroundSeconds = delay
            await closeSession(generation: generation)
            message = "已接受两次点击并截取了两张点击后图像，请查看并确认计算器是否变为 77。"
        case .tap(let step):
            guard let session else { stopSequence("sessionUnavailable"); return }
            if step == 2 {
                sequenceIntermediate = frame
                sequence.intermediateImageReceived = true
                sequence.actions[0].afterImageBackgroundSeconds = delay
            }
            let index = step - 1
            sequence.actions[index].freshFramesBeforeCommand = sequenceGate.matchingFrames
            sequence.actions[index].commandAttempted = true
            sequence.actions[index].commandBackgroundSeconds = ProcessInfo.processInfo.systemUptime - began
            do {
                try await session.command(.tap(TargetPixelPoint(x: point.x * Double(frame.image.width),
                                                               y: point.y * Double(frame.image.height))))
                guard !Task.isCancelled, evidence.generation == generation else { return }
                let acceptedDelay = ProcessInfo.processInfo.systemUptime - began
                sequence.actions[index].commandAccepted = true
                sequence.actions[index].acceptedBackgroundSeconds = acceptedDelay
                sequenceAcceptedAt = Date()
                if !backgrounded || backgroundStartedAt != began { stopSequence("returnedDuringDelivery") }
                sequenceGate.acknowledge(generation: generation, step: step, accepted: true, backgroundSeconds: acceptedDelay)
            } catch {
                guard evidence.generation == generation else { return }
                sequenceGate.acknowledge(generation: generation, step: step, accepted: false,
                                         backgroundSeconds: ProcessInfo.processInfo.systemUptime - began)
            }
            syncSequence()
            if sequenceGate.stage == .stopped { await closeSession(generation: generation) }
        }
    }

    private func checkCalculator(_ frame: RemoteDisplayFrame, generation: UUID) async {
        guard calculatorArmed, (!extendedRun || continuedWork.running),
              backgrounded, inputReady, !evidence.ended,
              !calculator.resultVerified, let began = backgroundStartedAt,
              ProcessInfo.processInfo.systemUptime - began >= 3,
              frame.metadata.orientation == .portrait else { return }
        if let sent = calculatorSentAt, Date().timeIntervalSince(sent) > 12 {
            calculator.status = "resultNotVerified"
            return
        }
        do {
            let recognitionStarted = ProcessInfo.processInfo.systemUptime
            let reading = try await Task.detached {
                try CalculatorOCR.read(frame.image)
            }.value
            guard !Task.isCancelled, evidence.generation == generation, backgrounded,
                  calculatorArmed, (!extendedRun || continuedWork.running), !evidence.ended, inputReady else { return }
            calculator.recognition = reading.diagnostics
            calculator.recognitionDurationSeconds = ProcessInfo.processInfo.systemUptime - recognitionStarted
            guard ProbeChecks.isFresh(receivedAt: frame.metadata.receivedAt, now: Date()) else {
                calculator.staleRecognitionFrames += 1
                calculator.matchingZeroFrames = 0
                calculatorZeroLayout = nil
                if !calculator.commandSubmitted { calculator.status = "frameExpiredDuringRecognition" }
                return
            }
            guard let layout = reading.screen else {
                calculator.matchingZeroFrames = 0
                calculatorZeroLayout = nil
                if !calculator.commandSubmitted { calculator.status = "calculatorLayoutNotRecognized" }
                return
            }
            if calculator.commandSubmitted {
                if let sent = calculatorSentAt, frame.metadata.receivedAt > sent, layout.display == "7" {
                    calculator.resultVerified = true
                    calculator.status = "verifiedZeroToSeven"
                    calculator.verificationDelay = ProcessInfo.processInfo.systemUptime - began
                }
                return
            }
            guard layout.display == "0", let session else {
                calculator.status = "calculatorMustShowZero"
                calculator.matchingZeroFrames = 0
                calculatorZeroLayout = nil
                return
            }
            if let previous = calculatorZeroLayout,
               abs(previous.sevenX - layout.sevenX) < 0.015,
               abs(previous.sevenY - layout.sevenY) < 0.015 {
                calculator.matchingZeroFrames += 1
            } else { calculator.matchingZeroFrames = 1 }
            calculatorZeroLayout = layout
            guard calculator.matchingZeroFrames >= 2 else { return }
            // One semantic tap, once per connection. Never retry on ambiguous delivery.
            calculator.commandSubmitted = true
            calculator.status = "tapSubmitted"
            calculator.commandDelay = ProcessInfo.processInfo.systemUptime - began
            calculatorSentAt = Date()
            try await session.command(.tap(TargetPixelPoint(
                x: layout.sevenX * Double(frame.image.width),
                y: layout.sevenY * Double(frame.image.height))))
        } catch {
            if evidence.generation == generation {
                calculator.status = calculator.commandSubmitted ? "commandFailed" : "recognitionFailed"
                if let failure = error as? CalculatorOCR.Failure {
                    calculator.recognitionErrorStage = failure.stage
                    calculator.recognitionErrorCode = failure.code
                }
            }
        }
    }

}
