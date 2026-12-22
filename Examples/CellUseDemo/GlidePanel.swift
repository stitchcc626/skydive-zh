import SwiftUI
import CellUse

struct GlidePanel: View {
    let model: ProbeModel
    @State private var vision = false
    @State private var command = "向下滚动"
    @State private var key = ""
    @State private var confirm = false
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("控制模式", selection: $vision) {
                Text("Local").tag(false)
                Text("自定义 API 模型").tag(true)
            }.pickerStyle(.segmented)
            Text("要执行什么任务？").font(.title2.bold())
            TextField("输入或听写指令", text: $command, axis: .vertical)
                .lineLimit(1...4).focused($editing).textFieldStyle(.roundedBorder)
            if vision {
                SecureField("API Key", text: $key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder).privacySensitive().focused($editing)
                Text("最多执行 3 次操作。每一步都会把你的指令和整屏截图发送给所配置的模型 API，会产生 API 费用。请只在非敏感测试画面使用，点击可能偏移。")
            } else {
                HStack {
                    ForEach(["向下滚动", "点击“通用”", "输入 Hello"], id: \.self) { sample in
                        Button(sample) { command = sample }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                Text("Dictate Scroll up or down, Tap followed by a unique visible label, or Type followed by text. Type accepts up to 32 printable ASCII characters. Skydive keeps screen images on this phone in Local mode.")
            }
            Text("请先准备好目标 App。开始后请在 4 秒内切换到它。返回此页面可停止。")
                .font(.callout.bold())
            if let run = model.agentRun {
                Text("状态 \(run.report.runner.status.rawValue.capitalized) · 已接受 \(run.report.runner.acceptedInputCount) 次输入").bold()
                if let reason = run.report.runner.stopReason { Text(reason) }
                Text(model.glideStatus)
                Text("关闭此面板并重新连接以执行下一个任务。")
            } else {
                Button {
                    editing = false
                    confirm = true
                } label: {
                    Label("开始任务", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.canArmControlDemo || (vision ? key.isEmpty || command.isEmpty : GlideCommand.local(command) == nil && LabelAgent.label(command) == nil))
                if !model.canArmControlDemo { Text("请回到“手机设置”完成连接。").foregroundStyle(.secondary) }
            }
        }
        .font(.subheadline)
        .padding().background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
        .confirmationDialog(vision ? "要把截图发送给 OpenAI 并最多执行 3 次操作吗？" : "要在下一个 App 中执行一次操作吗？", isPresented: $confirm, titleVisibility: .visible) {
            Button("开始并切换 App") {
                model.armGlide(goal: command, key: vision ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                key = ""
            }
        }
    }
}
