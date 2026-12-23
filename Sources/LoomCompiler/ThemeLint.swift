import LoomCore

public struct LoomThemeVocabulary {
    public var colors: Set<String>
    public var fonts: Set<String>

    public init<Colors: Sequence, Fonts: Sequence>(colors: Colors, fonts: Fonts) where Colors.Element == String, Fonts.Element == String {
        self.colors = Set(colors)
        self.fonts = Set(fonts)
    }
}

extension Codegen {
    struct ThemeLintSite: Hashable {
        let module: Int
        let offset: Int
        let name: String
    }

    static let themeColorKeys: Set<PropKey> = [.background, .foreground, .tint, .borderColor, .pressColor, .hoverColor, .ripple, .hoverTint, .pressTint, .offTint, .disabledTint, .caretColor]

    mutating func lintTheme(_ key: PropKey, _ value: PropValue, _ e: ExprAST, scope: Scope, loc: Location) {
        guard collectsWarnings else { return }
        let isColor = Codegen.themeColorKeys.contains(key)
        guard isColor || key == .font else { return }
        let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
        guard loc.offset < LoomCompiler.preludeBase || importedFile != nil else { return }
        let names: [String]
        if case let .constant(.string(s)) = value { names = [s] } else { names = Codegen.themeLeaves(e) }
        for name in names {
            let site = ThemeLintSite(module: scope.module, offset: loc.offset, name: name)
            if !lintedTheme.isEmpty && lintedTheme.contains(site) { continue }
            guard let message = isColor ? colorProblem(name) : fontProblem(name) else { continue }
            lintedTheme.insert(site)
            var warning = error(message, loc)
            warning.file = importedFile
            warning.strict = true
            warnings.append(warning)
        }
    }

    mutating func reportLostInput(_ message: String, at loc: Location, scope: Scope) {
        guard collectsWarnings else { return }
        let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
        guard loc.offset < LoomCompiler.preludeBase || importedFile != nil else { return }
        var warning = error(message, loc)
        warning.file = importedFile
        warning.strict = true
        guard !warnings.contains(where: { $0.message == message && $0.line == warning.line && $0.column == warning.column && $0.file == importedFile }) else { return }
        warnings.append(warning)
    }

    static func themeLeaves(_ e: ExprAST) -> [String] {
        switch e {
        case let .enumCase(name, _): return [name]
        case let .literal(.string(s)): return [s]
        case let .ternary(_, a, b): return themeLeaves(a) + themeLeaves(b)
        case let .binary(.coalesce, a, b): return themeLeaves(a) + themeLeaves(b)
        case let .call("color", args, _): return args.flatMap(themeLeaves)
        default: return []
        }
    }

    func colorProblem(_ text: String) -> String? {
        guard !text.isEmpty, text != "clear", text != "none" else { return nil }
        guard let ref = ColorRef(string: text) else {
            return "malformed colour \"\(text)\": write a theme token such as .accent, or #rgb, #rrggbb or #rrggbbaa"
        }
        guard let theme = themeVocabulary else { return nil }
        guard let unknown = Codegen.tokens(in: ref).first(where: { $0 != "none" && $0 != "clear" && !theme.colors.contains(Codegen.shadeBase($0)) && !definesToken(Codegen.shadeBase($0)) }) else { return nil }
        return "unknown colour token .\(unknown)" + Codegen.knownNames(near: Codegen.shadeBase(unknown), in: theme.colors, kind: "colour tokens")
    }

    func definesToken(_ name: String) -> Bool {
        var layers: [ExprAST] = []
        for m in file.meta {
            if m.key == "tokens" { layers.append(m.value) }
            if m.key == "tokensState", case let .literal(.string(slot)) = m.value { layers += file.state.filter { $0.0 == slot }.map(\.1) }
        }
        return layers.contains { layer in
            switch layer {
            case let .record(fields): return fields.contains { $0.0 == name }
            case let .literal(.record(record)): return record[name] != nil
            default: return false
            }
        }
    }

    func fontProblem(_ text: String) -> String? {
        guard let theme = themeVocabulary, !text.isEmpty, !theme.fonts.contains(text) else { return nil }
        return "unknown font style .\(text)" + Codegen.knownNames(near: text, in: theme.fonts, kind: "font styles") + ". For a size write .font(size: 15, weight: .semibold)"
    }

