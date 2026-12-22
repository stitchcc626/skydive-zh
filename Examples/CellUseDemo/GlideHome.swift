import SwiftUI
import SafariServices
import UniformTypeIdentifiers

private struct ApprovalPage: Identifiable {
    let url: URL
    let id = UUID()
}

private struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}

struct GlideHome: View {
    @State private var model = ProbeModel()
    @State private var account = GlideAccount()
    @State private var live = GlideLive()
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var reconnect: Task<Void,Never>?
    private var canStart: Bool { returning || model.phoneReady }
    @State private var login: Task<Void,Never>?
    @State private var settings = false
    @State private var setup = false
    @State private var custom = false
    @State private var authorize = false
    @State private var page: ApprovalPage?
    @State private var usingCode = false
    @State private var copied = false
    @AppStorage("skydive.shareConsent.v2") private var shareConsent = false
    @State private var share = false
    @State private var problem = ""
    @State private var showReply = false
    @State private var inbox = ReplyInbox.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric private var orbSize = 164.0
    private let ink = Color(red:0.09,green:0.16,blue:0.26)
    private let blue = Color(red:0.14,green:0.35,blue:0.88)
    private var title: String {
        if reconnect != nil { return "正在准备…" }
        if live.connected {
            if let issue = live.issue { return issue.title }
            if live.paused { return "Paused" }
            if live.quietInput { return "未检测到声音" }
            if let note = live.note {
                switch note.kind {
                case .reply: return "Reply"
                case .done: return "Done"
                case .help: return "需要帮助"
                case .progress: return "Working"
                }
            }
            return live.audioReady ? "Listening" : "连接中…"
        }
        if live.active { return "连接中…" }
        if account.busy { return account.code.isEmpty ? "连接中…" : "在 OpenAI 上授权" }
        if !account.signedIn { return "和你的 iPhone 说话" }
        return canStart ? "准备好开潜了吗？" : "连接这台 iPhone"
    }
    private var subtitle: String {
        if reconnect != nil { return "Skydive 连接时请保持 iPhone 竖直。" }
        if let issue = live.issue { return issue.hint }
        if live.active { return live.quietInput || live.paused ? live.message : live.note?.text ?? live.message }
        if account.busy {
            if account.code.isEmpty { return "完成 OpenAI 登录。" }
            return copied ? "在 OpenAI 页面粘贴验证码并授权，完成后点“完成”返回。" : "一键复制验证码并打开 OpenAI。"
        }
        if !account.signedIn { return "用语音操作各款 App。" }
        return canStart ? "开始会话会将你的屏幕和麦克风共享给 OpenAI。" : "配置屏幕共享和触控操作。"
    }
    private var actionTitle: String {
        if reconnect != nil { return "Cancel" }
        if live.active { return "停止会话" }
        if account.busy { return "取消登录" }
        if !account.signedIn { return "连接 ChatGPT" }
        return canStart ? "开始会话" : "配置手机控制"
    }

    private func handleShortcut() {
        guard phase == .active, SkydiveLaunch.shared.consume() else { return }
        guard !live.active, reconnect == nil, !account.busy, !setup, !authorize,
              !share, !inbox.presented, page == nil else { return }
        if settings {
            settings = false
            problem = "设置已关闭，准备好后点“开始会话”。"
            return
        }
        account.restoreIfNeeded()
        beginSharing()
    }

    private func beginSharing() {
        if !account.signedIn { usingCode = false; authorize = true }
        else if !canStart { setup = true }
        else if shareConsent { startSession() }
        else { share = true }
    }

