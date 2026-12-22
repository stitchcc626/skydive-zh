import SwiftUI
import UIKit

struct SequencePanel: View {
    let model: ProbeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("两步结果：0 → 7 → 77").font(.headline)
            Text("序列：\(model.sequence.status)").font(.callout)
            if let reason = model.sequence.stopReason {
                Text("已停止：\(reason)").foregroundStyle(.orange)
            }
            Text("Two fixed taps with acknowledged delivery and a fresh screen between them. You verify the numbers; no OCR or reference matching is used.").font(.caption)
            ForEach(model.sequence.actions, id: \.step) { action in
                HStack {
                    Image(systemName: action.commandAccepted ? "checkmark.circle.fill" : "circle")
                    Text("点击 \(action.step)：\(action.commandAccepted ? "已接受" : action.commandAttempted ? "已尝试" : "未尝试")")
                    if let seconds = action.commandBackgroundSeconds {
                        Text("\(seconds, specifier: "%.2f") s").monospacedDigit()
                    }
                }.font(.callout)
            }
            if let intermediate = model.sequenceIntermediate {
                Text("两次点击之间的截图——检查是否出现 7").font(.subheadline.bold())
                Image(uiImage: UIImage(cgImage: intermediate.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
            }
            if let result = model.sequenceResult {
                Text("第二次点击后——检查是否出现 77").font(.subheadline.bold())
                Image(uiImage: UIImage(cgImage: result.image))
                    .resizable().scaledToFit().frame(maxHeight: 300).privacySensitive()
                Button("我看到了 0，然后是 7，然后是 77", action: model.confirmSequenceResult)
                    .buttonStyle(.borderedProminent)
                Text(model.sequence.userConfirmedZeroSevenSeventySeven
                     ? "已记录确认。发送 View report。"
                     : "只有确实发生该序列时才确认。仅画面变化不能证明出现了 77。")
                    .font(.caption)
            }
        }
    }
}
