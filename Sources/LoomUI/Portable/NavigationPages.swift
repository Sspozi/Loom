import Foundation
import LoomCore

enum NavigationPageMode: String {
    case load, update, resize, show, swipe, tied
}

struct NavigationStageMetrics: Equatable {
    var size: CGSize
    var hostWidth: CGFloat
    var headerInset: CGFloat
    var headerOverflow: CGFloat
}

struct NavigationPageTraits: Equatable {
    var left: CGFloat = 0
    var top: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
    var keepLeft: CGFloat = 0
    var barHeight: CGFloat = 0
    var barIsReal = false
    var extendsBehindHeaders = false
    var absorbsHeaderOverflow = false
}

struct NavigationPageFrame: Equatable {
    let rect: CGRect
    let offset: CGFloat
    let keep: CGFloat

    init(_ mode: NavigationPageMode, stage: NavigationStageMetrics, page: NavigationPageTraits, top: CGFloat = 0, fullSlide: Bool = false) {
        let plan = ContainerLayout.evaluate("pageFrame", [.string(mode.rawValue), .double(stage.size.width), .double(stage.size.height), .double(stage.hostWidth),
            .double(stage.headerInset), .double(stage.headerOverflow), .bool(page.extendsBehindHeaders), .bool(page.absorbsHeaderOverflow),
            .double(page.left), .double(page.top), .double(page.right), .double(page.bottom), .double(page.keepLeft), .double(top),
            .bool(fullSlide), .double(page.barHeight)])
        rect = plan.frame("rect")
        offset = plan.dimension("offset")
        keep = plan.dimension("keep")
    }

    func placed(over current: CGRect?, mirrored: (CGRect) -> CGFloat) -> CGRect {
        var placed = rect
        if let current {
            placed.origin.x = current.minX
            placed.size.width = current.width
        } else {
            placed.origin.x = mirrored(placed)
        }
        return placed
    }

    static func initial(in bounds: CGRect, left: CGFloat, top: CGFloat) -> CGRect {
        ContainerLayout.evaluate("initial", [.double(bounds.minX), .double(bounds.minY), .double(bounds.width), .double(bounds.height),
            .double(left), .double(top)]).frame("rect")
    }
}

struct NavigationColumns {
    let leading: Value
    let trailing: Value
    let headerX: CGFloat
    let headerWidth: CGFloat

    init(width: CGFloat, leading: CGFloat, trailing: CGFloat, keepLeft: CGFloat, rightToLeft: Bool, reserved: CGFloat?, hosted: CGFloat?) {
        let plan = ContainerLayout.evaluate("columns", [.double(width), .double(leading), .double(trailing), .double(keepLeft), .bool(rightToLeft),
            reserved.map { .double($0) } ?? .null, hosted.map { .double($0) } ?? .null])
        self.leading = plan["leading"] ?? .double(0)
        self.trailing = plan["trailing"] ?? .double(0)
        headerX = plan.dimension("headerX")
        headerWidth = plan.dimension("headerWidth")
    }

    func enteringHeader(height: CGFloat) -> CGRect {
        CGRect(x: headerX, y: -height, width: headerWidth, height: height)
    }
}

struct NavigationPageLayout {
    let owner: CGRect
    let backdrop: CGRect
    let trailing: CGRect
    let surface: CGRect
    let showsBar: Bool
    let chrome: [String: Value]

    init(page rect: CGRect, offset: CGFloat, traits: NavigationPageTraits, columns: NavigationColumns) {
        let plan = ContainerLayout.evaluate("contents", [.double(rect.width), .double(rect.height), .double(traits.barHeight), .bool(traits.barIsReal),
            columns.leading, columns.trailing, .double(rect.minY), .double(offset), .double(ContainerLayout.metric("top"))])
        owner = plan.frame("owner")
        backdrop = plan.frame("backdrop")
        trailing = plan.frame("trailing")
        surface = plan.frame("surface")
        showsBar = plan["visible"]?.isTruthy == true
        if case let .record(values)? = plan["chrome"] { chrome = values.dictionary } else { chrome = [:] }
    }
}
