import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 导出参数说明（V2.9.2）

enum ExportHelpTopic: String, Identifiable {
    case resolution
    case frameRate
    case bitrate
    case codec
    case format
    case audioFormat
    case audioBitrate
    case audioSampleRate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resolution: return T("分辨率")
        case .frameRate: return T("帧率（fps）")
        case .bitrate: return T("视频码率")
        case .codec: return T("视频编码")
        case .format: return T("视频格式")
        case .audioFormat: return T("音频格式")
        case .audioBitrate: return T("音频比特率")
        case .audioSampleRate: return T("音频采样率")
        }
    }

    var summary: String {
        switch self {
        case .resolution: return T("画面尺寸，决定清晰度的上限和文件大小")
        case .frameRate: return T("每秒画多少张，影响动作流畅度")
        case .bitrate: return T("每秒给多少数据，影响清晰度和文件大小")
        case .codec: return T("画面用什么算法压缩，决定通用性和体积")
        case .format: return T("封装容器，决定哪些平台和软件认它")
        case .audioFormat: return T("声音存成什么文件，决定通用性和可编辑性")
        case .audioBitrate: return T("每秒给声音多少数据，决定音质和文件大小")
        case .audioSampleRate: return T("每秒采样多少次，决定能保留多高的声音")
        }
    }

    var body: String {
        switch self {
        case .resolution:
            return T("""
            输出画面的像素尺寸（宽×高），是清晰度的天花板。
            · 只能缩不能提：放大会靠插值补像素，画面只会更软，不会更清晰；选比源大的档位没有意义。
            · 体积大致随像素数线性涨：1080p 的面积是 720p 的 2.25 倍。
            · 取舍：要存档或留剪辑余量选「原始」或 1080p；只发社交平台，720p 也够。
            """)
        case .frameRate:
            return T("""
            一秒记录多少张画面，管的是动作顺不顺，不管清晰度。
            · 提高帧率不会直接把文件变大：码率固定时帧率翻倍，每帧分到的数据减半，快速运动处更容易糊。
            · 只能往下选：不插帧，选比源片更高的档位没有实际意义。
            · 取舍：社交发布 30 一般够用；运动、游戏、要做慢动作才需要 60。
            """)
        case .codec:
            return T("""
            画面用什么算法压缩，决定「发给谁都认」还是「更省空间」。
            · H.264：最通用的压缩方式，几乎所有设备、浏览器、剪辑软件和社交平台都直接认，发给别人最保险。
            · HEVC（H.265）：更高效的压缩方式，同画质下码率大约只要 H.264 的 70%，更节省存储空间；老设备、部分网页播放器可能不认。
            · 「原始」档不重编码，这一项不生效，导出编码跟源片一致。
            """)
        case .format:
            return T("""
            封装容器，决定文件外面那层"壳"，画面编码由上面的「编码」决定，两者是两件事。
            · MP4：通用性最好，微信、抖音、B 站、网页、Windows 播放器都直接认，也能装 HEVC。
            · MOV：苹果生态顺手，Final Cut / QuickTime 更友好，但部分平台或网页不认。
            · 需要上传或发给别人，选 MP4；只在 Mac 上留着继续剪，MOV 更顺。
            """)
        case .audioFormat:
            return T("""
            声音文件的封装格式，编码统一是 AAC。
            · M4A：MP4 容器，苹果和各大平台都认，体积小、兼容性好，剪映、Final Cut、手机和网页都能直接放；和视频一起分发时选它。
            · AAC：裸 AAC，ADTS 封装，文件后缀是 .aac，不少音频工具、播放器和语音平台直接认，适合单独提取音轨或喂给其他软件。
            · 两者音质和码率一致，只是容器不同；拿不准就选 M4A。
            """)
        case .audioBitrate:
            return T("""
            一秒允许编码器为声音写多少数据，直接决定音质和文件大小。
            · 体积 = 比特率 × 时长 ÷ 8，128 kbps 一小时大约 55 MB。
            · 128 kbps：人声、口播、日常分享够用，最省空间。
            · 192–256 kbps：音乐、环境声更饱满，推荐默认档。
            · 320 kbps：接近 CD 的听感，但再往上提升已经很难听出差别。
            · 源片本身码率很低时，选更高档也不会凭空变清晰。
            """)
        case .audioSampleRate:
            return T("""
            每秒对声音采样多少次，决定能保留多高的频率上限。
            · 44100 Hz 是音乐、CD 和大多数平台的标准，通用性最好。
            · 48000 Hz 常见于视频拍摄和影视制作，和视频素材同档时不用重采样。
            · 采样率只能尽量保留，不能提：源片是 44.1k 时选 48k 只是插值补点，不会多出细节。
            """)
        case .bitrate:
            return T("""
            一秒允许编码器写多少数据，同时决定清晰度和文件大小。
            · 体积 = 码率 × 时长 ÷ 8，码率翻倍，文件就翻倍。
            · 推荐档：按源片码率 × 目标像素比例折算，并且不超过源片码率。
            · 更低（0.6×）更省空间，细节略减；更高（1.6×）细节更足，但超过源片码率也不会真的变清晰；自定义直接填 Mbps。
            · 码率给太少时，运动段和大面积纹理先出块、发糊。
            """)
        }
    }
}

/// 每行一个问号按钮，自己持有 popover 状态：
/// 早前四个按钮共用同一个 `helpTopic`，SwiftUI 会同时弹出四个 popover（三个错位的小窗叠在卡片上）
struct ExportHelpButton: View {
    let topic: ExportHelpTopic
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.42))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            ExportHelpCard(topic: topic)
        }
    }
}

struct ExportHelpCard: View {
    let topic: ExportHelpTopic

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(topic.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            Text(topic.body)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.72))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(MacTheme.surface)
    }
}
