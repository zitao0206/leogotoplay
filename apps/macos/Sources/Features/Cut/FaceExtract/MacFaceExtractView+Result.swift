import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import Vision

extension MacFaceExtractView {
    // MARK: 结果页

    func resultScreen(_ result: MacFaceExtractResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("提取完成"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(isExporting ? T("导出中…") : (exportedCount != nil ? T("已导出") : T("导出到文件夹…"))) {
                            // V6.9：导出是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            export(result)
                        }
                        .buttonStyle(MacAccentButtonStyle())
                        .disabled(isExporting || exportedCount != nil)
                        Button(T("关闭")) { onClose() }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "person.2", text: T("共 {1} 张", result.faces.count))
                infoChip(icon: "clock", text: T("时长 {1}", result.duration.timecode))
                infoChip(icon: "square.grid.3x3", text: T("3:4 裁切"))
                Spacer()
                Button(T("再提一次")) {
                    self.result = nil
                    exportedCount = nil
                    fileURL = nil
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5),
                    spacing: 10
                ) {
                    ForEach(result.faces) { face in
                        Button {
                            previewFace = face
                        } label: {
                            Rectangle()
                                .fill(Color.black.opacity(0.3))
                                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                                .overlay {
                                    Image(nsImage: face.image)
                                        .resizable()
                                        .scaledToFill()
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(alignment: .bottomLeading) {
                                    Text(face.time.timecode)
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .padding(6)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(T("单击看大图"))
                    }
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 24)
            }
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

    func previewOverlay(_ face: MacExtractedFace) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(nsImage: face.image)
                .resizable()
                .scaledToFit()
                .padding(24)
            VStack {
                HStack {
                    Spacer()
                    Button {
                        previewFace = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 16)
                    .padding(.top, 12)
                }
                Spacer()
                Text(face.time.timecode)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.bottom, 20)
            }
        }
    }
}
