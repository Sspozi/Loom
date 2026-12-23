import Foundation

package enum LoomNativeMaterial: Equatable {
    case blur(withinWindow: Bool)
    case glass(cornerRadius: CGFloat)
}

package struct LoomBackdropFilters: Equatable {
    package private(set) var blur: Float = 0
    package private(set) var saturation: Float = 1
    package private(set) var brightness: Float = 0

    package init?<Filter>(_ filters: [Filter], name: (Filter) -> String?, value: (Filter, String) -> Float?) {
        guard !filters.isEmpty else { return nil }
        for filter in filters {
            switch name(filter) {
            case "CIGaussianBlur":
                blur = value(filter, "inputRadius") ?? 0
            case "CIColorControls":
                saturation = value(filter, "inputSaturation") ?? 0
                brightness = value(filter, "inputBrightness") ?? 0
            default:
                continue
            }
        }
    }
}
