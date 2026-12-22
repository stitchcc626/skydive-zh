import SwiftUI
import UIKit

struct AgentRunnerPanel: View {
    let run: OnDeviceAgentRun
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("代理运行器：\(run.demo)").font(.headline)
            Text("状态：\(run.report.runner.status.rawValue)")
            Text("执行：\(run.report.executionMode) · first decision after \(run.report.minimumBackgroundSeconds, specifier: "%.0f") 秒")
                .font(.caption)
            Text("提供截图：\(run.report.runner.observations.count) · 已接受输入：\(run.report.runner.acceptedInputCount) · 等待：\(run.report.runner.waitCount)")
                .font(.caption)
            if let reason = run.report.runner.stopReason { Text("已停止：\(reason)").foregroundStyle(.orange) }
            Text("脚本客户端用于测试运行时。结果需自行检查；它不会理解截图内容。")
                .font(.caption)
            if run.demo == "calculator", let image = run.intermediateImage {
                Text("第一次点击后——检查是否出现 7")
                Image(uiImage: UIImage(cgImage: image.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
            }
            if let image = run.finalImage {
                Text(run.demo == "calculator" ? "第二次点击后——检查是否出现 77" : "输入后——检查结果画面")
                Image(uiImage: UIImage(cgImage: image.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
                if run.demo == "calculator" {
                    Button("我看到了 0，然后是 7，然后是 77", action: run.confirmDemoResult)
                        .buttonStyle(.borderedProminent).disabled(run.report.runner.status != .completed)
                } else {
                    Button(run.demo == "swipe" ? "设置列表已滚动" : "草稿中包含完整的测试文本", action: run.confirmControlResult)
                        .buttonStyle(.borderedProminent).disabled(run.report.runner.status != .completed)
                }
            }
            if run.report.userConfirmedZeroSevenSeventySeven || run.report.userConfirmedControlResult { Text("已记录确认。发送 View report。").font(.caption) }
        }
    }
}
