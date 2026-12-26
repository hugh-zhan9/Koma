import Foundation

public enum PhotoFrameStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case galleryMat
    case leicaPlate
    case polaroid
    case dateStamp

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "无相框"
        case .galleryMat: return "画廊留白"
        case .leicaPlate: return "参数铭牌"
        case .polaroid: return "拍立得"
        case .dateStamp: return "日期水印"
        }
    }

    public var shortLabel: String {
        switch self {
        case .none: return "NONE"
        case .galleryMat: return "MAT"
        case .leicaPlate: return "EXIF"
        case .polaroid: return "INST"
        case .dateStamp: return "DATE"
        }
    }
}

public struct FrameOptions: Codable, Sendable, Hashable {
    public var style: PhotoFrameStyle
    public var darkSurface: Bool
    public var showDeviceModel: Bool
    public var showRecipeBadge: Bool
    public var showExifParams: Bool
    public var showDateStamp: Bool
    public var customCaption: String

    public init(
        style: PhotoFrameStyle = .none,
        darkSurface: Bool = false,
        showDeviceModel: Bool = true,
        showRecipeBadge: Bool = true,
        showExifParams: Bool = true,
        showDateStamp: Bool = false,
        customCaption: String = ""
    ) {
        self.style = style
        self.darkSurface = darkSurface
        self.showDeviceModel = showDeviceModel
        self.showRecipeBadge = showRecipeBadge
        self.showExifParams = showExifParams
        self.showDateStamp = showDateStamp
        self.customCaption = customCaption
    }

    public static let none = FrameOptions(style: .none)
}
