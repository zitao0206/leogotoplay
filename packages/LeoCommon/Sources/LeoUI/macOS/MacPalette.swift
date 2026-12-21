#if os(macOS)
import SwiftUI

public enum MacPalette {
    // sRGB #0D0D0F / #1E1E1E
    public static let canvas = Color(.sRGB, red: 13/255, green: 13/255, blue: 15/255)
    public static let surface = Color(.sRGB, red: 30/255, green: 30/255, blue: 30/255)
    public static let surfaceElevated = Color(.sRGB, red: 44/255, green: 44/255, blue: 44/255)
}
#endif
