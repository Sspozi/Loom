import LoomCore

struct LoomMaterialKey: Hashable {
    let material: Int
    let dark: Bool
    let reduced: Bool
    let inactive: Bool
    let behindWindow: Bool

    init(material: Int, dark: Bool, reduced: Bool, inactive: Bool = false, behindWindow: Bool = false) {
        self.material = material
        self.dark = dark
        self.reduced = reduced
        self.inactive = inactive
        self.behindWindow = behindWindow
    }

    var keepsWholeView: Bool { LoomMaterialTemplatePlan.keepsWholeView(inactive: inactive, behindWindow: behindWindow, isFull: LoomMaterialTemplates.isFull(material)) }

    func with(inactive: Bool) -> LoomMaterialKey {
        LoomMaterialKey(material: material, dark: dark, reduced: reduced, inactive: inactive, behindWindow: behindWindow)
    }

    var withinWindow: LoomMaterialKey {
        LoomMaterialKey(material: material, dark: dark, reduced: reduced, inactive: inactive)
    }

    func firstAvailable<Template>(_ template: (LoomMaterialKey) -> Template?) -> Template? {
        for attempt in LoomMaterialTemplatePlan.cloneAttempts(inactive: inactive, behindWindow: behindWindow) {
            switch attempt {
            case .exact:
                if let found = template(self) { return found }
            case .activeVariant:
                if let found = template(with(inactive: false)) { return found }
            case .withinWindowVariant:
                return withinWindow.firstAvailable(template)
            }
        }
        return nil
    }

    func captured(hasBackdrop: Bool) -> LoomMaterialCapture? {
        if inactive { return .flatSublayers }
        guard hasBackdrop else { return keepsWholeView ? .firstSublayer : nil }
        return keepsWholeView ? .wholeGroup : .filteredBackdrop
    }
}

enum LoomMaterialCapture {
    case flatSublayers
    case firstSublayer
    case wholeGroup
    case filteredBackdrop
}

enum LoomMaterialTint {
    case clear
    case standard
    case themed

    init(hasValue: Bool, behindWindow: Bool, material: Int) {
        if hasValue {
            self = .themed
        } else {
            self = behindWindow || LoomMaterialTemplates.isFull(material) ? .clear : .standard
        }
    }
}

enum LoomMaterialTemplates {
    static let appearanceBasedRaw = LoomMaterialTemplatePlan.appearanceBasedRaw
    static let lightRaw = LoomMaterialTemplatePlan.lightRaw
    static let darkRaw = LoomMaterialTemplatePlan.darkRaw
    static let ultraDarkRaw = LoomMaterialTemplatePlan.ultraDarkRaw
    static let titlebarRaw = 3
    static let selectionRaw = 4
    static let menuRaw = 5
    static let popoverRaw = 6

    static func material(_ name: String) -> Int? {
        let hudWindowRaw: Int?
        if #available(macOS 10.14, *) { hudWindowRaw = 13 } else { hudWindowRaw = nil }
        return LoomMaterialTemplatePlan.materialRawValue(
            named: name,
            hudWindowRaw: hudWindowRaw,
            titlebarRaw: titlebarRaw,
            menuRaw: menuRaw,
            popoverRaw: popoverRaw,
            selectionRaw: selectionRaw
        )
    }

    static func isFull(_ material: Int) -> Bool { LoomMaterialTemplatePlan.isFull(material: material, menuRaw: menuRaw, selectionRaw: selectionRaw) }

    static func isDark(_ appearance: String?, themeDark: Bool) -> Bool {
        switch appearance {
        case "dark": return true
        case "light": return false
        default: return themeDark
        }
    }

    static func isInactiveWindow(isKey: Bool, isMain: Bool, appActive: Bool, canBecomeKey: Bool) -> Bool {
        !(isKey || (isMain && appActive) || !canBecomeKey)
    }
}

enum LoomMaterialEdge {
    case template
    case material
    case layer

    init(_ backdrop: Value) {
        switch LoomSurfaceValues.field(backdrop, "edge")?.text {
        case "material": self = .material
        case "layer": self = .layer
        default: self = .template
        }
    }

    static func masksLayer(_ backdrop: Value) -> Bool {
        LoomMaterialEdge(backdrop) == .layer
    }
}
