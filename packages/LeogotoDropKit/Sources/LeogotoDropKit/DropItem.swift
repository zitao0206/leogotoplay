import Foundation

/// 池子里的一件素材。文件本体由 `DropStore` 复制到 LeoDrop 自己的目录，
/// 这条记录只保存展示信息和相对文件名，不依赖外部原文件是否还在。
public struct DropItem: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case video
        case audio
        case image
        case document
        case other

        public var systemImage: String {
            switch self {
            case .video: return "film"
            case .audio: return "waveform"
            case .image: return "photo"
            case .document: return "doc.text"
            case .other: return "square.stack.3d.up"
            }
        }

        public static func from(fileExtension ext: String) -> Kind {
            switch ext.lowercased() {
            case "mp4", "mov", "m4v", "avi", "mkv", "webm", "hevc":
                return .video
            case "mp3", "m4a", "aac", "wav", "aiff", "flac", "ogg":
                return .audio
            case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff":
                return .image
            case "pdf", "txt", "md", "rtf", "doc", "docx", "csv", "json":
                return .document
            default:
                return .other
            }
        }
    }

    public let id: UUID
    public var title: String
    public let fileName: String
    public let kind: Kind
    public let byteCount: Int64
    public let addedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        fileName: String,
        kind: Kind,
        byteCount: Int64,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.kind = kind
        self.byteCount = byteCount
        self.addedAt = addedAt
    }
}
