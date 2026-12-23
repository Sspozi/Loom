import Foundation
import LoomCore
import LoomGeometry

@MainActor
final class ScreenInspection: ElementInspectionHost {
    private let screen: Screen
    let bounds: CGRect

    init(_ screen: Screen) { (self.screen, bounds) = (screen, CGRect(origin: .zero, size: screen.size)) }

    var runtime: LoomRuntime { screen.runtime }
    var activeElement: Element? { screen.painter.field?.element ?? screen.focused }
    var pressed: Element? { screen.painter.pressed }
    var hovered: Element? { screen.painter.hovered }

    func drawnFrameInRoot(_ element: Element) -> CGRect {
        screen.window(element).bounds(CGRect(origin: .zero, size: element.frame.size))
    }

    func isInteractive(_ element: Element) -> Bool { Screen.interactive(element) }

    func inspectionColor(_ ref: ColorRef) -> [CGFloat]? {
        screen.type.palette.ink(ref).map { ink in [ink.r, ink.g, ink.b, ink.a].map { CGFloat($0) } }
    }

    func inspectionText(_ style: Style, fitting width: CGFloat?) -> (font: String, fullWidth: CGFloat?, lines: Int) {
        let face = screen.type.palette.face(style.font), span = Span(text: style.text, face: face, ink: Ink(0, 0, 0))
        func block(_ width: Double) -> TextBlock { screen.type.block(Typesetter.Key(spans: [span], width: width)) }
        return ("\(face.family) \(face.size)", block(.infinity).size.width, width.map { block(Double($0)).lines } ?? 0)
    }
}

extension Screen {
    func elementTree() throws -> Data {
        let rows = MainActor.assumeIsolated { ScreenInspection(self).inspectionOfEverything() }
        return try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
    }
}