    private func startSession() {
        guard reconnect == nil, !live.active, account.signedIn else { return }
        problem = ""
        let tap = ProcessInfo.processInfo.systemUptime
        reconnect = Task { @MainActor in
            defer { reconnect = nil }
            do {
                guard !Task.isCancelled else { return }
                let meter = Task { await account.usage() }
                do { try await model.restorePhone() }
                catch { meter.cancel(); throw error }
                guard !Task.isCancelled, phase == .active, !model.backgrounded, account.signedIn else {
                    meter.cancel()
                    if !model.closing { await model.stop() }
                    return
                }
                live.start(model,account,meter:meter,tappedAt:tap)
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? GlideReconnectError {
                case .pairing, .choose: setup = true
                case .tunnel: problem = "Skydive 无法启动本地 VPN。请检查是否开启了其他 VPN 后重试。"
                case .network: problem = "请检查 Wi-Fi 和 Skydive 的“本地网络”权限后重试。"
                case .portrait: problem = "请保持 iPhone 竖直并再次点“开始”。"
                case .busy: problem = "手机控制正忙，请稍后再试。"
                default:
                    switch model.lastFailure {
                    case .needsPairing, .corruptPairingRecord, .peerAuthenticationFailed:
                        problem = "Skydive 无法验证配对。请打开“设置 → 手机控制”重新配对。"
                    case .developerModeDisabled: problem = "请在“设置 → 隐私与安全性”中开启开发者模式。"
                    case .deviceLocked: problem = "请解锁这台 iPhone 后重试。"
                    default: problem = "Skydive 无法连接这台 iPhone。请检查 Wi-Fi 后点“开始”重试。"
                    }
                }
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 690 || textSize >= .xxLarge
            let content = VStack(spacing:0) {
                HStack(spacing:7) { Image("SkydiveMark").resizable().frame(width:23,height:23); Text("Skydive") }.font(.title2.bold()).padding(.top,compact ? 16 : 26)
                    .frame(maxWidth:.infinity)
                    .overlay(alignment:.topLeading) {
                        if account.signedIn {
                            Button { inbox.open() } label: {
                                Image(systemName:"bubble.left.and.text.bubble.right").font(.title3).padding(12)
                            }.accessibilityLabel("Replies").padding(.top,14).disabled(reconnect != nil)
                        }
                    }
                    .overlay(alignment:.topTrailing) {
                        Button { settings = true } label: {
                            Image(systemName:"gearshape").font(.title3).padding(12)
                        }.accessibilityLabel("Settings")
                        .padding(.top,14).disabled(live.active || account.busy || reconnect != nil)
                    }
                Spacer(minLength:compact ? 12 : 30)
                let d = min(orbSize,geo.size.width*0.46,geo.size.height*(compact ? 0.15 : 0.25))
                SkydiveBloom(size:d,listening:live.streaming,
                             visible:!setup && !settings && page == nil && !share && !authorize)
                    .scaleEffect(reduceMotion ? 1 : (live.streaming ? 1.055 : (live.active || reconnect != nil ? 0.96 : 1)))
                    .animation(reduceMotion ? nil : .spring(duration:0.45,bounce:0.19),value:live.streaming)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:live.active || reconnect != nil)
                Text(title).font(.system(size:30,weight:.bold)).tracking(-0.9).padding(.top,compact ? 16 : 40)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:title)
                Text(verbatim:subtitle)
                    .lineLimit(live.note == nil ? nil : 3)
                    .privacySensitive(live.note != nil)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:subtitle)
                    .font(.body).lineSpacing(3).foregroundStyle(ink.opacity(0.73))
                    .frame(maxWidth:320).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                if live.note != nil && !live.quietInput {
                    Button("查看完整信息") {
                        if let saved = inbox.items.first, saved.note == live.note { inbox.open(saved.id) }
                        else { showReply = true }
                    }
                        .font(.subheadline.weight(.medium)).padding(.top,8)
                }
                if !account.code.isEmpty {
                    Text(account.code).font(.title2.monospaced().bold()).privacySensitive().padding(.vertical,14)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:account.code]],
                            options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                        copied = true
                        page = ApprovalPage(url:URL(string:"https://auth.openai.com/codex/device")!)
                    } label: {
                        Label("复制验证码并打开 OpenAI",systemImage:"doc.on.doc")
                    }.buttonStyle(.borderedProminent)
                } else if account.busy {
                    ProgressView().padding(.top,16)
                }
                if live.connected {
                    Button {
                        if live.paused { live.resumeFromButton(model) } else { live.pause() }
                    } label: {
                        Label(live.needsUnmute ? "取消静音并继续" : live.paused ? "Resume" : "Pause",systemImage:live.paused ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal,20).frame(minHeight:46)
                            .background(.white.opacity(0.85),in:Capsule())
                    }.buttonStyle(.plain).padding(.top,22)
                }
                if !live.active && !account.busy && reconnect == nil {
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red).padding(.top,16) }
                    else if !live.message.isEmpty && account.signedIn {
                        Text(live.message).font(.subheadline).foregroundStyle(.secondary).padding(.top,14)
                    }
                }
                Spacer(minLength:compact ? 16 : 40)
                Button {
                    if let reconnect { reconnect.cancel() }
                    else if live.active { live.stop() }
                    else if account.busy { login?.cancel() }
                    else { beginSharing() }
                } label: {
                    HStack(spacing:10) {
                        if live.active { Image(systemName:"stop.fill") }
                        else if reconnect == nil && !account.busy && account.signedIn && canStart {
                            Image(systemName:"waveform").font(.title3.weight(.semibold))
                        }
                        Text(actionTitle).font(.headline)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal,20).padding(.vertical,15)
                    .frame(maxWidth:.infinity,minHeight:60)
                    .background {
                        Capsule().fill(LinearGradient(colors:live.active
                            ? [Color(red:0.85,green:0.17,blue:0.23),Color(red:0.72,green:0.08,blue:0.17)]
                            : [Color(red:0.07,green:0.42,blue:0.92),blue,Color(red:0.18,green:0.23,blue:0.78)],
                            startPoint:.topLeading,endPoint:.bottomTrailing))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.24),lineWidth:1))
                            .shadow(color:(live.active ? Color.red : blue).opacity(0.20),radius:14,y:7)
                    }
                    .contentShape(Capsule())
                }.buttonStyle(.plain).frame(maxWidth:380)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.24),value:live.active)
                if !account.busy && !account.signedIn {
                    Button("改用验证码登录") { usingCode = true; authorize = true }
                        .font(.subheadline).padding(.top,16)
                }
                if !live.active && reconnect == nil && !account.busy {
                    Button { custom = true } label: {
                        Label("使用第三方 API（自定义模型）",systemImage:"key.horizontal")
                            .font(.subheadline.weight(.medium))
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.top,14)
                    let savedConfig = CustomAPIConfiguration.load()
                    if savedConfig.isValid {
                        Text("第三方 API 已配置：\(savedConfig.trimmedModel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top,6)
                    }
                }
                if live.streaming {
                    Label("正在向 OpenAI 共享屏幕和麦克风",systemImage:"dot.radiowaves.left.and.right")
                        .font(.footnote).foregroundStyle(ink.opacity(0.75)).padding(.top,18)
                } else if !live.active && account.signedIn && canStart && reconnect == nil {
                    Text("可随时暂停或停止").font(.footnote).foregroundStyle(ink.opacity(0.67))
                        .padding(.top,18)
                }
                Color.clear.frame(height:compact ? 12 : 30).accessibilityHidden(true)
            }.padding(.horizontal,24)
            if textSize.isAccessibilitySize {
                ScrollView { content.frame(minHeight:geo.size.height) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(ink).tint(blue)
        .background(LinearGradient(colors:[Color(red:0.88,green:0.94,blue:1),Color(red:0.98,green:0.99,blue:1)],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .preferredColorScheme(.light)
        .sensoryFeedback(.impact(weight:.light,intensity:0.75),trigger:live.connected) { was, now in !was && now }
        .sensoryFeedback(.impact(weight:.medium,intensity:0.85),trigger:live.connected) { was, now in was && !now }
        .onChange(of:live.note) { _, note in if note == nil { showReply = false } }
        .onChange(of:account.signedIn) { _, signedIn in
            if !signedIn { inbox.presented = false; inbox.clear() }
        }
        .sheet(isPresented:$inbox.presented) { ReplyHistory(live:live,inbox:inbox) }
        .sheet(isPresented:$showReply) {
            NavigationStack {
                ScrollView {
                    Text(verbatim:live.note?.text ?? "").privacySensitive()
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                }.navigationTitle("Skydive").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showReply = false } }
                    .safeAreaInset(edge:.bottom) {
                        Button("停止会话",role:.destructive) { live.stop() }.padding()
                    }
            }.presentationDetents([.medium,.large])
        }
        .sheet(isPresented:$settings) {
            SkydiveSettings(model:model,account:account,diagnostics:live.diagnostics)
                .onDisappear { if !account.signedIn { problem = "" } }
        }
        .sheet(isPresented:$setup) {
            NavigationStack {
                PhoneSetup(model:model)
            }
        }
        .sheet(isPresented:$custom) {
            NavigationStack {
                CustomAPIModeView(model:model)
            }
        }
        .onChange(of:account.browserURL) { _, url in
            page = url.map { ApprovalPage(url:$0) }
        }
        .onChange(of:account.busy) { _, busy in
            if !busy { page = nil }
        }
        .sheet(item:$page,onDismiss:{
            if account.browserURL != nil { login?.cancel() }
        }) { browser in
            ApprovalBrowser(url:browser.url).ignoresSafeArea()
        }
        .alert("连接 ChatGPT？",isPresented:$authorize) {
            Button("Continue") {
                problem = ""
                login = Task {
                    copied = false
                    do {
                        if usingCode { try await account.login() }
                        else { try await account.browserLogin() }
                    }
                    catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("在 OpenAI 页面完成登录，过程中可能会看到 Codex 授权提示。本客户端为非官方版本，登录信息会保存在本机钥匙串中直到你退出登录。登录期间屏幕和麦克风保持关闭。")
        }
        .alert("共享屏幕和麦克风？",isPresented:$share) {
            Button("开始收听") { shareConsent = true; startSession() }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("When you tap Start or run the Start Skydive shortcut, your screen and microphone, including visible notifications, will stream to OpenAI. Sharing continues when you return here until you tap Pause or Stop.")
        }
        .onChange(of:SkydiveLaunch.shared.pending,initial:true) { _,_ in handleShortcut() }
        .onChange(of:phase) { _, phase in
            if phase == .background { reconnect?.cancel(); live.background(true) }
            if phase == .active { account.restoreIfNeeded(); live.background(false) }
            model.sceneChanged(isBackground:phase == .background, streamingAudio:live.streaming)
            if phase == .active { handleShortcut() }
        }
    }
}

private struct SkydiveSettings: View {
    let model: ProbeModel
    let account: GlideAccount
    let diagnostics: GlideDiagnostics
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skydive.shareConsent.v2") private var consent = false
    @AppStorage("launch.disabled") private var launchDisabled = false
    @AppStorage("launch.alarmRoutine") private var alarmRoutine = false
    @State private var checkingPhone = false
    @State private var screenCheck = ""
    @State private var confirmSignOut = false

    private func runPhoneCheck() async {
        defer { checkingPhone = false }
        screenCheck = "正在检查屏幕录制…"
        do {
            try await model.restorePhone()
            try Task.checkCancellation()
            screenCheck = "屏幕录制工作正常。"
        } catch {
            screenCheck = "连接失败，请在“手机控制”中检查后重试。"
        }
        if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
    }
    @State private var logoutError = false
    @State private var destination: Destination?
    private enum Destination: String, Identifiable {
        case phone, usage
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { destination = .phone } label: {
                        Label("手机控制",systemImage:"iphone")
                    }
                    NavigationLink {
                        Form {
                            Section("设置操作按钮") {
                                Text("1. 打开 iPhone“设置”，选择“操作按钮”。")
                                Text("2. 滑动到“快捷指令”，然后点“选取快捷指令”。")
                                Text("3. 搜索“启动 Skydive”并选中。")
                            }
                            Section {
                                Text("长按操作按钮即可打开 Skydive；如有提示请解锁 iPhone。")
                                Text("配置完成后，此处会开始向 OpenAI 共享屏幕和麦克风；你设置的共享确认仍会生效。")
                            }
                        }.navigationTitle("操作按钮")
                    } label: {
                        Label("操作按钮",systemImage:"button.vertical.left.press")
                    }
                    NavigationLink { MicrophoneCheck() } label: {
                        Label("测试麦克风",systemImage:"mic")
                    }
                    Button { destination = .usage } label: {
                        Label("用量与历史",systemImage:"chart.bar")
                    }
                }
                Section {
                    Toggle("直接打开 App",isOn:Binding(get:{ !launchDisabled },set:{ launchDisabled = !$0 }))
                    if !launchDisabled { Toggle("使用我的闹钟快捷指令",isOn:$alarmRoutine) }
                } footer: {
                    if alarmRoutine && !launchDisabled {
                        Text("Say “Run my alarm shortcut” to run your saved Skydive Alarms shortcut once per session. Only enable this if you trust its actions.")
                    } else if !launchDisabled {
                        Text("Clock, Spotify and Maps can open without Search. The optional alarm routine requires a trusted shortcut named Skydive Alarms.")
                    }
                }
                ReplyPreferences()
                Section {
                    Button { checkingPhone = true } label: {
                        HStack {
                            Label("测试手机控制",systemImage:"checkmark.circle")
                            Spacer()
                            if checkingPhone { ProgressView() }
                        }
                    }
                    if !screenCheck.isEmpty {
                        Label(screenCheck,systemImage:"iphone").font(.subheadline)
                    }
                } footer: {
                    Text("通过本地 VPN 测试本机屏幕录制，不会开启 ChatGPT 会话。")
                }
                if account.signedIn {
                    if consent {
                        Section {
                            Button("下次共享前询问") { consent = false }
                        } footer: {
                            Text("开始会话后会持续向 OpenAI 共享屏幕和麦克风，直到你暂停或停止。")
                        }
                    }
                    Section {
                        Button("退出登录",role:.destructive) { confirmSignOut = true }
                    }
                }
                Section {
                    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
                    let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
                    LabeledContent("Skydive",value:"版本 \(version)（构建 \(build)）")
                } footer: {
                    Text("非官方客户端，仅供个人使用。")
                }
            }
            .disabled(checkingPhone)
            .interactiveDismissDisabled(checkingPhone)
            .task(id:checkingPhone) { if checkingPhone { await runPhoneCheck() } }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() }.disabled(checkingPhone) }
            .sheet(item:$destination) { item in
                switch item {
                case .phone: NavigationStack { PhoneSetup(model:model) }
                case .usage: RunDetails(diagnostics:diagnostics,account:account)
                }
            }
            .confirmationDialog("退出 Skydive 登录？",isPresented:$confirmSignOut,titleVisibility:.visible) {
                Button("退出登录",role:.destructive) {
                    do { try account.logout(); consent = false; dismiss() }
                    catch { logoutError = true }
                }
            }
            .alert("退出登录失败",isPresented:$logoutError) {
                Button("OK",role:.cancel) {}
            } message: { Text("请解锁这台 iPhone 后重试。") }
        }
        .multilineTextAlignment(.leading)
    }
}

