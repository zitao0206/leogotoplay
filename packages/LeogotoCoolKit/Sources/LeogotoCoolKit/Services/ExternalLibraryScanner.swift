import Foundation

/// 扫描沙盒文档目录里「用户从外部放进来」的视频。
///
/// 视频库不是扫盘得来的：列表完全由 `library.json` 索引驱动，文件只有落在
/// `Documents/LeoCool/Media` 并且有索引条目才会出现。所以用爱思助手 / 文件 App
/// 往 Documents（或它下面的任意目录）里丢一个视频，App 是看不到的 —— 这个扫描器
/// 就是那条「外部文件 → 视频库」的通路：把外部视频找出来，交给 `LibraryStore`
/// 收编进 Media，并按所在目录自动建出对应的文件夹层级。
public struct ExternalLibraryScanner {
    /// 只认 AVFoundation 能读的容器；真读不出来的一律在导入时被拒，这里只做初筛。
    /// 音频也走这条通路（mp3 / m4a 等：只有音轨、没有画面），入库后按音频条目编辑。
    public static let videoExtensions: Set<String> = Set([
        "mp4", "mov", "m4v", "3gp", "avi", "mkv", "mpg", "mpeg", "ts", "webm", "flv", "wmv"
    ]).union(VideoItem.audioFileExtensions)

    /// 扫到的一个外部视频：文件位置 + 它相对扫描根的目录层级（用来建库里的文件夹）。
    public struct FoundVideo {
        public let url: URL
        /// 例如 `["旅行", "日本"]`；直接放在根目录下时为空数组
        public let folderPath: [String]

        public init(url: URL, folderPath: [String]) {
            self.url = url
            self.folderPath = folderPath
        }
    }

    /// 递归收集 `root` 下的视频文件。
    /// - Parameters:
    ///   - root: 扫描根目录（iOS 传沙盒 Documents）。
    ///   - excluding: 不能当作用户目录处理的路径 —— 视频库自己的 `LeoCool`（Media / Thumbnails /
    ///     Drafts / library.json 都在里面）。扫描根本身也会被自动排除。
    ///   - minimumAge: 最近这么多秒内改动过的文件先跳过。爱思助手 / 文件 App 拷大文件要一会儿，
    ///     拷到一半就被搬走会得到半个文件，等它写稳了下一轮再收。
    ///   - inboxFolderName: 系统「拷贝到本 App」的落点目录，算作根目录下的文件（不建同名文件夹）。
    public static func collectVideoFiles(
        root: URL,
        excluding: [URL] = [],
        minimumAge: TimeInterval = 3,
        inboxFolderName: String = "Inbox"
    ) -> [FoundVideo] {
        let fm = FileManager.default
        // 一律解掉符号链接再比路径：/tmp 和 /private/tmp 这类别名不统一，
        // 后面按前缀切目录层级会切不干净（外部目录会整个连带 /private/tmp 塞进文件夹名）
        let rootURL = root.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = rootURL.path
        let excludedPaths = Set(
            ([rootURL] + excluding).map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
        )
        // 隐藏目录里是系统的垃圾：.Trash、.DS_Store 之类，没必要进去
        let resourceKeys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        let now = Date()
        var results: [FoundVideo] = []

        for case let url as URL in enumerator {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard !excludedPaths.contains(path) else {
                enumerator.skipDescendants()
                continue
            }
            // 只处理库目录之外的东西：库自己的目录在 excluding 里，这里再兜一层
            guard path.hasPrefix(rootPath + "/") else { continue }

            let values = try? url.resourceValues(forKeys: Set(resourceKeys))
            if values?.isDirectory == true { continue }
            guard values?.isRegularFile == true else { continue }
            guard videoExtensions.contains(url.pathExtension.lowercased()) else { continue }

            if let modified = values?.contentModificationDate, now.timeIntervalSince(modified) < minimumAge {
                continue
            }

            var components = url.deletingLastPathComponent()
                .standardizedFileURL.resolvingSymlinksInPath().pathComponents
            var rootComponents = rootURL.pathComponents
            // 去掉共同前缀，剩下的才是相对目录
            while let first = components.first, let firstRoot = rootComponents.first, first == firstRoot {
                components.removeFirst()
                rootComponents.removeFirst()
            }
            if components.first == inboxFolderName {
                components.removeFirst()
            }

            results.append(FoundVideo(url: url, folderPath: components))
        }

        // 目录顺序固定下来，导入顺序、建文件夹顺序就可复现
        return results.sorted { $0.url.path < $1.url.path }
    }
}
