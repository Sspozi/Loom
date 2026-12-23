import Foundation

package struct LoomSingleLineText {
    package let text: String
    package let selection: NSRange

    package init?(_ text: String, selection: @autoclosure () -> NSRange) {
        let lineFeed: UInt16 = 0x0A
        guard text.utf16.contains(lineFeed) else { return nil }
        let source = text as NSString
        let range = selection()
        let length = source.length
        guard range.location >= 0, range.location <= length,
              range.length >= 0, range.length <= length - range.location else { return nil }

        func flattened(_ string: String) -> String {
            string.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        func mappedOffset(_ offset: Int) -> Int {
            if offset < length, (0xDC00...0xDFFF).contains(source.character(at: offset)) {
                return flattened(source.substring(to: offset - 1)).utf16.count + 1
            }
            return flattened(source.substring(to: offset)).utf16.count
        }

        let start = mappedOffset(range.location)
        let end = mappedOffset(range.location + range.length)
        self.text = flattened(text)
        self.selection = NSRange(location: start, length: end - start)
    }
}
