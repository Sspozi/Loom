import Foundation

package extension CGSize {
    func centered(in bounds: CGSize) -> CGRect {
        CGRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
    }
}
