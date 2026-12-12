import Foundation

/// macOS AVFoundation 只认 `hvc1` 封装的 HEVC，遇到同样合法、但参数集允许内嵌的
/// `hev1` 时会直接报「找不到解码器」（-12906），抽帧与图片生成全部失败。
///
/// 这里只在文件里做一处最小改动：找到视频轨 stsd 中的 `hev1` sample entry，
/// 确认它自带 `hvcC` 参数集后，把 sample entry 的 4CC 改成 `hvc1`。视频数据一个字节不动。
public enum HEVCSampleEntryNormalizer {
    /// 原地把 `hev1` 规范化为 `hvc1`；文件不需要改 / 改不了时返回 false。
    @discardableResult
    public static func normalize(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forUpdating: url) else { return false }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(), fileSize > 0 else { return false }

        // 顶层找 moov
        guard let moov = findBox(in: handle, type: "moov", from: 0, to: UInt64(fileSize)) else {
            return false
        }
        var patched = false
        for trak in boxes(in: handle, type: "trak", from: moov.start + 8, to: moov.end) {
            guard let mdia = findBox(in: handle, type: "mdia", from: trak.start + 8, to: trak.end),
                  let minf = findBox(in: handle, type: "minf", from: mdia.start + 8, to: mdia.end),
                  let stbl = findBox(in: handle, type: "stbl", from: minf.start + 8, to: minf.end),
                  let stsd = findBox(in: handle, type: "stsd", from: stbl.start + 8, to: stbl.end)
            else { continue }

            // stsd: fullbox 4 字节 + entry_count 4 字节
            let entriesStart = stsd.start + 8 + 8
            for entry in boxes(in: handle, type: nil, from: entriesStart, to: stsd.end) {
                guard let type = readFourCC(handle, at: entry.start + 4), type == "hev1" else { continue }
                // VisualSampleEntry 固定头 78 字节，其后是 hvcC 等子 box
                let childStart = entry.start + 8 + 78
                guard childStart < entry.end,
                      findBox(in: handle, type: "hvcC", from: childStart, to: entry.end) != nil,
                      let hvc1 = "hvc1".data(using: .ascii) else { continue }
                handle.seek(toFileOffset: entry.start + 4)
                handle.write(hvc1)
                patched = true
            }
        }
        if patched { try? handle.synchronize() }
        return patched
    }

    /// 只读检查：这个文件是否是 macOS 解不了的 `hev1`（需要复制一份再规范化）。
    public static func needsNormalization(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize > 0,
              let moov = findBox(in: handle, type: "moov", from: 0, to: UInt64(fileSize))
        else { return false }
        for trak in boxes(in: handle, type: "trak", from: moov.start + 8, to: moov.end) {
            guard let mdia = findBox(in: handle, type: "mdia", from: trak.start + 8, to: trak.end),
                  let minf = findBox(in: handle, type: "minf", from: mdia.start + 8, to: mdia.end),
                  let stbl = findBox(in: handle, type: "stbl", from: minf.start + 8, to: minf.end),
                  let stsd = findBox(in: handle, type: "stsd", from: stbl.start + 8, to: stbl.end)
            else { continue }
            let entriesStart = stsd.start + 8 + 8
            for entry in boxes(in: handle, type: nil, from: entriesStart, to: stsd.end) {
                guard readFourCC(handle, at: entry.start + 4) == "hev1" else { continue }
                let childStart = entry.start + 8 + 78
                if childStart < entry.end,
                   findBox(in: handle, type: "hvcC", from: childStart, to: entry.end) != nil {
                    return true
                }
            }
        }
        return false
    }

    /// 需要临时播一个 `hev1` 文件时用：复制到临时目录并规范化，播放完可交给系统清理。
    public static func normalizedCopy(of url: URL) -> URL? {
        guard needsNormalization(at: url) else { return nil }
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeoCool-hevc-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            if normalize(at: dest) { return dest }
            try? FileManager.default.removeItem(at: dest)
        } catch {
            try? FileManager.default.removeItem(at: dest)
        }
        return nil
    }

    // MARK: - 极简 MP4 box 读取

    private struct Box {
        let type: String
        let start: UInt64
        let end: UInt64
        let headerSize: UInt64
    }

    private static func boxes(in handle: FileHandle, type: String?, from start: UInt64, to end: UInt64) -> [Box] {
        var result: [Box] = []
        var cursor = start
        while cursor + 8 <= end {
            handle.seek(toFileOffset: cursor)
            let head = handle.readData(ofLength: 8)
            guard head.count == 8 else { break }
            var size = UInt64(head[0]) << 24 | UInt64(head[1]) << 16 | UInt64(head[2]) << 8 | UInt64(head[3])
            let fourcc = String(data: head.subdata(in: 4..<8), encoding: .ascii) ?? ""
            var headerSize: UInt64 = 8
            if size == 1 {
                handle.seek(toFileOffset: cursor + 8)
                let wide = handle.readData(ofLength: 8)
                guard wide.count == 8 else { break }
                size = wide.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                headerSize = 16
            } else if size == 0 {
                size = end - cursor
            }
            guard size >= headerSize, cursor + size <= end else { break }
            let box = Box(type: fourcc, start: cursor, end: cursor + size, headerSize: headerSize)
            if let type, box.type != type {
                cursor += size
                continue
            }
            if type != nil {
                result.append(box)
            } else {
                result.append(box)
            }
            cursor += size
        }
        return result
    }

    private static func findBox(in handle: FileHandle, type: String, from start: UInt64, to end: UInt64) -> Box? {
        var cursor = start
        while cursor + 8 <= end {
            handle.seek(toFileOffset: cursor)
            let head = handle.readData(ofLength: 8)
            guard head.count == 8 else { return nil }
            var size = UInt64(head[0]) << 24 | UInt64(head[1]) << 16 | UInt64(head[2]) << 8 | UInt64(head[3])
            let fourcc = String(data: head.subdata(in: 4..<8), encoding: .ascii) ?? ""
            var headerSize: UInt64 = 8
            if size == 1 {
                handle.seek(toFileOffset: cursor + 8)
                let wide = handle.readData(ofLength: 8)
                guard wide.count == 8 else { return nil }
                size = wide.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                headerSize = 16
            } else if size == 0 {
                size = end - cursor
            }
            guard size >= headerSize, cursor + size <= end else { return nil }
            if fourcc == type {
                return Box(type: fourcc, start: cursor, end: cursor + size, headerSize: headerSize)
            }
            cursor += size
        }
        return nil
    }

    private static func readFourCC(_ handle: FileHandle, at offset: UInt64) -> String? {
        handle.seek(toFileOffset: offset)
        let data = handle.readData(ofLength: 4)
        guard data.count == 4 else { return nil }
        return String(data: data, encoding: .ascii)
    }
}
