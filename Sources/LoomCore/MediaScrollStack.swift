package protocol LoomMediaStackHost: AnyObject {
    associatedtype Item: AnyObject
    var stackedItems: [Item] { get }
    var raisedItem: Item? { get }
    var overlayItem: Item? { get }
    func holds(_ item: Item) -> Bool
    func isRaised(_ item: Item) -> Bool
    func isAbove(_ item: Item) -> Bool
    func place(_ item: Item, below ceiling: Item?)
}

extension LoomMediaStackHost {
    package func plane(of item: Item) -> LoomScrollPlane {
        LoomMediaScrollContainerPolicy.plane(raised: item === raisedItem, overlay: item === overlayItem, above: isAbove(item))
    }
}

package final class LoomMediaScrollStack {
    private typealias Policy = LoomMediaScrollContainerPolicy

    private var placingMedia = false
    private var restacking = false

    package init() {}

    package func add<Host: LoomMediaStackHost>(media item: Host.Item, to host: Host) {
        placingMedia = true
        defer { placingMedia = false }
        switch Policy.insertion(raisedAttached: host.raisedItem.map(host.holds) == true, overlayAttached: host.overlayItem.map(host.holds) == true) {
        case .belowRaised: host.place(item, below: host.raisedItem)
        case .belowOverlay: host.place(item, below: host.overlayItem)
        case .top: host.place(item, below: nil)
        }
    }

    package func raise<Host: LoomMediaStackHost>(_ item: Host.Item, in host: Host) {
        let items = host.stackedItems
        host.place(item, below: Policy.raisedCeiling(in: items.map(host.plane)).map { items[$0] })
    }

    package func added<Host: LoomMediaStackHost>(_ item: Host.Item, to host: Host) {
        guard LoomMediaScrollMaskPlan.shouldRestack(
            placingMedia: placingMedia,
            restacking: restacking,
            hasOverlayOrRaised: host.overlayItem != nil || host.raisedItem != nil,
            isRaisedView: host.isRaised(item)
        ) else { return }
        restacking = true
        defer { restacking = false }
        for (index, move) in LoomScrollPlane.restack(host.stackedItems.map(host.plane)) {
            let items = host.stackedItems
            switch move {
            case let .below(ceiling): host.place(items[index], below: items[ceiling])
            case .top: host.place(items[index], below: nil)
            }
        }
    }
}
