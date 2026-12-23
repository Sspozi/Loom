extension Document {
    private static let imageKeys: Set<PropKey> = [.image, .checkmark, .cancelIcon]

    public var constantImageNames: [String] {
        memoized("constantImageNames") {
            var seen: Set<String> = []
            var names: [String] = []
            for node in nodes {
                for prop in node.props where Self.imageKeys.contains(prop.key) {
                    guard case let .constant(.string(name)) = prop.value, !name.isEmpty, seen.insert(name).inserted else { continue }
                    names.append(name)
                }
            }
            return names
        }
    }
}
