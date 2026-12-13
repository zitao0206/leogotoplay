import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 素材区（V2.8.5：正方形 cell + 首帧缩略图 + 添加 / 单选多选删除）

    /// 素材区：本项目导入过的视频按正方形 cell 排列，默认窄列宽 128pt，最后一格是「添加视频」
    var mediaPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(T("素材"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                if !selectedMaterialIDs.isEmpty {
                    Button {
                        confirmDeleteSelectedMaterials()
                    } label: {
                        Label(T("删除"), systemImage: "trash")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Color.red.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(T("删除选中的素材（也可以按 Delete 键）"))
                }

                Spacer(minLength: 0)

                if isImporting {
                    Text(T("正在读取…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onHover { inside in
                // 标题栏里的“删除”按钮依赖素材选中态，按下时不能先清选中
                pointerTracker.isOverProtectedControl = inside
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: materialSide, maximum: materialSide), spacing: 12, alignment: .top)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(model.materials) { material in
                        materialCell(material)
                    }
                    addMaterialCell
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        // V6.52：素材区背景改成和下方时间轴 / 操作区同一个 canvas，
        // 原来这里是偏亮的 surface，两栏之间出现明显的横向色阶断层。
        .background(
            MacTheme.canvas
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
        )
        // V6.x：素材区直接接 Finder 拖进来的视频文件（以前只能点「添加视频」进系统选择框）
        .onDrop(of: [.fileURL], isTargeted: $isMaterialDropTargeted) { providers in
            handleMaterialFileDrop(providers)
        }
        .overlay { materialDropHint }
        .animation(.easeOut(duration: 0.12), value: isMaterialDropTargeted)
    }

    /// 拖文件悬停在素材区时的提示层
    @ViewBuilder
    var materialDropHint: some View {
        if isMaterialDropTargeted {
            ZStack {
                MacTheme.surface.opacity(0.78)
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 22, weight: .medium))
                    Text(T("松手导入到素材"))
                        .font(.callout.weight(.medium))
                }
                .foregroundStyle(MacTheme.accent)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        MacTheme.accent.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
                    .padding(4)
            )
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    var materialSide: CGFloat { 128 }

    func materialCell(_ material: MacProjectMaterial) -> some View {
        let picked = selectedMaterialIDs.contains(material.id)
        // 不用 Button：Button 会把鼠标按下攥在手里，拖拽起不来。点用 onTapGesture，拖用 onDrag
        return VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                materialThumbnail(material)
                    .frame(width: materialSide, height: materialSide)
                    .clipped()

                Text(material.duration.timecode)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .padding(6)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        picked ? MacTheme.accent : Color.white.opacity(0.08),
                        lineWidth: picked ? 2 : 1
                    )
            )

            Text(material.title)
                .font(.caption)
                .foregroundStyle(picked ? Color.white : Color.white.opacity(0.62))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .padding(2)
        .background(
            picked ? Color.white.opacity(0.06) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .onTapGesture {
            handleMaterialTap(material)
        }
        // 鼠标在 cell 上时，按下鼠标不清选中；离开 cell 后点其他区域才算「点外面」
        .onHover { inside in
            pointerTracker.isOverSelectableItem = inside
        }
        .contextMenu {
            if model.isSourceMissing(material.id) {
                Button(T("重新指定素材文件")) { relink(material) }
                Divider()
            }
            Button(T("删除"), role: .destructive) {
                delete([material.id])
            }
        }
        // V2.8.6：素材要靠拖进时间轴才会上轨道；⌘ 多选后可一次拖一组
        .onDrag {
            NSItemProvider(object: dragPayload(for: material) as NSString)
        }
        .help(model.isSourceMissing(material.id)
              ? T("这条素材读不到源文件；右键可重新指定，选中后可删除")
              : T("拖到时间轴添加；选中后按 Delete 键删除"))
    }

    /// 正方形首帧缩略图（取不到就显示占位图标；原文件不在就整块换成「媒体丢失」）
    @ViewBuilder
    func materialThumbnail(_ material: MacProjectMaterial) -> some View {
        if model.isSourceMissing(material.id) {
            MacMissingMedia(size: .compact)
        } else {
            ZStack {
                Color.white.opacity(0.06)
                if let image = model.materialThumbnails[material.id] {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.30))
                }
            }
        }
    }

    var addMaterialCell: some View {
        Button {
            addVideo()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                Text(T("添加视频"))
                    .font(.caption)
            }
            .foregroundStyle(MacTheme.accent)
            .frame(width: materialSide, height: materialSide)
            .background(
                MacTheme.accent.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(MacTheme.accent.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isImporting)
        .help(T("导入一条本地视频"))
    }

    /// V2.8.13：点 cell 只选这一个（一次只能选中一个视频）；点空白取消选中
    func handleMaterialTap(_ material: MacProjectMaterial) {
        // 素材与时间轴片段是互斥选中：点素材时先取消片段选中，避免两边同时高亮。
        model.isClipSelected = false
        // V6.x：缺源素材也必须能选中 —— 片源丢了不代表这条要留着，
        // 用户得能选中它按 Delete 清掉；重新指定改走右键菜单。
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.command) || flags.contains(.shift) {
            if selectedMaterialIDs.contains(material.id) {
                selectedMaterialIDs.remove(material.id)
            } else {
                selectedMaterialIDs.insert(material.id)
            }
            return
        }
        selectedMaterialIDs = [material.id]
    }

    /// 原文件被移走 / 沙盒丢了访问权时，让用户重新指一次同一条素材
    func relink(_ material: MacProjectMaterial) {
        let panel = NSOpenPanel()
        panel.title = T("重新指定素材文件")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .video, .audio, .mp3, .wav]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.relink(materialID: material.id, to: url) }
    }

    func confirmDeleteSelectedMaterials() {
        guard !selectedMaterialIDs.isEmpty else { return }
        deleteSelectedMaterials()
    }

    /// 删掉指定素材（右键菜单用：不依赖当前选中态）
    func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        selectedMaterialIDs.subtract(ids)
        model.removeMaterials(ids)
    }

    /// 删素材：从项目里移除，引用它的片段一起从时间轴消失
    func deleteSelectedMaterials() {
        let ids = selectedMaterialIDs
        guard !ids.isEmpty else { return }
        selectedMaterialIDs.removeAll()
        model.removeMaterials(ids)
    }
}
