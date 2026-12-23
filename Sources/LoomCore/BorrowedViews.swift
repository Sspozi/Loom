import Foundation

package struct BorrowedViews<View: AnyObject, Window: AnyObject> {
    package enum Place {
        case content(of: Window)
        case above(View, in: View)
        case bottom(of: View)
        case nowhere
    }

    private struct Sibling {
        weak var view: View?
    }

    private struct Loan {
        let view: View
        weak var home: View?
        weak var window: Window?
        let frame: CGRect
        let below: [Sibling]

        func nearest(in views: [View]) -> View? { below.lazy.compactMap(\.view).first { sibling in views.contains { $0 === sibling } } }
    }

    private var loans: [Loan] = []

    package init() {}

    package var lastFirst: [View] { loans.reversed().map(\.view) }

    package func contains(_ view: View) -> Bool { loans.contains { $0.view === view } }

    package mutating func borrow(_ view: View, frame: CGRect, home: View?, siblings: [View], window: Window?) {
        guard !contains(view) else { return }
        var below = Array(siblings.prefix { $0 !== view }.reversed())
        for loan in loans where loan.home === home && !loan.below.contains(where: { $0.view === view }) {
            guard let nearest = loan.nearest(in: siblings + below) else {
                below.append(loan.view)
                continue
            }
            if let index = below.firstIndex(where: { $0 === nearest }) { below.insert(loan.view, at: index) }
        }
        loans.append(Loan(view: view, home: home, window: window, frame: frame, below: below.map(Sibling.init)))
    }

    package mutating func release(_ view: View) -> Bool { take(view) != nil }

    package mutating func giveBack(_ view: View, siblings: (View) -> [View]) -> (place: Place, frame: CGRect)? {
        guard let loan = take(view) else { return nil }
        if let window = loan.window { return (.content(of: window), loan.frame) }
        guard let home = loan.home else { return (.nowhere, loan.frame) }
        return (loan.nearest(in: siblings(home)).map { .above($0, in: home) } ?? .bottom(of: home), loan.frame)
    }

    private mutating func take(_ view: View) -> Loan? {
        loans.firstIndex { $0.view === view }.map { loans.remove(at: $0) }
    }
}