private struct RunDetails: View {
    let diagnostics: GlideDiagnostics
    let account: GlideAccount
    @State private var usage: AccountUsage?
    @State private var loading = true
    @State private var measuring = true
    @State private var history: [GlideReport] = []
    @State private var selected = 0
    @State private var confirmDelete = false

    private func label(_ index: Int) -> String {
        let stamp = history[index].startedAt?.formatted(date:.abbreviated,time:.standard) ?? "较早一次运行"
        return index == 0 ? "最新 · " + stamp : stamp
    }
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if account.signedIn {
                    Section("账号用量") {
                        if let usage {
                            ForEach(usage.windows.indices,id:\.self) { i in
                                let window = usage.windows[i]
                                VStack(alignment:.leading,spacing:5) {
                                    LabeledContent(window.label,value:window.remaining + " 剩余")
                                    ProgressView(value:100-window.used_percent,total:100)
                                    Text("重置 " + Date(timeIntervalSince1970:Double(window.reset_at)).formatted(date:.abbreviated,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else if loading { ProgressView() }
                        else { Text("无法获取账号限额，请下拉重试。") }
                    }
                }
                if history.indices.contains(selected) {
                    let run = history[selected]
                    Section("会话历史") {
                        Picker("Run",selection:$selected) {
                            ForEach(history.indices,id:\.self) { i in Text(label(i)).tag(i) }
                        }.pickerStyle(.navigationLink)
                        if let build = run.build { LabeledContent("Build",value:build) }
                        LabeledContent("已执行动作",value:String(run.accepted))
                        LabeledContent("被拒绝的命令",value:String(run.declined))
                        let helps = run.actions.filter { $0.notice == .help }
                        if let last = helps.last {
                            let resumed = run.actions.contains { $0.atMs > last.atMs && $0.result == .accepted }
                            LabeledContent("显示帮助次数",value:String(helps.count))
                            LabeledContent("最后一次帮助后的输入",value:resumed ? "Yes" : "None")
                        }
                        if let last = run.performance?.lastInputMs {
                            LabeledContent("最后一次输入后的时间",value:String(format:"%.1f s",Double(max(0,run.durationMs-last))/1000))
                        }
                        if let timeouts = run.performance?.navigationTimeouts {
                            LabeledContent("屏幕更新超时",value:String(timeouts))
                        }
                    }

                    Section {
                        LabeledContent("共享时长",value:"\(run.sharingMs/1000) 秒")
                        if let changes = run.usageChange, !changes.isEmpty {
                            ForEach(changes.indices,id:\.self) { i in
                                let change = changes[i]
                                let label = change.seconds == 604800 ? "Weekly" : "\(change.seconds/3600) 小时"
                                LabeledContent(label,value:change.points == 0 ? "画面无可见变化" : String(format:"已用 %.2f%%",change.points))
                            }
                        } else if measuring && selected == 0 { Text("正在检查账号变化…").foregroundStyle(.secondary) }
                        else { Text("暂无可比较的用量读数。").foregroundStyle(.secondary) }
                    } header: { Text("估算用量") }
                    footer: { Text("根据本次运行期间的账号变化估算。其他会话、取整和更新延迟都可能影响估算结果。") }

                    if let perf = run.performance {
                        Section {
                            if let span = perf.inputSpanMs {
                                LabeledContent("从第一次到最后一次输入",value:String(format:"%.2f s",Double(span)/1000))
                            }
                            if let frames = perf.navigationFrames, frames > 0 {
                                LabeledContent("导航后的屏幕更新",value:"平均 \((perf.navigationDelayMs ?? 0)/frames) 毫秒")
                            }
                            if let packets = perf.audioPackets {
                                LabeledContent("已发送音频包",value:String(packets))
                                LabeledContent("已发送视频包",value:String(perf.videoPackets ?? 0))
                                if let signal = perf.signalDetected {
                                    LabeledContent("WebRTC 信号",value:signal ? "Detected" : "Silent")
                                }
                                if let signal = perf.microphoneSignal {
                                    LabeledContent("麦克风信号",value:signal ? "Detected" : "Silent")
                                }
                                if let count = perf.audioRestarts {
                                    LabeledContent("麦克风重试次数",value:String(count))
                                }
                            }
                            if let taps = perf.tapFrames, taps > 0 {
                                LabeledContent("点击后的屏幕更新",value:"平均 \((perf.tapDelayMs ?? 0)/taps) 毫秒")
                            }
                            if let moving = perf.movingFrames {
                                LabeledContent("被暂缓的动态帧",value:String(moving))
                            }
                            if let hits = perf.settleLimitHits {
                                LabeledContent("滚动等待达 2 秒次数",value:String(hits))
                            }
                            LabeledContent("被拦截的过期命令",value:String(run.actions.filter { $0.result == .oldView }.count))
                            LabeledContent("命令批次",value:String(perf.batches))
                            LabeledContent("等待画面帧",value:"\(perf.frameWaitMs) 毫秒")
                            LabeledContent("等待命令",value:String(format:"%.2f s",Double(perf.sleepMs)/1000))
                            LabeledContent("平均帧处理耗时",value:"\(perf.renderMs/max(1,perf.rendered)) 毫秒")
                            LabeledContent("跳过的重复帧",value:String(perf.skipped))
                        } header: { Text("Performance") }
                        footer: { Text("帧处理耗时包含缩放和重复帧检查；输入耗时不含启动和最后的语音回复。") }
                    }
                    Section("Session") {
                        LabeledContent("结束原因",value:run.end?.rawValue ?? "不完整报告")
                        if let code = run.serviceCode {
                            LabeledContent("服务错误",value:code)
                            if let matched = run.errorReferencesLastReply {
                                LabeledContent("错误引用了上一次回复",value:matched ? "Yes" : "No")
                            }
                            if let ms = run.errorAfterReplyMs {
                                LabeledContent(ms < 0 ? "回复前出错" : "回复后出错",value:"\(abs(ms)) 毫秒")
                            }
                            if let ms = run.errorQueueMs { LabeledContent("错误已排队",value:"\(ms) 毫秒") }
                        }
                        LabeledContent("Duration",value:"\(run.durationMs/1000) 秒")
                        if let ms = run.phoneSetupMs { LabeledContent("手机设置",value:"\(ms) 毫秒") }
                        if let ms = run.firstSoundMs { LabeledContent("开始到首次发声",value:"\(ms) 毫秒") }
                        if let ms = run.connectionMs { LabeledContent("实时连接",value:"\(ms) 毫秒") }
                        LabeledContent("音频中断",value:String(run.interruptions))
                        LabeledContent("屏幕帧率",value:String(format:"%.1f",run.fps))
                        LabeledContent("平均帧龄",value:"\(run.meanFrameAgeMs) 毫秒")
                        LabeledContent("控制卡顿",value:String(run.stalls))
                    }
                    Section("时间线 · 最新在前") {
                        if run.omitted > 0 { Text("省略了较早的 \(run.omitted) 条事件") }
                        ForEach(run.actions.indices.reversed(),id:\.self) { i in
                            let action = run.actions[i]
                            RunEventRow(action:action)
                        }
                    }
                    Section {
                        Button("删除历史",role:.destructive) { confirmDelete = true }
                            .confirmationDialog("删除所有本地会话报告？",isPresented:$confirmDelete,titleVisibility:.visible) {
                                Button("删除全部报告",role:.destructive) {
                                    do { try diagnostics.delete(); dismiss() } catch { failed = true }
                                }
                            }
                        if failed { Text("删除报告失败。") }
                    } footer: {
                        Text("最近 20 次运行保存在这台 iPhone 上。报告只含耗时与动作类别，不含截图、音频、输入文本或回复。")
                    }
                } else {
                    Text("暂无报告。下一次实时会话会在此保存一份报告。")
                }
            }
            .navigationTitle("用量与历史")
            .task {
                history = diagnostics.history()
                usage = await account.usage()
                loading = false
                await diagnostics.waitForUsage()
                history = diagnostics.history()
                measuring = false
            }
            .refreshable { usage = await account.usage() }
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct RunEventRow: View {
    let action: GlideReport.Action
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(action.notice?.rawValue.capitalized ?? action.kind.rawValue.capitalized)
                    .font(.subheadline.weight(.medium))
                if let scroll = action.scroll { Text(scroll.rawValue).font(.caption) }
                Spacer()
                Text(String(format:"%.2f s",Double(action.atMs)/1000)).monospacedDigit()
            }
            if action.notice == nil {
                Text("\(action.result.rawValue) · \(action.durationMs) 毫秒")
                if let link = action.link { Text(link.label) }
                if let pickup = action.pickupMs, let service = action.serviceMs {
                    Text("取帧 \(pickup) 毫秒 · App 服务 \(service) 毫秒")
                }
                if let ms = action.screenMs { Text("屏幕已在 \(ms) 毫秒内更新") }
                if action.timedOut == true { Text("屏幕更新超时").foregroundStyle(.orange) }
                if let delay = action.queueMs, delay > 0 { Text("排队 \(delay) 毫秒") }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
