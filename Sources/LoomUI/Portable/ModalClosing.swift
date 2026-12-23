import Foundation
import LoomCore

protocol ModalDismissing: ModalStackMember {
    associatedtype Overlay: AnyObject
    var key: String? { get }
    var isClosable: Bool { get }
    var overlayPresentation: Overlay? { get }
    func isPresented(in window: Window) -> Bool
}

extension ModalStack where Modal: ModalDismissing {
    func replaced(by key: String?, in window: Modal.Window?, overlay: Modal.Overlay?) -> LazyFilterSequence<[Modal]> {
        let candidates = overlay == nil && key != nil ? presented : []
        return candidates.lazy.filter { $0.key == key && $0.window === window && $0.overlayPresentation == nil }
    }

    func closable(in window: Modal.Window?) -> LazyFilterSequence<[Modal]> {
        presented.lazy.filter { modal in modal.isClosable && (window.map(modal.isPresented) ?? true) }
    }

    func presented(over overlay: Modal.Overlay) -> LazyFilterSequence<[Modal]> {
        presented.lazy.filter { $0.overlayPresentation === overlay }
    }

    func blocksInput(in window: Modal.Window) -> Bool {
        contains { $0.blocksInput && $0.isPresented(in: window) }
    }
}

enum ModalClosing: Equatable {
    enum Request: Equatable {
        case common
        case withoutMorph
        case after(Double)
        case flight(to: CGRect)
    }

    case now
    case later(Double)
    case fade(flight: CGRect?)

    init(_ request: Request, hasLayer: Bool) {
        switch request {
        case let .after(delay):
            self = ModalInteractionPolicy.shouldDelayCloseFinish(duration: delay) ? .later(delay) : .now
        case .common, .withoutMorph:
            self = hasLayer ? .fade(flight: nil) : .now
        case let .flight(target):
            self = hasLayer ? .fade(flight: target) : .now
        }
    }

    static func dropsContent(anchored: Bool, preservesFocus: Bool, isInside: Bool) -> Bool {
        (anchored || preservesFocus) && isInside
    }
}

struct ModalMorphClosing: Equatable {
    let dimDuration: Double?
    let startsWhereOpeningIs: Bool
    let fadeDuration: Double?

    init(landsLive: Bool) {
        dimDuration = landsLive ? nil : 0.4
        startsWhereOpeningIs = landsLive
        fadeDuration = landsLive ? nil : 0.15
    }
}

struct ModalResize: Equatable {
    enum Place: Equatable {
        case anchored
        case sheet(edge: String)
        case centered
    }

    enum Outcome: Equatable {
        case dismiss
        case keep
        case move(ModalContainerLayout, duration: Double?)
    }

    let content: CGSize
    let bordered: Bool
    let footerHeight: CGFloat
    let place: Place

    func outcome(from current: CGRect, in bounds: CGSize, animated: Bool, morphing: Bool, anchor: (CGSize) -> CGRect?) -> Outcome {
        let size = ModalContainerLayout.containerSize(content, bordered: bordered)
        let target: CGRect
        switch place {
        case .anchored:
            guard let frame = anchor(size) else { return .dismiss }
            target = frame
        case let .sheet(edge):
            target = ModalContainerLayout.sheet(size, in: bounds, edge: edge)
        case .centered:
            target = ModalContainerLayout.centered(size, in: bounds)
        }
        guard target != current else { return .keep }
        return .move(ModalContainerLayout(container: target, bordered: bordered, footerHeight: footerHeight), duration: animated && !morphing ? 0.2 : nil)
    }
}