    static func tokens(in ref: ColorRef) -> [String] {
        switch ref {
        case let .token(name): return [name]
        case .rgba: return []
        case let .themed(light, dark): return tokens(in: light) + tokens(in: dark)
        case let .alpha(base, _), let .fixed(base, _), let .shade(base, _): return tokens(in: base)
        case let .mix(a, b, _), let .mixColors(a, b, _), let .mixHSB(a, b, _): return tokens(in: a) + tokens(in: b)
        }
    }

    static func shadeBase(_ token: String) -> String {
        ColorRef.shadedToken(token)?.base ?? token
    }

    static func knownNames(near name: String, in known: Set<String>, kind: String) -> String {
        let lowered = name.lowercased()
        let limit = max(2, lowered.count / 3)
        var scored: [(candidate: String, distance: Int)] = []
        for candidate in known {
            let distance = editDistance(lowered, candidate.lowercased())
            if distance <= limit { scored.append((candidate, distance)) }
        }
        scored.sort { $0.distance != $1.distance ? $0.distance < $1.distance : $0.candidate < $1.candidate }
        let near = scored.prefix(3).map { "." + $0.candidate }
        if !near.isEmpty { return " (did you mean \(near.joined(separator: ", "))?)" }
        return "; the theme's \(kind): " + known.sorted().joined(separator: ", ")
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var previous = Array(0...y.count)
        var current = previous
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }

    static func literalColorToken(_ m: Modifier) -> String? {
        guard m.args.count == 1, case let .expr(e)? = m.args.first?.value else { return nil }
        switch e {
        case let .enumCase(s, _): return s
        case let .literal(.string(s)): return s
        default: return nil
        }
    }

    mutating func lintTitledButtonInk(_ modifiers: ArraySlice<Modifier>, loc: Location, scope: Scope) {
        let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
        guard loc.offset < LoomCompiler.preludeBase || importedFile != nil else { return }
        let colorModifier = modifiers.last { PropKey.named($0.name) == .foreground }
        let backgroundModifier = modifiers.last { PropKey.named($0.name) == .background }
        let ink: String? = colorModifier.map(Codegen.literalColorToken) ?? "accentText"
        let fill: String? = backgroundModifier.map(Codegen.literalColorToken) ?? "accent"
        guard let color = ink, let background = fill, color == background, color != "", color != "clear" else { return }
        let at = colorModifier?.loc ?? loc
        let advice = background == "accent" ? " A title-form Button is filled with .accent by default; a plain text button is .background(.clear).color(.accent)." : ""
        var warning = error("Button(\"title\") draws its title in .\(color) on a .\(background) fill, so the title is invisible.\(advice)", at)
        warning.file = importedFile
        warnings.append(warning)
    }

    static let textTransitions: Set<String> = ["textMorph", "stream", "push", "pushUp", "pushDown", "pushNumeric"]

    mutating func lintTextTransition(_ modifiers: ArraySlice<Modifier>, kind: NodeKind, view: String, titledButton: Bool, scope: Scope) {
        guard kind != .text else { return }
        let importedFile = scope.module == 0 ? nil : modules?.sources[scope.module]
        for m in modifiers where m.name == "contentTransition" {
            guard m.loc.offset < LoomCompiler.preludeBase || importedFile != nil, case let .expr(e)? = m.args.first?.value else { continue }
            let name: String
            switch e {
            case let .literal(.string(s)): name = s
            case let .enumCase(s, _): name = s
            default: continue
            }
            guard Codegen.textTransitions.contains(name) else { continue }
            let message = titledButton
                ? ".contentTransition(\"\(name)\") on Button(\"title\") does nothing: the title is a child Text and the modifier stays on the button. Write Button { Text(…).contentTransition(\"\(name)\") }.onTap { … }"
                : ".contentTransition(\"\(name)\") animates the string of a Text; on \(view) it only fades children that are swapped. Put it on the Text whose string changes"
            var warning = error(message, m.loc)
            warning.file = importedFile
            warnings.append(warning)
        }
    }
}
