import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

extension MacCutView {
    // MARK: - 最近编辑

    var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(T("最近编辑"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(T("{1} 个项目", projects.count))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.45))
            }

            if projects.isEmpty {
                MacEmptyStateView(
                    symbol: "film",
                    title: T("还没有编辑过的项目"),
                    message: T("点上面的「开始编辑」，把素材拖进时间轴，剪完就会留在这里。")
                )
                .frame(height: 200)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(MacTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MacTheme.inkStroke, lineWidth: 1)
                )
            } else {
                // V6.11：缩略图 + 项目名 + 段数/时长，名字放在图下面，不会再被裁成「-2 (06)」
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 10, alignment: .top)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(projects) { project in
                        MacRecentProjectCard(
                            project: project,
                            onOpen: { open(project) },
                            onDelete: { delete(project) },
                            onRename: { beginRename(project) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
