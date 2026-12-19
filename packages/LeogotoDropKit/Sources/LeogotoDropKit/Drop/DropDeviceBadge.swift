import CryptoKit
import Foundation
import SwiftUI

/// 一台设备在列表里的「长相」：短设备码 + 稳定的颜色和图形。
///
/// 全部由 App 自己生成的随机 deviceID 派生，不读硬件标识；同一台设备每次算出来都一样，
/// 换设备就换一套。这样在一堆同名「iPhone」里也能一眼认出是哪一台：
/// - `code`：4 位大写字母数字，去掉 I/L/O/U，不会拼出词，也不会把 0/O、1/I 看错；
/// - `cells`：5×5 左右对称的格子图，15 个独立格子，比单色更耐看；
/// - `hue`：由同一个哈希取色，颜色和图形绑定，不会两个设备撞成同款。
public enum DropDeviceBadge {
    /// 32 个易认字符：没有 I、L、O、U，减少误读。
    static let alphabet: [Character] = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")

    static func digest(for deviceID: String) -> [UInt8] {
        let key = deviceID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array(SHA256.hash(data: Data(key.utf8)))
    }

    /// 设备码。默认 4 位（32⁴ ≈ 100 万种），同一局域网里够用。
    public static func code(for deviceID: String, length: Int = 4) -> String {
        let bytes = digest(for: deviceID)
        let count = max(1, min(length, 12))
        var text = ""
        for index in 0..<count {
            text.append(alphabet[Int(bytes[index]) % alphabet.count])
        }
        return text
    }

    /// 0…1 的稳定色相。
    public static func hue(for deviceID: String) -> Double {
        Double(digest(for: deviceID)[20]) / 255
    }

    /// 25 个格子（5×5），左右镜像。
    public static func cells(for deviceID: String) -> [Bool] {
        let bytes = digest(for: deviceID)
        var flags = [Bool](repeating: false, count: 15)
        for index in 0..<15 { flags[index] = bytes[index] & 0x01 == 1 }
        var grid = [Bool](repeating: false, count: 25)
        for row in 0..<5 {
            for column in 0..<3 {
                let value = flags[row * 3 + column]
                grid[row * 5 + column] = value
                grid[row * 5 + (4 - column)] = value
            }
        }
        return grid
    }
}

/// 列表里那枚设备头像：派生色底 + 5×5 图形，右下角可选一个机型小图标。
public struct DropDeviceBadgeView: View {
    /// App 主题珊瑚橙（iOS/mac 两端 DropTheme.accent 同一支：#FF5C3D）。
    public static let typeAccent = Color(.sRGB, red: 1.0, green: 0.361, blue: 0.239, opacity: 1)

    public let deviceID: String
    public var size: CGFloat
    public var symbol: String?

    public init(deviceID: String, size: CGFloat = 42, symbol: String? = nil) {
        self.deviceID = deviceID
        self.size = size
        self.symbol = symbol
    }

    public var body: some View {
        let tint = Color(hue: DropDeviceBadge.hue(for: deviceID), saturation: 0.62, brightness: 0.95)
        let cells = DropDeviceBadge.cells(for: deviceID)
        let cell = size * 0.112
        let gap = size * 0.042

        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.opacity(0.14))
            .frame(width: size, height: size)
            .overlay(
                VStack(spacing: gap) {
                    ForEach(0..<5, id: \.self) { row in
                        HStack(spacing: gap) {
                            ForEach(0..<5, id: \.self) { column in
                                RoundedRectangle(cornerRadius: cell * 0.18, style: .continuous)
                                    .fill(cells[row * 5 + column] ? tint : Color.clear)
                                    .frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            )
            .overlay(alignment: .bottomTrailing) {
                if let symbol {
                    // 设备类型小标：尺寸比首版放大 1.5 倍，颜色统一用主题珊瑚橙，不再跟着设备色相走。
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.255, weight: .semibold))
                        .foregroundStyle(Self.typeAccent)
                        .frame(width: size * 0.45, height: size * 0.45)
                        .background(
                            Circle()
                                .fill(Color(white: 0.1))
                                .overlay(
                                    Circle().strokeBorder(Self.typeAccent.opacity(0.7), lineWidth: 0.75)
                                )
                        )
                        .padding(size * 0.028)
                }
            }
            .accessibilityHidden(true)
    }
}
