import Foundation
import LoomCore

public enum NavigationHeaderSlot: CaseIterable {
    case call, audio, additional
}

struct NavigationHeaders<Surface: AnyObject> {
    struct Header {
        let surface: Surface
        let height: CGFloat
        let realHeight: CGFloat
    }

    enum Change {
        case unchanged, resized
        case entered(replacing: Header?)
    }

    private var shown: [NavigationHeaderSlot: Header] = [:]

    var ordered: [Header] { NavigationHeaderSlot.allCases.compactMap { shown[$0] } }

    var inset: CGFloat {
        ContainerLayout.evaluate("headers", [height(.audio), height(.call), height(.additional)]).dimension("height")
    }

    func contains(_ slot: NavigationHeaderSlot) -> Bool { shown[slot] != nil }

    func mainPage(in size: CGSize, leading: CGFloat, trailing: CGFloat) -> CGRect {
        ContainerLayout.evaluate("major", [.double(size.width), .double(size.height), .double(leading), .double(trailing),
            height(.audio), height(.call)]).frame("rect")
    }

    mutating func show(_ surface: Surface, in slot: NavigationHeaderSlot, height: CGFloat, realHeight: CGFloat) -> Change {
        let previous = shown[slot]
        let stays = previous?.surface === surface
        if stays, previous?.height == height, previous?.realHeight == realHeight { return .unchanged }
        shown[slot] = Header(surface: surface, height: height, realHeight: realHeight)
        return stays ? .resized : .entered(replacing: previous)
    }

    mutating func hide(_ slot: NavigationHeaderSlot) -> Header? {
        shown.removeValue(forKey: slot)
    }

    private func height(_ slot: NavigationHeaderSlot) -> Value {
        shown[slot].map { .double($0.height) } ?? .null
    }
}
