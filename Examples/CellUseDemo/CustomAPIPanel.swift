import SwiftUI

/// 第三方 API 模式：不进 ChatGPT，直接用任意 OpenAI 兼容的视觉模型操作手机。
struct CustomAPIModeView: View {
    @Bindable var model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @State private var configuration = CustomAPIConfiguration.load()
    @State private var goal = ""
    @State private var showPairing = false
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                if !model.glideStatus.isEmpty {
                    Text(model.glideStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text(model.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if model.canArmControlDemo {
                    Label("手机控制已就绪，可以直接开始", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(blockReason)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        Text("第三方 API 只替换「大脑」；看屏幕、点按、滑动这些「手」仍然要走 Skydive 原本的「手机配对」。配对是一次性的，之后再换 API 不用重配。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("打开手机配对") { showPairing = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } header: {
                Text("状态")
            }

            Section {
                TextField("Base URL", text: $configuration.baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("API Key", text: $configuration.apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("模型 ID（如 google/gemini-2.5-flash）", text: $configuration.model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Stepper(value: $configuration.maxSteps, in: 1...40) {
                    Text("最大步数：\(configuration.maxSteps)")
                }
                Button(saved ? "已保存" : "保存设置") {
                    configuration.save()
                    saved = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        saved = false
                    }
                }
                .disabled(!configuration.isValid)
            } header: {
                Text("模型服务（OpenAI 兼容 /chat/completions）")
            } footer: {
                Text("填 OpenAI 兼容的 /chat/completions 地址即可，例如 OpenRouter（https://openrouter.ai/api/v1）、硅基流动、DashScope 兼容模式、Gemini OpenAI 兼容层等。数据会直接发到你填写的服务端。")
            }

            Section {
                TextField("例如：打开设置把屏幕亮度调到最高", text: $goal, axis: .vertical)
                    .lineLimit(2...4)
                Button {
                    configuration.save()
                    model.armCustomGlide(goal: goal.trimmingCharacters(in: .whitespacesAndNewlines), configuration: configuration)
                } label: {
                    Label("开始执行", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!configuration.isValid || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.canArmControlDemo)
                Button(role: .destructive) {
                    Task { await model.stop() }
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!model.agentRunning)
            } header: {
                Text("任务目标")
            } footer: {
                Text("点「开始执行」后 4 秒内切到要操作的 App，模型会看截图一步步点击/滑动/输入，直到完成或达到最大步数。回到本页可随时停止。\n输入文字仅支持英文/数字/符号（最长 32 个字符）；中文请先在备忘录里准备好再粘贴。\n单次运行约 27 秒（后台限制），超时后重新开始即可；开启「后台继续运行」可延长到约 95 秒。")
            }
        }
        .navigationTitle("第三方 API 模式")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .sheet(isPresented: $showPairing) {
            NavigationStack { PhoneSetup(model: model) }
        }
        .onAppear { goal = model.customGoal }
        .onChange(of: goal) { _, newValue in model.customGoal = newValue }
    }

    private var blockReason: String {
        if !model.hasSession { return "还没有完成「手机配对」：Skydive 需要本机控制权限才能帮你点屏幕。请先连好 LocalDevVPN，再点下面的「打开手机配对」按向导操作。" }
        if model.agentRun != nil { return "已经有一个任务在运行，请先点「停止」。" }
        if model.extendedRun { return "请到「手机配对 → 其他控制」里关闭「后台继续运行」。" }
        if model.backgrounded { return "App 正在后台，回到 Skydive 前台即可。" }
        if !model.inputReady { return "屏幕/触控还没就绪：请到「打开手机配对」完成屏幕与触控检查。" }
        if model.evidence.ended { return "上一次运行已结束：请回「手机配对」重新检查/连接。" }
        if model.extendedRun || !model.canArmControlDemo { return "有一个测试或动作序列占用了控制，请先取消或重新进入「手机配对」检查。" }
        return "手机控制还没有就绪。"
    }
}
