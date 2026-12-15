import Foundation

// MARK: - 视频来源

public enum VideoSource: String, Codable, CaseIterable {
    case photos
    case files
    case editor
    case unknown

    public var displayName: String {
        switch self {
        case .photos: return "相册"
        case .files: return "文件"
        case .editor: return "剪辑导出"
        case .unknown: return "本地"
        }
    }
}

// MARK: - 视频 / 文件夹

/// 视频库中的一个视频。文件实际保存在沙盒的 Media 目录下。
public struct VideoItem: Identifiable, Codable, Hashable {
    public let id: UUID
    public var title: String
    /// 物理文件名（含扩展名）
    public var fileName: String
    /// 相对视频库根目录的路径，例如 `旅行/日本/东京.mp4`。
    /// 「文档即库」布局（iOS）下用它定位文件，`nil` 表示老布局里 Media 下的平铺文件。
    public var relativePath: String?
    /// 所属文件夹；nil 表示「未分类」
    public var folderID: UUID?
    /// 时长（秒）
    public var duration: Double
    /// 文件大小（字节）
    public var fileSize: Int64
    public var createdAt: Date
    public var modifiedAt: Date
    public var source: VideoSource
    public var thumbnailName: String?
    public var isFavorite: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        fileName: String,
        relativePath: String? = nil,
        folderID: UUID? = nil,
        duration: Double = 0,
        fileSize: Int64 = 0,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        source: VideoSource = .unknown,
        thumbnailName: String? = nil,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.relativePath = relativePath
        self.folderID = folderID
        self.duration = duration
        self.fileSize = fileSize
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.source = source
        self.thumbnailName = thumbnailName
        self.isFavorite = isFavorite
    }

    /// 音频文件（MP3 等）：能入库、能播放，但没有可剪辑的画面，库里不提供「编辑」
    public var isAudio: Bool {
        Self.isAudioFileName(fileName)
    }

    public static func isAudioFileName(_ fileName: String) -> Bool {
        audioFileExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }

    public static let audioFileExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "opus", "caf",
    ]

    public var fileURL: URL {
        let store = VideoFileStore.shared
        if let relativePath, !relativePath.isEmpty {
            return store.libraryFileURL(relativePath: relativePath)
        }
        return store.videoURL(for: fileName)
    }

    /// 列表展示名：标题 + 真实扩展名，例如「旅行视频.mp4」。
    public var displayNameWithExtension: String {
        let ext = (fileName as NSString).pathExtension
        return ext.isEmpty ? title : "\(title).\(ext)"
    }
}

/// 视频库文件夹。V1.0.3 起支持嵌套：`parentID == nil` 为根目录文件夹。
public struct VideoFolder: Identifiable, Codable, Hashable {
    public let id: UUID
    public var name: String
    /// 上级文件夹；nil 表示位于视频库根目录。
    public var parentID: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        parentID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 视频库落盘快照（单个 JSON，简单可靠，后续可替换为 SQLite / Core Data）。
public struct LibrarySnapshot: Codable {
    public var folders: [VideoFolder]
    public var videos: [VideoItem]

    public init(folders: [VideoFolder], videos: [VideoItem]) {
        self.folders = folders
        self.videos = videos
    }
}

// MARK: - 账号

/// 账号信息（真实项目可替换为服务端返回的模型）。
public struct UserAccount: Identifiable, Codable, Hashable {
    public let id: UUID
    public var nickname: String
    public var email: String
    public var createdAt: Date

    public init(id: UUID, nickname: String, email: String, createdAt: Date) {
        self.id = id
        self.nickname = nickname
        self.email = email
        self.createdAt = createdAt
    }

    public var initial: String {
        let trimmed = nickname.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "L" : String(trimmed.prefix(1)).uppercased()
    }
}

/// 登录态：token + 用户信息。
public struct AuthSession: Codable, Hashable {
    public var token: String
    public var user: UserAccount
    public var issuedAt: Date

    public init(token: String, user: UserAccount, issuedAt: Date) {
        self.token = token
        self.user = user
        self.issuedAt = issuedAt
    }
}

public enum AuthError: LocalizedError {
    case invalidEmail
    case passwordTooShort
    case emailTaken
    case accountNotFound
    case wrongPassword

    public var errorDescription: String? {
        switch self {
        case .invalidEmail: return "请输入有效的邮箱地址"
        case .passwordTooShort: return "密码至少需要 6 位"
        case .emailTaken: return "该邮箱已经注册过了"
        case .accountNotFound: return "账号不存在，请先注册"
        case .wrongPassword: return "密码不正确"
        }
    }
}
