import SwiftUI
import UIKit

public enum GenieTokens {
    public enum Colors {
        public static let bgBaseHex: UInt32 = 0x07070E
        public static let bgPanelHex: UInt32 = 0x0E0E1A
        public static let bgHubHex: UInt32 = 0x13151E
        public static let bgElevatedHex: UInt32 = 0x1A2231

        public static let bgBase = Color(hex: bgBaseHex)
        public static let bgPanel = Color(hex: bgPanelHex)
        public static let bgHub = Color(hex: bgHubHex)
        public static let bgElevated = Color(hex: bgElevatedHex)
        public static let bgGlass = Color(red: 14 / 255, green: 14 / 255, blue: 26 / 255, opacity: 0.72)
        public static let bgSmokedGlass = Color(red: 6 / 255, green: 9 / 255, blue: 20 / 255, opacity: 0.78)
        public static let bgHover = Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255, opacity: 0.08)
        public static let thumbnailBackdrop = Color(hex: 0x929292)

        public static let borderSubtle = Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255, opacity: 0.18)
        public static let borderBright = Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255, opacity: 0.45)
        public static let borderPopup = Color(red: 210 / 255, green: 225 / 255, blue: 255 / 255, opacity: 0.20)
        public static let borderOmniboxNeutral = Color(red: 156 / 255, green: 163 / 255, blue: 181 / 255, opacity: 0.34)
        public static let borderHoverPreview = Color.white.opacity(0.09)

        public static let popupGlassTop = Color(red: 26 / 255, green: 34 / 255, blue: 49 / 255, opacity: 0.78)
        public static let popupGlassBottom = Color(red: 10 / 255, green: 15 / 255, blue: 26 / 255, opacity: 0.72)
        public static let popupHighlight = Color.white.opacity(0.08)

        public static let bluePrimary = Color(hex: 0x3B82F6)
        public static let blueHover = Color(hex: 0x2563EB)
        public static let blueLight = Color(hex: 0x60A5FA)
        public static let blueSoft = Color(hex: 0x93C5FD)
        public static let violet = Color(hex: 0x7C3AED)
        public static let violetLight = Color(hex: 0xA78BFA)
        public static let cyanAmbient = Color(hex: 0x8DDCF5)
        public static let sweepHighlight = Color(hex: 0xE5F4FF)
        public static let sweepViolet = Color(hex: 0xC4B5FD)
        public static let miniPlayerProgress = Color(hex: 0x6C88CE)

        public static let textPrimary = Color(hex: 0xF8FAFC)
        public static let textSecondary = Color(hex: 0xE2E8F0)
        public static let textMuted = Color(hex: 0x64748B)
        public static let textDim = Color(hex: 0x334155)
        public static let textTitlebar = Color(hex: 0xA8B8CC)

        public static let statusOnline = Color(hex: 0x10B981)
        public static let statusOffline = Color(hex: 0x64748B)
        public static let statusConnecting = Color(hex: 0xF59E0B)
        public static let statusError = Color(hex: 0xEF4444)
    }

    public enum Viewport {
        public static let bgCenterHex: UInt32 = 0x0A0A18
        public static let bgEdgeHex: UInt32 = 0x050508
        public static let gridCellHex: UInt32 = 0x1E293B
        public static let gridSectionHex: UInt32 = 0x3B82F6

        public static let bgCenter = Color(hex: bgCenterHex)
        public static let bgEdge = Color(hex: bgEdgeHex)
        public static let gridCell = Color(hex: gridCellHex)
        public static let gridSection = Color(hex: gridSectionHex)
    }

    public enum Radius {
        public static let sm: CGFloat = 8
        public static let row: CGFloat = 11
        public static let drawer: CGFloat = 12
        public static let md: CGFloat = 14
        public static let popup: CGFloat = 16
        public static let lg: CGFloat = 20
        public static let omnibox: CGFloat = 22
        public static let modal: CGFloat = 24
        public static let pill: CGFloat = 9999
    }

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 24
        public static let xl: CGFloat = 32
    }

    public enum Layout {
        public static let drawerWidth: CGFloat = 288
        public static let minTouchTarget: CGFloat = 44
        public static let omniboxMaxWidth: CGFloat = 640
    }

    public enum Typography {
        public static func wordmark(size: CGFloat) -> Font {
            if UIFont(name: "Inter-ExtraBold", size: size) != nil {
                return .custom("Inter-ExtraBold", size: size)
            }
            return .system(size: size, weight: .heavy, design: .default)
        }
    }
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, opacity: opacity)
    }

    init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

public extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    convenience init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(hex: value)
    }
}
