import Foundation
import LoomCompiler
import LoomCore

enum EditorTint: Equatable {
    case teal, purple, blue, orange, green, pink, indigo, red, brown, secondary
    case custom(red: CGFloat, green: CGFloat, blue: CGFloat)

    private static let library = EditorTint.custom(red: 0.22, green: 0.50, blue: 0.85)
    private static let type = EditorTint.custom(red: 0.14, green: 0.62, blue: 0.72)

    init(_ kind: LoomCompletionItem.Kind) {
        switch kind {
        case .view, .source: self = .teal
        case .component, .async: self = .purple
        case .modifier: self = .blue
        case .token, .action: self = .orange
        case .state, .field: self = .green
        case .keyword, .timer: self = .pink
        case .function, .pure: self = .indigo
        case .string: self = .red
        case .value, .enumCase: self = .brown
        case .library: self = Self.library
        case .type: self = Self.type
        }
    }

    init(_ kind: LoomDocEntry.Kind) {
        switch kind {
        case .view, .source: self = .teal
        case .component, .async: self = .purple
        case .modifier: self = .blue
        case .token, .action: self = .orange
        case .state, .field: self = .green
        case .keyword, .timer: self = .pink
        case .stdlib, .pure: self = .indigo
        case .string: self = .red
        case .value, .enumCase: self = .brown
        case .library: self = Self.library
        case .type: self = Self.type
        }
    }

    init(access: LoomAccess?, permission: String?) {
        if let permission, !permission.isEmpty {
            self = .blue
            return
        }
        switch access {
        case .app: self = .red
        case .user: self = .orange
        case .public: self = .green
        case nil: self = .secondary
        }
    }
}

struct EditorBadgeStyle: Equatable {
    static let solid = EditorBadgeStyle(whiteText: true, whitePlate: false, plate: 0.92, border: nil)
    static let subtle = EditorBadgeStyle(whiteText: false, whitePlate: false, plate: 0.18, border: 0.40)
    static let selected = EditorBadgeStyle(whiteText: true, whitePlate: true, plate: 0.24, border: 0.45)

    let whiteText: Bool
    let whitePlate: Bool
    let plate: CGFloat
    let border: CGFloat?

    var borderWidth: CGFloat { border == nil ? 0 : 0.5 }
}

struct EditorTextRun: Equatable {
    enum Face { case plain, code, strongCode }
    enum Ink { case primary, secondary, tertiary, accent }

    let text: String
    let face: Face
    let ink: Ink
    var underlined = false

    init(_ text: String, _ face: Face = .plain, _ ink: Ink = .primary, underlined: Bool = false) {
        self.text = text
        self.face = face
        self.ink = ink
        self.underlined = underlined
    }
}

struct DocDetail: Equatable {
    struct Badge: Equatable {
        let text: String
        let tint: EditorTint
    }

    let title: String
    let kind: Badge
    let trust: Badge?
    let category: String
    let signature: String
    let body: String
    let parameters: [EditorTextRun]?
    let returns: [EditorTextRun]?
    let example: String?
    let snippet: String?

    init(_ doc: LoomDocEntry) {
        title = doc.qualifiedName
        kind = Badge(text: doc.kind.badgeText, tint: EditorTint(doc.kind))
        trust = doc.trustDisplay.map { Badge(text: $0, tint: EditorTint(access: doc.access, permission: doc.permission)) }
        category = doc.category
        signature = doc.signature
        body = doc.detail.isEmpty ? doc.summary : doc.detail
        parameters = doc.parameters.isEmpty ? nil : Self.runs(doc.parameters)
        returns = doc.returnType == nil && doc.returnShape == nil ? nil : Self.runs(type: doc.returnType ?? "", shape: doc.returnShape ?? "")
        example = doc.example.flatMap { $0.isEmpty ? nil : $0 }
        if case let .prelude(_, _, text)? = doc.sourceLocation, !text.isEmpty { snippet = text } else { snippet = nil }
    }

    static func sizeText(_ size: CGSize) -> String {
        String(format: "%.0f × %.0f pt", Double(size.width), Double(size.height))
    }

    private static func runs(_ parameters: [LoomParameterDoc]) -> [EditorTextRun] {
        var runs: [EditorTextRun] = []
        for parameter in parameters {
            if !runs.isEmpty { runs.append(EditorTextRun("\n")) }
            runs.append(EditorTextRun("• ", .plain, .tertiary))
            runs.append(EditorTextRun(parameter.displayLabel, .code))
            if let summary = parameter.summary, !summary.isEmpty { runs.append(EditorTextRun(" — \(summary)", .plain, .secondary)) }
        }
        return runs
    }

    private static func runs(type: String, shape: String) -> [EditorTextRun] {
        var runs: [EditorTextRun] = []
        if !type.isEmpty { runs.append(EditorTextRun(type, .code)) }
        if !shape.isEmpty {
            if !runs.isEmpty { runs.append(EditorTextRun("\n")) }
            runs.append(EditorTextRun(shape, .plain, .secondary))
        }
        return runs
    }
}

extension LoomSignatureHelp {
    var popupRuns: [EditorTextRun] {
        guard !parameters.isEmpty else { return [EditorTextRun(signature, .code)] }
        var runs = [EditorTextRun(name + "(", .code, .secondary)]
        for (index, parameter) in parameters.enumerated() {
            if index > 0 { runs.append(EditorTextRun(", ", .code, .tertiary)) }
            let isActive = index == activeParameter
            runs.append(EditorTextRun(parameter.displayLabel, isActive ? .strongCode : .code, isActive ? .accent : .primary, underlined: isActive))
        }
        runs.append(EditorTextRun(")", .code, .secondary))
        if let result = doc?.returnType, !result.isEmpty { runs.append(EditorTextRun(" -> \(result)", .code, .tertiary)) }
        return runs
    }
}

extension EditorEntryRow {
    var trust: DocDetail.Badge? {
        trustLabel.map { DocDetail.Badge(text: $0, tint: EditorTint(access: access, permission: permission)) }
    }

    var titleRuns: [EditorTextRun]? {
        guard case let .completion(matched, remaining, suffix) = title else { return nil }
        return [EditorTextRun(matched, .strongCode), EditorTextRun(remaining, .code), EditorTextRun(suffix, .code, .secondary)]
    }
}
