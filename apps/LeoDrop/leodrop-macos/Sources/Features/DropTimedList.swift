import LeogotoDropKit
import SwiftUI

/// 定时信箱：只有存在密封条目时才在目录树里出现。
///
/// 密封期放在池外的 `.timed/`，Finder 默认看不见。到点由 Mac 端 move 进池。
struct DropTimedList: View {
    @EnvironmentObject private var state: DropAppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.system(size: 11))
                    .foregroundStyle(DropTheme.accent)
                Text(DropL("提前传，到点才揭示。密封期放在 ~/LeoDrop/.timed/，Finder 里看不见。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            if state.timed.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text(DropL("没有密封中的投递"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(DropL("投递时选一个时间，文件会先放在池外，到点才出现在池子里。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.timed.items) { item in
                            HStack(spacing: 8) {
                                Image(systemName: "lock.doc")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DropTheme.accent)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                    Text(DropL("揭示于 %@ → %@", item.revealText, DropFormat.path(item.relativePath)))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(DropL("取消")) {
                                    state.timed.cancel(item)
                                }
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                        }
                    }
                }
                Text(DropL("锁屏或关机期间到点的，下次开机补做，但不再补发通知。"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.02))
            }
        }
    }
}
