import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

extension MacFaceMaskView {
    // MARK: 结果页

    func resultScreen(_ result: MacFaceMaskResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("打码完成"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(isSaving ? T("保存中…") : T("导出到 Library")) {
                            // V6.9：存入视频库是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            saveToLibrary(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving || isExporting)
                        Button(isExporting ? T("导出中…") : T("导出到文件夹")) {
                            // V6.9：另存为同样属于「拿走结果」，一并门禁
                            guard requireSubscription($showProAlert) else { return }
                            exportCopy(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving || isExporting)
                        Button(T("关闭")) { closeCleanup(result) }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "person.crop.circle", text: T("检测到 {1} 个人", result.faceCount))
                infoChip(icon: "clock", text: T("时长 {1}", result.duration.timecode))
                infoChip(icon: "paintbrush", text: result.style.title)
                Spacer()
                Button(T("再打一次")) {
                    // 先把上一轮临时成片删掉，再回到选片页
                    try? FileManager.default.removeItem(at: result.url)
                    self.result = nil
                    // 视频留着：再打一次通常就是同一条片子换个样式，不必重新选片
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            MacMaskPreview(url: result.url)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 16)
        }
    }

    func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.semibold))
            Text(text).font(.caption2)
        }
        .foregroundStyle(Color.white.opacity(0.6))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
    }
}
