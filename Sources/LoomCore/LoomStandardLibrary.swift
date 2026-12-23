import Foundation

public enum LoomStandardLibrary {
    public static let format = LoomLibrary(name: "format", summary: "Formatting numbers, sizes, durations and the names of languages, regions and scripts. Pure and available to every document.", functions: [
        LoomFunction("bytes", ["count"], parameterTypes: ["number"], returnType: "string?", example: "format.bytes(1536)", summary: "A byte count as B, KB, MB, GB or TB with one decimal: format.bytes(1536) is \"1.5 KB\"."),
        LoomFunction("duration", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.duration(65)", summary: "Seconds as m:ss or h:mm:ss: format.duration(65) is \"1:05\"."),
        LoomFunction("number", ["value"], parameterTypes: ["number"], returnType: "string?", example: "format.number(1234567)", summary: "An integer grouped the way the current locale writes it: format.number(1234567) is \"1,234,567\" in English."),
        LoomFunction("percent", ["fraction", "digits"], parameterTypes: ["number", "int"], optional: 1, returnType: "string?", example: "format.percent(0.256, 1)", summary: "A 0…1 fraction as a percentage: format.percent(0.256) is \"26%\", format.percent(0.256, 1) is \"25.6%\"."),
        LoomFunction("dateTime", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.dateTime(timestamp)", summary: "A timestamp (seconds since 1970) as a relative medium date and a short time in the system locale and time zone, as legacy DateFormatter rows show it: \"Today at 3:00 PM\", \"Mar 5, 2027 at 9:30 AM\" in English. nil for a missing timestamp."),
        LoomFunction("time", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.time(timestamp)", summary: "A timestamp (seconds since 1970) as a short time in the system locale and time zone: \"3:00 PM\" in English. nil for a missing timestamp."),
        LoomFunction("currency", ["amount", "currency", "trimZeros"], parameterTypes: ["int", "string", "bool"], optional: 1, returnType: "string?", example: "format.currency(1999, \"USD\")", summary: "An amount in the currency's minor units (cents for USD) written with the currency's symbol, separators and number of digits: format.currency(1999, \"USD\") is \"$19.99\", format.currency(123456, \"EUR\") is \"1 234,56 €\", format.currency(1500, \"JPY\") is \"¥1,500\". trimZeros true drops trailing zero decimals and a separator left without digits, as an approximate figure reads: format.currency(1200, \"USD\", true) is \"$12\", format.currency(1230, \"USD\", true) is \"$12.3\". Unknown currencies are written as USD."),
        LoomFunction("languageName", ["code", "locale"], parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.languageName(\"de\", \"en\") ?? code", summary: "The name of a language code in a locale's language, as the system writes it: format.languageName(\"de\", \"en\") is \"German\", format.languageName(\"de\", \"fr\") is \"allemand\". locale is a language or locale identifier, the system locale when omitted. nil when the system has no name for the code."),
        LoomFunction("regionName", ["code", "locale"], parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.regionName(\"US\", \"en\")", summary: "The name of a region code (two letters or three digits, as written in a locale identifier) in a locale's language: format.regionName(\"US\", \"en\") is \"United States\". locale is the system locale when omitted. nil when the system has no name for the code."),
        LoomFunction("scriptName", ["code", "locale"], parameterTypes: ["string", "string"], optional: 1, returnType: "string?", example: "format.scriptName(\"Latn\", \"en\")", summary: "The name of a four-letter script code (title case, as written in a locale identifier) in a locale's language: format.scriptName(\"Cyrl\", \"en\") is \"Cyrillic\". locale is the system locale when omitted. nil when the system has no name for the code."),
        LoomFunction("double", ["value"], parameterTypes: ["number"], returnType: "string?", example: "format.double(0.1 * 3)", summary: "A number as Swift's String(describing: Double) writes it: the shortest text that reads back to the same double, \"3.0\" for a whole number, \"0.30000000000000004\" for 0.1 * 3, an exponent such as \"1e+16\" from 1e16 and \"5e-05\" below 1e-4. For matching legacy text built with \"\\(value)\". nil for a non-finite value."),
    ])

    public static let text = LoomLibrary(name: "text", summary: "Reading text typed by the user and measuring shaped text. Pure and available to every document.", functions: [
        LoomFunction("trimCharacters", ["text"], parameterTypes: ["string"], returnType: "string?", example: "text.trimCharacters(field)", summary: "text without surrounding whitespace and newlines, trimmed the way legacy String.trimmed did: line separators U+2028 become newlines, leading whitespace scalars are dropped one at a time, and a trailing character (grapheme) that contains a whitespace or newline scalar is dropped from that scalar on, so \"x \\u{301}\" becomes \"x\" where trim keeps the combining mark. nil past 65,536 UTF-16 units."),
        LoomFunction("find", ["text", "target"], parameterTypes: ["string", "string"], returnType: "int?", example: "text.find(note, \"\\n\\n\\n\") != nil", summary: "The UTF-16 offset of the first occurrence of target in text as Foundation's range(of:) finds it without options (canonically equivalent characters match and a composed character sequence such as \\r\\n is never split), or nil. The search text.replacing uses can match where this one does not, so legacy loops that test range(of:) before replacing need both. nil for an empty target or past 65,536 UTF-16 units."),
        LoomFunction("replacing", ["text", "target", "replacement"], parameterTypes: ["string", "string", "string"], returnType: "string?", example: "text.replacing(note, \"\\n\\n\\n\", \"\\n\\n\")", summary: "text with every occurrence of target replaced as Foundation's replacingOccurrences(of:with:) does without options: matches compare canonically equivalent characters (a precomposed é matches e followed by U+0301) and never split a composed character sequence, unlike replace, which matches the exact scalars. text is returned unchanged for an empty target; nil past 65,536 UTF-16 units of input or output."),
        LoomFunction("double", ["text"], parameterTypes: ["string"], returnType: "double?", example: "text.double(field) ?? 0", summary: "The finite number text spells as Swift's Double(String) reads it, or nil: no whitespace is trimmed (\" 1\" is nil), \".5\", \"5.\", \"1e3\" and hexadecimal \"0x1p3\" parse, and \"inf\", \"nan\" or a value too large for a double are nil. For matching legacy input parsing exactly; parseDouble trims."),
        LoomFunction("digits", ["text"], parameterTypes: ["string"], returnType: "string", example: "text.digits(\"1,2a3\")", summary: "Only the digits 0-9 of text: text.digits(\"1,2a3\") is \"123\"."),
        LoomFunction("number", ["text"], parameterTypes: ["string"], returnType: "int?", example: "text.number(\"1,234\")", summary: "The integer written by text's digits, or nil when it has none: text.number(\"1,234\") is 1234."),
        LoomFunction("withoutEmoji", ["text"], parameterTypes: ["string"], returnType: "string", example: "text.withoutEmoji(title)", summary: "text without the characters that are only emoji, as legacy rank and title fields filter typed text: text.withoutEmoji(\"Bot 🤖\") is \"Bot \"."),
        LoomFunction("glyphCount", ["text"], parameterTypes: ["string"], returnType: "int?", example: "text.glyphCount(emoji) == 1", summary: "The number of glyphs CoreText draws for text as a plain attributed string (default font with system fallback), as CTLineGetGlyphCount: an emoji sequence the system font joins into one picture is 1, so text.glyphCount(emojiWithSkinTone(e, \"🏻\")) == 1 tells whether e takes a skin tone. nil past 4096 UTF-16 units."),
        LoomFunction("rightToLeft", ["text"], parameterTypes: ["string"], returnType: "bool", example: "text.rightToLeft(l10n(\"PeerInfo.ShowMoreText\")) ? 0 : 10", summary: "Whether CoreText lays text out right to left: its first glyph run (default font, natural direction) is right to left, as legacy code read CTRunGetStatus of a shaped line's first run to mirror an inset. False for empty text, text over 4096 UTF-16 units and text starting with a left-to-right or neutral-only run: text.rightToLeft(\"عرض المزيد\") is true, text.rightToLeft(\"Show more\") false."),
        LoomFunction("drawingSize", ["text", "font"], parameterTypes: ["string", "any"], optional: 1, returnType: "[number]", example: "text.drawingSize(title, 13)", summary: "Unconstrained native drawing bounds [width, height] for a plain string including trailing spaces, with the same font record as text.measure."),
        LoomFunction("measure", ["text", "font", "maxWidth", "lineLimit"], parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[number]", example: "text.measure(title, [\"size\": 13, \"weight\": \"medium\"], 300)", summary: "The size of text shaped by CoreText as [width, height, lineCount], equal to TextSystem.shapeAttributedText for the same string and font: lines wrap at maxWidth (default unlimited), the last of lineLimit lines is truncated with an ellipsis, width is the widest line rounded up and height is lines × (floor(ascent + descent) + 12 % spacing). font is a size or a record [\"size\": 13, \"weight\": \"medium\", \"design\": \"rounded\", \"monospaced\": false, \"digits\": false, \"features\": [\"cv09\"], \"name\": \"PostScript name\", \"kern\": 0.9] (system font unless name is set, default 13 regular; kern adds that many points after every character, like CoreText kerning). text may also be a list of spans [[\"text\": \"12\", \"weight\": \"semibold\", \"size\": 15], [\"text\": \".5\", \"size\": 12]] shaped as one paragraph, each span's size, weight, design, monospaced (mono), digits, features, name, kern or font record overriding font; line height then comes from the first span's font, as TextSystem.shapeAttributedText. Empty text is [0, 0, 0]. Works the same in the app, loom shot and test blocks. Font records also take style, the name of a host font style (as .font(\"style\") draws it: the theme's native font for that style, its style.weight variant when weight is given, the theme size otherwise), measured with the font the renderer uses and measured again when the theme's fonts change; markdown (\"medium\", \"bold\" or \"links\"), which measures the text as .markdown(mode) draws it, links as their text and **bold** in that weight; and truncation (\"middle\" or \"start\") for the last of lineLimit lines. In a view, a list of spans measured with a size or a font record without name is laid out by the renderer exactly as Text(spans:) with the matching font modifiers draws it (inline custom emoji, italic, quotes, spoilers; line height from the base font)."),
        LoomFunction("size", ["text", "font", "maxWidth", "lineLimit"], parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[number]", example: "text.size(\"End-to-end Encrypted\", 13)", summary: "text.measure without rounding the width: [width, height, lineCount] where width is the widest line's fractional typographic width, the width the native string size gives for the same string and font (kern included). For layouts that legacy code computed from the unrounded size, such as floor((size.width + 104) * 1.2)."),
        LoomFunction("clusters", ["text", "font", "maxWidth", "lineLimit"], parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[record]", example: "text.clusters(name, [\"size\": 15, \"weight\": \"semibold\"], 260, 1)", summary: "Every grapheme cluster of text shaped like text.measure, in visual order per line, as [\"text\", \"index\", \"length\", \"line\", \"x\", \"caret\", \"caretEnd\", \"width\", \"top\", \"baseline\", \"truncation\", \"font\", \"size\", \"glyphs\", \"glyphIndex\", \"lineAscent\", \"lineDescent\"]: x and width are the cluster's pen position and advance, caret the line's caret offset before the cluster (CTLineGetOffsetForStringIndex, which leaves out the kerning between the cluster and the one before it, as legacy code that placed each character at its caret offset did), caretEnd the caret offset after it (on a truncated line the offset where the hidden text starts, before the ellipsis kerning; x + width for the ellipsis), top and baseline its line's offsets from the top, font and size the run's font (a fallback or emoji font where CoreText chose one), glyphs how many glyphs it drew and glyphIndex the visual index of its first glyph on the line. A ligature is one cluster with all its characters; the ellipsis of a truncated last line is a cluster with truncation true. For animating each character on its own track."),
        LoomFunction("frames", ["text", "font", "maxWidth", "lineLimit"], parameterTypes: ["any", "any", "number", "int"], optional: 3, returnType: "[record]?", example: "text.frames(caption, 13, 320, 2)", summary: "Rounded width, baseline y and height of each line, including truncation on the last allowed line. Accepts strings or spans up to 16,384 UTF-16 units."),
        LoomFunction("containerSize", ["text", "font", "maxWidth"], parameterTypes: ["string", "any", "number"], optional: 2, returnType: "[number]?", example: "text.containerSize(title, 13)", summary: "The used width and height in a native text container including line padding. A positive maxWidth constrains the width. Returns nil over 16,384 UTF-16 units."),
        LoomFunction("lines", ["text", "font", "maxWidth"], parameterTypes: ["any", "any", "number"], optional: 2, returnType: "[record]?", example: "text.lines(caption, [\"size\": 15, \"weight\": \"medium\"], 320)", summary: "The lines text wraps into at maxWidth, each as [\"text\", \"index\", \"length\", \"width\", \"baseline\", \"ink\"]: text with its trailing space, index and length in UTF-16, width the typographic width without trailing spaces, baseline how far below the top of a one-line Text of that font the baseline sits, and ink the image bounds of what the line draws as [x, y, width, height] (x from the pen origin, y down from the baseline; emoji included), nil for a blank line. For centring and stacking lines by what they draw. text may be a list of spans, as in text.measure. nil for text over 16,384 UTF-16 units."),
        LoomFunction("font", ["font"], parameterTypes: ["any"], optional: 1, returnType: "record", example: "text.font([\"size\": 34, \"weight\": \"bold\", \"design\": \"rounded\"]).capHeight", summary: "The metrics of a font as NSFont reports them, in points and unrounded: [\"ascender\", \"descender\" (negative), \"leading\", \"capHeight\", \"xHeight\"]. font is the size or record text.measure takes."),
        LoomFunction("ink", ["text", "font", "scale"], parameterTypes: ["string", "any", "number"], optional: 2, returnType: "[number]?", example: "text.ink(\"$\", [\"size\": 22, \"weight\": \"bold\"])[0]", summary: "The bounds of the glyph outlines of one line of text as [x, y, width, height] in points, x from the pen origin and y down from the baseline (negative above it), as CTLineGetBoundsWithOptions with glyph path bounds. With scale, the device-pixel box a glyph mask of the text has at that backing scale: x from the middle of the advance, two pixels of margin on each side, snapped outwards. nil for text without ink, such as a space."),
    ])

    public static let time = LoomLibrary(name: "time", summary: "A clock for live documents (countdowns, typewriters, tickers) and async delays. Public: tick and now are main-queue timers that fire at most every 33 ms, frame follows the display, and sleep suspends an action; all stop when the screen closes. A source restarts when one of its arguments changes value. Motion belongs in animation and keyframes; use these only for content that changes with time.", functions: [
        LoomFunction("tick", ["intervalMs", "limit", "restart", "running"], parameterTypes: ["number", "int", "any", "bool"], optional: 3, kind: .source, returnType: "int", example: "state t = 0 from time.tick(500)", summary: "Counts 0, 1, 2, … every intervalMs (at least 33): state t = 0 from time.tick(500). With limit > 0 it stops after reaching limit, so a finished sequence costs nothing: time.tick(28, 300). A new restart value starts again from 0 (time.tick(33, 125, run) with run += 1 in a Replay button); running false pauses it with no timer, true resumes from the current count."),
        LoomFunction("now", ["intervalMs", "running"], parameterTypes: ["number", "bool"], optional: 2, kind: .source, returnType: "double", example: "state now = 0 from time.now(1000)", summary: "The current time in seconds since 1970, updated every intervalMs (default 1000, at least 33) on multiples of the interval, so a clock flips on the second: state now = 0 from time.now(1000). running false stops it."),
        LoomFunction("frame", ["maxFps", "restart", "running", "exact"], parameterTypes: ["number", "any", "bool", "bool"], optional: 4, kind: .source, returnType: "number", example: "state ms = 0 from time.frame()", summary: "Milliseconds of visible time since it started, once per display frame: state ms = 0 from time.frame(). It runs only while the view is on screen (not hidden, occluded or minimised) and pauses otherwise; maxFps caps the rate (0 = the display's; untrusted documents at most 30). restart and running work as in tick. exact: true gives fractional milliseconds instead of whole ones, for motion computed in the document. Prefer keyframes and animation: they cost no main-thread time."),
        LoomFunction("sleep", ["ms"], parameterTypes: ["number"], kind: .async, returnType: "bool", example: "await time.sleep(500)", summary: "Suspends an action for ms milliseconds (clamped to 0…3600000) and resolves to true. Cancelled immediately when the screen closes or the await times out."),
        LoomFunction("cancelAwaits", kind: .action, example: "time.cancelAwaits()", summary: "Cancels all suspended actions in the current runtime."),
        LoomFunction("media", access: .app, returnType: "number", example: "state since = 0\non appear() { since = time.media() }", summary: "Monotonic time in seconds on the same clock as keyframes(since:)."),
        LoomFunction("tzOffset", ["timestamp"], parameterTypes: ["number"], optional: 1, returnType: "int", example: "time.tzOffset()", summary: "Local time zone offset from UTC in seconds at the given epoch timestamp (default now)."),
        LoomFunction("dateParts", ["timestamp", "utc"], parameterTypes: ["number", "bool"], optional: 1, returnType: "record?", example: "time.dateParts(now)", summary: "Calendar components { year, month, day, hour, minute, second, weekday, tzOffset } in local time or UTC."),
        LoomFunction("dayStart", ["year", "month", "day"], parameterTypes: ["int", "int", "int"], returnType: "int?", example: "time.dayStart(2026, 2, 1)", summary: "The Unix time at which a Gregorian calendar day starts in local time (the first valid instant when a time-zone change skips midnight), or nil for a day that does not exist, such as February 30."),
    ])

    public static let motion = LoomLibrary(name: "motion", summary: "The system's motion preferences (a source) and analytic spring curves for sampling keyframes (pure). Public.", functions: [
        LoomFunction("springRemaining", ["t", "omega", "damping"], parameterTypes: ["number", "number", "number"], returnType: "double", example: "motion.springRemaining(0.1, 21, 0.84)", summary: "The part of the way a spring released at rest still has to go after t seconds: 1 at t = 0, settling to 0. omega is the natural frequency (radians per second, sqrt(stiffness / mass)) and damping the damping ratio (below 1 it overshoots, 1 is critical). A value at time t is to + (from - to) * motion.springRemaining(t, omega, damping)."),
        LoomFunction("springImpulse", ["t", "omega", "damping"], parameterTypes: ["number", "number", "number"], returnType: "double", example: "1 - 0.14 * motion.springImpulse(t, 20, 0.45)", summary: "The displacement of an underdamped spring (damping below 1) struck at rest, scaled so its first peak is 1: 0 at t = 0, rising to 1 and ringing back to 0. A bounce of depth d is 1 - d * motion.springImpulse(t, omega, damping). 0 when damping is 1 or more."),
        LoomFunction("springSettle", ["distance", "tolerance", "omega", "damping", "rate", "limit"], parameterTypes: ["number", "number", "number", "number", "number", "number"], optional: 2, returnType: "double", example: "motion.springSettle(abs(to - from), 0.2, 21, 0.84, 120, 2)", summary: "Seconds until a spring over distance stays within tolerance of its target: scanning back from limit (default 2 s) in steps of 1 / rate (default 120), the first sample whose remaining distance exceeds tolerance, plus one step, at most limit. 0 when it never exceeds tolerance."),
        LoomFunction("springSamples", ["from", "to", "omega", "damping", "count", "duration"], parameterTypes: ["number", "number", "number", "number", "int", "number"], returnType: "[double]", example: "motion.springSamples(0, 1, 21, 1, 61, 0.5)", summary: "count values of a spring from from to to at evenly spaced times 0 … duration, the last exactly to (count 2…512): keyframes for a spring sampled on a fixed clock, .keyframes(x: motion.springSamples(0, 300, 21, 0.84, n, d), duration: d)."),
        LoomFunction("ease", ["t", "curve"], parameterTypes: ["number", "any"], returnType: "double", example: "motion.ease(0.5, \"easeInOut\")", summary: "The part of the way a timing curve has gone at t (0…1, clamped): a named curve (linear, easeIn, easeOut, easeInOut, default) or cubicBezier(x1, y1, x2, y2), as Core Animation plays it. Samples an eased track on the same clock as a spring: from + (to - from) * motion.ease(t / d, \"easeInOut\")."),
        LoomFunction("reduced", [], kind: .source, returnType: "bool", example: "state reduce = false from motion.reduced()", summary: "True while System Settings > Accessibility > Display > Reduce motion is on, updated when it changes: state reduce = false from motion.reduced(). Branch on it where legacy checks accessibilityDisplayShouldReduceMotion (a fade instead of a push or a spring)."),
    ])

    public static let p2d = LoomLibrary(name: "p2d", summary: "Physics for views inside a Physics { } container (Loom2D). Actions, public. Element ids are the bodies' .id(...) values; velocities are in points per second. They do nothing when the host doesn't link Loom2D or no body has the id.", functions: [
        LoomFunction("push", ["id", "dx", "dy"], parameterTypes: ["string", "number", "number"], kind: .action, example: "p2d.push(\"card1\", 0, -900)", summary: "Adds (dx, dy) points per second to the body's velocity and wakes it: p2d.push(\"card1\", 0, -900)."),
        LoomFunction("velocity", ["id", "vx", "vy"], parameterTypes: ["string", "number", "number"], kind: .action, example: "p2d.velocity(\"ball\", 240, -320)", summary: "Sets the body's velocity in points per second."),
        LoomFunction("glide", ["id", "x", "y", "seconds"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "p2d.glide(\"hero\", 180, 240, 0.4)", summary: "Drive a kinematic body to a point on the visible physics clock, then send on arrive(id). A glide replaces any previous glide on the same body."),
        LoomFunction("spin", ["id", "degreesPerSecond"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.spin(\"wheel\", 180)", summary: "Adds angular velocity to the body."),
        LoomFunction("place", ["id", "x", "y", "angle"], parameterTypes: ["string", "number", "number", "number"], optional: 1, kind: .action, example: "p2d.place(\"ball\", 160, 80)", summary: "Moves the body's centre to (x, y) in the container (and its angle in degrees), keeping its velocity."),
        LoomFunction("toss", ["id"], parameterTypes: ["string"], kind: .action, example: "p2d.toss(\"card1\")", summary: "Throws the body up with a random sideways velocity and spin (deterministic per world)."),
        LoomFunction("shake", ["strength"], parameterTypes: ["number"], optional: 1, kind: .action, example: "p2d.shake(800)", summary: "Kicks every dynamic body with a random impulse (strength in points per second, default 600)."),
        LoomFunction("gravity", ["x", "y"], parameterTypes: ["number", "number"], kind: .action, example: "p2d.gravity(0, 1600)", summary: "Sets the world's gravity in points per second squared and wakes every body."),
        LoomFunction("wake", [], kind: .action, example: "p2d.wake()", summary: "Wakes every body."),
        LoomFunction("reset", [], kind: .action, example: "p2d.reset()", summary: "Puts every body back at its laid-out frame with no velocity."),
        LoomFunction("burst", ["x", "y", "count", "power", "colors", "physics"], parameterTypes: ["number", "number", "int", "number", "[string]", "string"], optional: 4, kind: .action, example: "p2d.burst(180, 240, 120)", summary: "Throws confetti up from (x, y) in the container: count pieces (default 80) at up to power points per second (default 900), in up to 8 colors (theme tokens or hex; default a bright confetti palette). Drawn by one instanced Metal layer over the container, gone when they land and fade. With several Physics containers, physics is the .id of the one to burst in (default the first on screen)."),
        LoomFunction("confetti", ["count", "physics"], parameterTypes: ["int", "string"], optional: 2, kind: .action, example: "p2d.confetti(150)", summary: "Rains confetti from the top edge of the container (count pieces, default 150). With several Physics containers, physics is the .id of the one to rain in (default the first on screen)."),
        LoomFunction("steer", ["id", "x", "y", "speed", "acceleration"], parameterTypes: ["string", "number", "any", "number", "number"], optional: 1, kind: .action, example: "p2d.steer(\"cow\", 240, 120, 60)", summary: "Walks a dynamic or kinematic body to (x, y) in the container on the physics clock: it accelerates at up to acceleration points per second squared (default 4 × speed) to at most speed points per second, slows down near the point, stops there and sends on arrive(id); it keeps colliding on the way. y nil steers only x (a side view with gravity). A new steer replaces the old one; speed 0 stops. A Sprite on the body plays its walk clip while it moves and idle when it stops, and faces the way it goes. The document does nothing per frame."),
        LoomFunction("motor", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.motor(\"lift\", -80)", summary: "Sets the motor speed of the body's revolute, wheel (degrees per second) or prismatic (points per second) joints: p2d.motor(\"lift\", -80)."),
        LoomFunction("position", ["id", "everyMs"], parameterTypes: ["string", "number"], optional: 1, kind: .source, returnType: "[number]", example: "state ball = [0, 0] from p2d.position(\"ball\")", summary: "The body's centre [x, y] in container points, read back into state at most every everyMs (default 100, 0 = every frame) and once more when the world settles: state ball = [0, 0] from p2d.position(\"ball\"). Only a value that changed updates the slot."),
        LoomFunction("angle", ["id", "everyMs"], parameterTypes: ["string", "number"], optional: 1, kind: .source, returnType: "number", example: "state tilt = 0 from p2d.angle(\"plank\", 50)", summary: "The body's angle in degrees, read back like p2d.position: state tilt = 0 from p2d.angle(\"plank\", 50)."),
        LoomFunction("positions", ["everyMs"], parameterTypes: ["number"], optional: 1, kind: .source, returnType: "[string: [number]]", example: "state where = [:] from p2d.positions()", summary: "Every body with an .id as a record id: [x, y, angle], read back like p2d.position (default every 250 ms): state where = [:] from p2d.positions()."),
        LoomFunction("regionQuery", ["x1", "y1", "x2", "y2"], parameterTypes: ["number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named bodies overlapping the axis-aligned rectangle in container points."),
        LoomFunction("pointQuery", ["x", "y"], parameterTypes: ["number", "number"], returnType: "string?", example: "let hit = p2d.pointQuery(x, y)", summary: "In an action: the id of the body under (x, y) in container points, or nil: let hit = p2d.pointQuery(x, y)."),
        LoomFunction("raycast", ["x1", "y1", "x2", "y2", "layers"], parameterTypes: ["number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.raycast(x1, y1, x2, y2)", summary: "In an action: the first body hit by the segment from (x1, y1) to (x2, y2) in container points as [\"id\": id, \"x\": x, \"y\": y, \"nx\": nx, \"ny\": ny], or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("shapeCast", ["radius", "x1", "y1", "x2", "y2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.shapeCast(12, x1, y1, x2, y2)", summary: "In an action: sweeps a circle of radius points from (x1, y1) to (x2, y2) and returns the first rigid body it touches as [\"id\": id, \"x\": x, \"y\": y, \"fraction\": f] (the circle's centre at contact, f from 0 to 1 along the sweep), or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("force", ["id", "fx", "fy", "x", "y"], parameterTypes: ["string", "number", "number", "number", "number"], optional: 2, kind: .action, example: "p2d.force(\"kite\", 0, -900)", summary: "Applies a force (kg·points/s²) for the next physics step at the body's centre or at the container point (x, y). Call it from on fixedTick."),
        LoomFunction("torque", ["id", "torque"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.torque(\"wheel\", 5000)", summary: "Applies a torque (kg·points²/s²) for the next physics step."),
        LoomFunction("boxCast", ["width", "height", "x1", "y1", "x2", "y2", "layers", "ignore", "oneWay"], parameterTypes: ["number", "number", "number", "number", "number", "number", "any", "string", "bool"], optional: 3, returnType: "record?", example: "let hit = p2d.boxCast(20, 30, x, y, x + dx, y + dy, [\"ground\"], \"hero\")", summary: "In an action: sweeps an axis-aligned box width × height points with its centre from (x1, y1) to (x2, y2) and returns the first solid shape it touches as [\"id\":, \"x\":, \"y\": (the box centre at contact), \"fraction\": 0…1 along the sweep, \"nx\":, \"ny\": (the contact normal out of the obstacle), \"vx\":, \"vy\": (the obstacle's velocity, for moving platforms), \"oneWay\":], or nil. layers limits the obstacles, ignore skips one body (the mover itself), and oneWay: true also stops on one-way platforms when the box moves down onto them. The building block for kinematic character controllers written in Loom."),
        LoomFunction("keys", [], returnType: "[string]", example: "let held = p2d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the container focuses it for keys."),
        LoomFunction("body", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.body(\"hero\")", summary: "In an action: the body's state at the last step as [\"x\": x, \"y\": y, \"angle\": degrees, \"vx\": vx, \"vy\": vy] (centre in container points, velocity in points per second), or nil: let hero = p2d.body(\"hero\")."),
        LoomFunction("input", ["id", "move", "jump", "down"], parameterTypes: ["string", "number", "bool", "bool"], optional: 2, kind: .action, example: "p2d.input(\"hero\", 1, true)", summary: "Holds the input of a .body(.platformer) character until the next call: move -1…1, jump held (a press is buffered, a release cuts the jump short), down held (down with a jump drops through a one-way platform). It adds to the arrow keys when the character has keys: true."),
        LoomFunction("controller", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.controller(\"hero\")", summary: "In an action: a .body(.platformer) character as [\"x\", \"y\", \"vx\", \"vy\", \"grounded\", \"state\", \"facing\", \"wall\", \"coyote\"] (centre and velocity in container points; state is \"idle\", \"run\", \"jump\" or \"fall\"), or nil."),
        LoomFunction("play", ["id", "clip", "restart"], parameterTypes: ["string", "string", "bool"], optional: 1, kind: .action, example: "p2d.play(\"hero\", \"attack\", true)", summary: "Switches a Sprite to a clip of its sprite sheet (restart: true replays it from the first frame). The Sprite's clip: argument takes over again when its value changes."),
        LoomFunction("cameraShake", ["amount"], parameterTypes: ["number"], optional: 1, kind: .action, example: "p2d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the Physics(camera:) shake; the offset grows with trauma squared and decays at the camera's shakeDecay per second."),
        LoomFunction("camera", [], returnType: "record?", example: "let view = p2d.camera()", summary: "In an action: the visible world rectangle of a Physics(camera:) container as [\"x\", \"y\", \"w\", \"h\"] in container points, or nil without a camera."),
        LoomFunction("time", [], returnType: "double", example: "let t = p2d.time()", summary: "In an action: the fixed-step game time in seconds (physics steps × step length, scaled by timeScale and stopped while paused)."),
        LoomFunction("path", ["x1", "y1", "x2", "y2", "diagonal"], parameterTypes: ["number", "number", "number", "number", "bool"], optional: 1, returnType: "[[number]]?", example: "let route = p2d.path(hx, hy, x, y)", summary: "In an action: an A* path over the collision grid of the container's Tilemaps from (x1, y1) to (x2, y2) in container points, as a list of [x, y] tile centres (straightened where the line is clear), or nil when no path exists. diagonal (default true) allows corner-safe diagonal steps."),
        LoomFunction("tile", ["x", "y", "layer"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "int", example: "let gid = p2d.tile(x, y, \"ground\")", summary: "In an action: the tile id at a container point (the first colliding layer, or the named layer), 0 for empty."),
        LoomFunction("setTile", ["x", "y", "id", "layer"], parameterTypes: ["number", "number", "int", "string"], optional: 1, kind: .action, example: "p2d.setTile(x, y, 0, \"ground\")", summary: "Changes the tile at a container point (0 clears it). The tile's chunk is redrawn and its colliders are merged again on the next step."),
        LoomFunction("objects", ["type"], parameterTypes: ["string"], optional: 1, returnType: "[record]", example: "let spawns = p2d.objects(\"spawn\")", summary: "In an action: the object layer entries of the container's Tilemaps (Tiled points and rectangles) as [\"id\", \"name\", \"type\", \"x\", \"y\", \"w\", \"h\", \"props\"] in container points, optionally only those of a type."),
        LoomFunction("jump", ["id", "power", "spin"], parameterTypes: ["string", "number", "number"], optional: 2, kind: .action, example: "p2d.jump(\"msg\")", summary: "Throws the body up with a random sideways velocity and spin; on a Text with .letters every letter jumps on its own spring and settles back into the static text: .onHover { if hovering { p2d.jump(\"msg\") } }. power in points per second (default 520), spin in degrees per second (default 540)."),
    ])

    public static let g3d = LoomLibrary(name: "g3d", summary: "Queries and physics actions for a Metal Scene3D(camera:) (Loom3D), public. Ids are the nodes' .id(...) values, positions are in world units. They read the scene of the view whose handler runs and return nil when the host doesn't link Loom3D or nothing matches.", functions: [
        LoomFunction("height", ["x", "z", "id"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "number?", example: "let y = g3d.height(4, 2, \"ground\")", summary: "Reads the visible surface height at world x and z. Omit id to use the first terrain. Returns nil outside the grid."),
        LoomFunction("normal", ["x", "z", "id"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "[number]?", example: "let slope = g3d.normal(4, 2)", summary: "Reads the world-space unit face normal at the terrain surface or nil outside the grid. Omit id to use the first terrain."),
        LoomFunction("sculpt", ["id", "x", "z", "radius", "amount"], parameterTypes: ["string", "number", "number", "number", "number"], kind: .action, example: "g3d.sculpt(\"ground\", 4, 2, 3, 0.5)", summary: "Raises or lowers terrain with a smooth radial falloff, updates affected chunks and wakes bodies. Changing the terrain arguments resets edits."),
        LoomFunction("position", ["id"], parameterTypes: ["string"], returnType: "[number]?", example: "let p = g3d.position(\"hero\")", summary: "In an action: the node's world position [x, y, z] at this frame (moving nodes included), or nil: let p = g3d.position(\"hero\")."),
        LoomFunction("hit", ["id", "tag", "margin"], parameterTypes: ["string", "string", "number"], optional: 1, returnType: "string?", example: "let hit = g3d.hit(\"hero\", \"car\", 0.1)", summary: "In an action: the id of the first node with .tag(tag) whose world box overlaps the box of node id (both shrunk by margin world units in x and z), or nil: if g3d.hit(\"hero\", \"car\", 0.1) != nil { dead = true }."),
        LoomFunction("pick", ["x", "y", "point"], parameterTypes: ["number", "number", "bool"], optional: 1, returnType: "any", example: "let hit = g3d.pick(x, y, true)", summary: "Returns the nearest node id under a scene point, or nil. Pass true for a record containing id and world x, y, z. Terrain hits follow the triangles and step walls."),
        LoomFunction("velocity", ["id"], parameterTypes: ["string"], returnType: "[number]?", example: "let v = g3d.velocity(\"ball\")", summary: "In an action: the linear velocity [vx, vy, vz] of the node's .body3d in world units per second, or nil."),
        LoomFunction("pointQuery", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], returnType: "string?", summary: "Returns a named physics body containing the world point, or nil."),
        LoomFunction("regionQuery", ["x1", "y1", "z1", "x2", "y2", "z2"], parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named physics bodies overlapping the axis-aligned world box."),
        LoomFunction("raycast", ["x1", "y1", "z1", "x2", "y2", "z2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.raycast(0, 2, 0, 0, -2, 0)", summary: "In an action: the first .body3d shape hit by the segment from (x1, y1, z1) to (x2, y2, z2) as [\"id\": id, \"x\": x, \"y\": y, \"z\": z, \"nx\": nx, \"ny\": ny, \"nz\": nz], or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("shapeCast", ["radius", "x1", "y1", "z1", "x2", "y2", "z2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.shapeCast(0.3, 0, 2, 0, 0, -2, 0)", summary: "In an action: sweeps a sphere of radius world units from (x1, y1, z1) to (x2, y2, z2) and returns the first rigid body as [\"id\":, \"x\":, \"y\":, \"z\":, \"nx\":, \"ny\":, \"nz\":, \"fraction\":] (the sphere centre at contact), or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("push", ["id", "dx", "dy", "dz"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.push(\"ball\", 0, 6, 0)", summary: "Adds (dx, dy, dz) world units per second to the body's velocity and wakes it: g3d.push(\"ball\", 0, 6, 0)."),
        LoomFunction("impulse", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.impulse(\"crate\", 2, 0, 0)", summary: "Applies a linear impulse (kg·units/s) at the body's centre of mass, so heavier bodies move less."),
        LoomFunction("setVelocity", ["id", "vx", "vy", "vz"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.setVelocity(\"ball\", 0, 0, -4)", summary: "Sets the body's linear velocity in world units per second."),
        LoomFunction("spin", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.spin(\"top\", 0, 360, 0)", summary: "Adds angular velocity in degrees per second about the world axes."),
        LoomFunction("place", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.place(\"ball\", 0, 2, 0)", summary: "Moves the body to (x, y, z), keeping its rotation, with no velocity."),
        LoomFunction("gravity", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], kind: .action, example: "g3d.gravity(0, -9.81, 0)", summary: "Sets the scene's gravity in world units per second squared and wakes every body."),
        LoomFunction("drive", ["id", "throttle", "steer", "brake"], parameterTypes: ["string", "number", "number", "number"], optional: 2, kind: .action, example: "g3d.drive(\"car\", 1, -0.5)", summary: "Drives a .body3d(.vehicle): throttle -1…1 (reverse to full), steer -1…1 (left to right of the steer: angle), brake 0…1; it holds until the next drive."),
        LoomFunction("vehicle", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let car = g3d.vehicle(\"car\")", summary: "In an action: [\"speed\": forward speed, \"wheels\": n, \"contacts\": wheels on the ground, \"steer\": degrees] for a vehicle, or nil."),
        LoomFunction("walk", ["id", "vx", "vz"], parameterTypes: ["string", "number", "number"], kind: .action, example: "g3d.walk(\"hero\", 3, 0)", summary: "Sets the horizontal walking velocity of a .body3d(.character) in units per second; it keeps walking until the next walk: g3d.walk(\"hero\", 3, 0)."),
        LoomFunction("jump", ["id", "speed"], parameterTypes: ["string", "number"], optional: 1, kind: .action, example: "g3d.jump(\"hero\")", summary: "Makes a grounded .body3d(.character) jump with its jump: speed (or speed) in units per second; ignored in the air."),
        LoomFunction("grounded", ["id"], parameterTypes: ["string"], returnType: "bool?", example: "if g3d.grounded(\"hero\") == true { … }", summary: "In an action: whether the character stands on walkable ground, or nil for a node that is not a character."),
        LoomFunction("keys", [], returnType: "[string]", example: "let held = g3d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the scene focuses it for keys."),
        LoomFunction("body", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let b = g3d.body(\"bird\")", summary: "In an action: the body's state on the current physics step as [\"position\":, \"center\":, \"rotation\": [x, y, z, w], \"velocity\":, \"spin\": rad/s, \"forward\": -z, \"up\": +y, \"right\": +x, \"mass\":, \"awake\":] (vectors are [x, y, z] lists in world space), or nil."),
        LoomFunction("contacts", ["id"], parameterTypes: ["string"], returnType: "list", example: "for c in g3d.contacts(\"bird\") { … }", summary: "In an action: the shapes touching the body now (contact stay), up to 16, as [\"id\":, \"normal\": [x, y, z] pointing into the body, \"point\":, \"impulse\":]."),
        LoomFunction("overlap", ["center", "radius", "layers"], parameterTypes: ["any", "number", "any"], optional: 1, returnType: "list", example: "g3d.overlap([0, 1, 0], 2, [\"ground\"])", summary: "In an action: ids of bodies within radius of the [x, y, z] centre (up to 64, sorted); layers limits them."),
        LoomFunction("tickBudget", [], returnType: "record", example: "g3d.tickBudget().frozen", summary: "In an action: [\"budgetMs\":, \"lastMs\":, \"maxMs\":, \"frozen\":, \"diagnostic\":] for the document's on fixedTick; it freezes after repeated overruns."),
        LoomFunction("setCamera", ["eye", "target", "up", "fov"], parameterTypes: ["any", "any", "any", "number"], optional: 4, kind: .action, example: "g3d.setCamera([0, 5, 10], [0, 0, 0], [0, 1, 0])", summary: "Places the camera at eye [x, y, z] looking at target with the up vector (roll) and fov in degrees, overriding Scene3D(camera:) until g3d.setCamera() with no arguments. Call it from on tick for smooth motion; camera behaviours (chase, orbit) are written in Loom, see loom:chase."),
        LoomFunction("force", ["id", "force", "at"], parameterTypes: ["string", "any", "any"], optional: 1, kind: .action, example: "g3d.force(\"bird\", [0, 9.81, 0])", summary: "Applies a world-space force [x, y, z] in newtons for the current physics step, at the body's centre of mass or at the world point at:. Call it from on fixedTick."),
        LoomFunction("torque", ["id", "torque"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.torque(\"bird\", [0, 1, 0])", summary: "Applies a world-space torque [x, y, z] in newton-metres for the current physics step."),
        LoomFunction("applyImpulse", ["id", "impulse", "at"], parameterTypes: ["string", "any", "any"], optional: 1, kind: .action, example: "g3d.applyImpulse(\"bird\", [0, 2, 0])", summary: "Applies a world-space linear impulse [x, y, z] at the centre of mass or the world point at:."),
        LoomFunction("angularImpulse", ["id", "impulse"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.angularImpulse(\"top\", [0, 1, 0])", summary: "Applies a world-space angular impulse [x, y, z]."),
        LoomFunction("setSpin", ["id", "spin"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.setSpin(\"bird\", [0, 0, 0])", summary: "Sets the body's angular velocity [x, y, z] in radians per second."),
        LoomFunction("orient", ["id", "rotation"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.orient(\"bird\", [0, 0, 0, 1])", summary: "Sets the body's rotation to the quaternion [x, y, z, w], keeping its position."),
        LoomFunction("motor", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.motor(\"hinge\", 90)", summary: "Sets the motor speed of the body's .joint3d hinges (degrees per second) and sliders (units per second)."),
        LoomFunction("wake", [], kind: .action, example: "g3d.wake()", summary: "Wakes every body."),
        LoomFunction("reset", [], kind: .action, example: "g3d.reset()", summary: "Puts every body back where the document places it, with no velocity."),
        LoomFunction("cameraShake", ["amount"], parameterTypes: ["number"], optional: 1, kind: .action, example: "g3d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the follow camera's shake (amplitude shake: world units, decaying at shakeDecay per second)."),
        LoomFunction("navPath", ["x1", "y1", "z1", "x2", "y2", "z2"], parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[[number]]?", example: "let route = g3d.navPath(0, 0, 0, 6, 1, -4)", summary: "In an action: the shortest path over the scene's navmesh (the top faces of nodes with .navmesh()) as a list of [x, y, z] corners, from and to the nearest points on the mesh, or nil when they aren't connected."),
        LoomFunction("navNearest", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], returnType: "[number]?", example: "let p = g3d.navNearest(x, 0, z)", summary: "In an action: the nearest point [x, y, z] on the scene's navmesh, or nil without one."),
        LoomFunction("navigate", ["id", "x", "y", "z", "speed"], parameterTypes: ["string", "number", "number", "number", "number"], optional: 1, kind: .action, example: "g3d.navigate(\"hero\", 4, 0, -3, 3)", summary: "Walks a .body3d(.character) along the navmesh path to the point at speed units per second (default 3), steering with g3d.walk on every physics step; on arrive3d(id) runs when it gets there. g3d.walk cancels it."),
        LoomFunction("path", ["grid", "from", "to", "radius"], parameterTypes: ["string", "[number]", "[number]", "number"], optional: 1, returnType: "[[number]]?", example: "let route = g3d.path(\"farm\", [x, z], [tx, tz], 0.3)", summary: "In an action: a walking route over the NavGrid with that .id from [x, z] to [x, z] for an agent of radius world units (default 0, at most 4 cells), as smoothed [x, z] waypoints starting at from. It keeps radius away from blocked: shapes; when the target is blocked or cut off it ends at the nearest point it can reach. nil when nothing near from is free or the scene's path budget is spent."),
        LoomFunction("reachable", ["grid", "from", "to", "radius"], parameterTypes: ["string", "[number]", "[number]", "number"], optional: 1, returnType: "bool?", example: "let ok = g3d.reachable(\"farm\", [hx, hz], [x, z], 0.3)", summary: "In an action: whether an agent of radius can walk on the NavGrid from [x, z] to a free [x, z]; nil when the grid is missing or the scene's path budget is spent."),
        LoomFunction("nearestFree", ["grid", "point", "radius"], parameterTypes: ["string", "[number]", "number"], optional: 1, returnType: "[number]?", example: "let spot = g3d.nearestFree(\"farm\", [x, z], 0.3)", summary: "In an action: the point [x, z] itself when an agent of radius fits there on the NavGrid, otherwise the centre of the nearest cell where it fits, or nil."),
        LoomFunction("time", [], returnType: "double", example: "let t = g3d.time()", summary: "In an action: the scene clock in seconds, rounded to 0.1 ms. It advances only while the scene runs, so it stops while the scene is paused, over its frame budget or hidden; it is not wall time."),
        LoomFunction("fixedTime", [], returnType: "double", example: "let t = g3d.fixedTime()", summary: "In an action: the fixed-step physics time in seconds (scaled by timeScale, stopped while paused)."),
        LoomFunction("play", ["id", "clip", "loop", "blend", "speed"], parameterTypes: ["string", "string", "bool", "number", "number"], optional: 3, kind: .action, example: "g3d.play(\"hero\", \"run\", true, 0.2)", summary: "Starts playing an animation clip on a Model node, optionally looping, cross-fading over blend seconds, and setting speed."),
        LoomFunction("stop", ["id"], parameterTypes: ["string"], kind: .action, example: "g3d.stop(\"hero\")", summary: "Stops skeletal animation playback on a Model node."),
        LoomFunction("setSpeed", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.setSpeed(\"hero\", 1.5)", summary: "Sets playback speed multiplier on a Model node."),
        LoomFunction("setTime", ["id", "seconds"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.setTime(\"hero\", 0.4)", summary: "Seeks the active animation clip on a Model node to a time in seconds."),
        LoomFunction("jointPosition", ["id", "joint"], parameterTypes: ["string", "string"], returnType: "[number]?", example: "let hand = g3d.jointPosition(\"hero\", \"rightHand\")", summary: "In an action: returns the world position [x, y, z] of a joint on a Model node, or nil."),
        LoomFunction("clips", ["id"], parameterTypes: ["string"], returnType: "[string]", example: "let list = g3d.clips(\"hero\")", summary: "In an action: returns the animation clip names available on a Model node."),
        LoomFunction("joints", ["id"], parameterTypes: ["string"], returnType: "[string]", example: "let names = g3d.joints(\"hero\")", summary: "In an action: returns the joint names of a Model node's skeleton."),
    ])

    public static let audio = LoomLibrary(name: "audio", summary: "Game sound (LoomAudio): one-shot effects, loops, music with crossfades, volumes and 2D/3D positional sound, public. Names are sounds of the plugin package's assets/ (\"jump.wav\" or \"jump\"), sounds the host registered, or built-in ones (\"builtin:coin\"). Keys name loops started with audio.start; ids are elements' .id(...) values. They do nothing when the host doesn't link LoomAudio.", functions: [
        LoomFunction("play", ["name", "volume", "pan", "pitch"], parameterTypes: ["string", "number", "number", "number"], optional: 3, kind: .action, permission: "audio", example: "audio.play(\"builtin:coin\")", summary: "Plays a sound once: volume 0…1 (default 1), pan -1 (left)…1 (right), pitch 0.25…4 (playback rate, default 1). A sound already playing as many times as its voice limit stops its oldest copy."),
        LoomFunction("playAt", ["name", "position", "volume", "pitch"], parameterTypes: ["string", "[number]", "number", "number"], optional: 2, kind: .action, permission: "audio", example: "audio.playAt(\"builtin:hit\", [x, y])", summary: "Plays a sound once at a point: [x, y] in points of the view for 2D (panned and attenuated from the listener), [x, y, z] in world units in a Scene3D."),
        LoomFunction("playOn", ["id", "name", "volume", "pitch"], parameterTypes: ["string", "string", "number", "number"], optional: 2, kind: .action, permission: "audio", example: "audio.playOn(\"hero\", \"builtin:jump\")", summary: "Plays a sound once at the element or 3D node with that id, following it while it plays."),
        LoomFunction("start", ["key", "name", "volume", "pitch", "id"], parameterTypes: ["string", "string", "number", "number", "string"], optional: 3, kind: .action, permission: "audio", example: "audio.start(\"engine\", \"builtin:engine\", 0.6)", summary: "Starts a looping sound under key (replacing a loop with the same key); with id it follows that element or 3D node."),
        LoomFunction("stop", ["key", "fade"], parameterTypes: ["string", "number"], optional: 1, kind: .action, permission: "audio", example: "audio.stop(\"engine\")", summary: "Stops the loop with that key, or every voice of the sound with that name, fading out over fade seconds (default 0.05)."),
        LoomFunction("set", ["key", "volume", "pitch"], parameterTypes: ["string", "number", "number"], optional: 1, kind: .action, permission: "audio", example: "audio.set(\"engine\", 0.8, 1 + speed / 20)", summary: "Changes the volume and pitch of the loop with that key."),
        LoomFunction("music", ["name", "fade", "volume", "loop"], parameterTypes: ["string", "number", "number", "bool"], optional: 3, kind: .action, permission: "audio", example: "audio.music(\"builtin:music2\", 1.5)", summary: "Plays music, crossfading from the current track over fade seconds (default 1). Loops unless loop is false. The same track keeps playing."),
        LoomFunction("stopMusic", ["fade"], parameterTypes: ["number"], optional: 1, kind: .action, permission: "audio", example: "audio.stopMusic(2)", summary: "Fades the music out over fade seconds (default 1)."),
        LoomFunction("volume", ["bus", "value"], parameterTypes: ["string", "number"], kind: .action, permission: "audio", example: "audio.volume(\"music\", 0.4)", summary: "Sets the volume 0…1 of the \"master\", \"music\" or \"effects\" bus of this view."),
        LoomFunction("pause", [], kind: .action, permission: "audio", example: "audio.pause()", summary: "Pauses every sound and the music of this view where they are."),
        LoomFunction("resume", [], kind: .action, permission: "audio", example: "audio.resume()", summary: "Resumes what audio.pause() paused."),
        LoomFunction("stopAll", [], kind: .action, permission: "audio", example: "audio.stopAll()", summary: "Stops every sound of this view (not the music)."),
        LoomFunction("preload", ["names"], parameterTypes: ["[string]"], kind: .action, permission: "audio", example: "audio.preload([\"jump\", \"coin\"])", summary: "Decodes and prepares sounds now so their first play starts without delay."),
        LoomFunction("duration", ["name"], parameterTypes: ["string"], returnType: "double?", permission: "audio", example: "let d = audio.duration(\"jump\")", summary: "In an action: the sound's length in seconds, or nil when it isn't available."),
        LoomFunction("playing", ["key"], parameterTypes: ["string"], returnType: "bool", permission: "audio", example: "if !audio.playing(\"engine\") { … }", summary: "In an action: whether the loop with that key, or any voice of the sound with that name, is playing."),
        LoomFunction("voices", [], returnType: "int", permission: "audio", example: "let n = audio.voices()", summary: "In an action: the number of voices this view is playing."),
    ])

    public static let scroll = LoomLibrary(name: "scroll", summary: "Scrolling a ScrollView from an action, public: to an edge, to an element or to an offset. The scroll happens after the action's changes are laid out, so a row the action appends can be the target. Ids are .id(...) values; a row of a lazy list that is not realised yet is realised first. Read the offset with ScrollView(offset: $y) and the extents with .geometry($g).", functions: [
        LoomFunction("to", ["id", "anchor", "animated", "offset"], parameterTypes: ["string", "string", "bool", "number"], optional: 3, kind: .action, example: "scroll.to(\"chat\", \"bottom\")", summary: "When id names a ScrollView: scrolls it to an edge, anchor \"top\" (the default) or \"bottom\" (\"leading\" or \"trailing\" for a horizontal one); \"bottom\" also pins a ScrollView(anchor: .bottom) list to the bottom again. When id names a view inside a ScrollView: scrolls the nearest one so the view is shown, anchor \"nearest\" (the default: only as far as needed), \"top\", \"center\" or \"bottom\", then offset points further (default 0) along the scroll axis, clamped to the content. animated defaults to true. Does nothing when no view has the id."),
        LoomFunction("by", ["id", "delta", "animated"], parameterTypes: ["string", "number", "bool"], optional: 1, kind: .action, example: "scroll.by(\"article\", -50)", summary: "Scrolls the ScrollView with that id by delta points from its current offset (negative scrolls up or toward the leading edge), clamped to its content. animated defaults to true."),
        LoomFunction("toOffset", ["id", "offset", "animated"], parameterTypes: ["string", "number", "bool"], optional: 1, kind: .action, example: "scroll.toOffset(\"feed\", 0, false)", summary: "Scrolls the ScrollView with that id to offset points from its top (from its leading edge when horizontal), clamped to its content. animated defaults to true."),
        LoomFunction("reveal", ["id", "gap", "animated"], parameterTypes: ["string", "number", "bool"], optional: 2, kind: .action, example: "scroll.reveal(\"row-42\", 16, false)", summary: "Scrolls the vertical ScrollView around the view with that id so that the view starts gap points (default 0) under its top content inset. Does nothing while all of the view shows between the content insets, or when no view has the id. animated defaults to true."),
    ])

    public static let haptic = LoomLibrary(name: "haptic", summary: "Force Touch trackpad feedback (NSHapticFeedbackManager), public, no grant. A tap is felt only while a finger rests on a Force Touch trackpad; elsewhere (a mouse, a Mac without one) it does nothing. Nothing plays while the view is hidden, occluded or minimised or the app is in the background. Untrusted and user documents (add-ons) feel it only as the result of a user action: within 2 s of a click, key or command the view handled, at most 4 calls per action and 8 taps a second; app documents have no action rule and 30 taps a second.", functions: [
        LoomFunction("tap", ["kind", "timing"], parameterTypes: ["string", "string"], optional: 2, kind: .action, example: "haptic.tap(\"levelChange\")", summary: "Plays one tap: kind \"generic\" (the default), \"alignment\" (a snap into place) or \"levelChange\" (a step to a new level, the strongest). timing \"now\" (the default) or \"drawCompleted\", which waits for the window's next display pass so the tap lands with the frame that shows the change."),
        LoomFunction("pattern", ["steps"], parameterTypes: ["[any]"], kind: .action, example: "haptic.pattern([\"generic\", 60, \"generic\", 120, \"levelChange\"])", summary: "Plays a short rhythm: each string is a tap of that kind, each number a pause in milliseconds before the next tap (taps are at least 20 ms apart). At most 8 taps within 1 s for untrusted and user documents (16 within 2 s for app documents); later steps are dropped. A new pattern replaces the one still playing, and a tap is skipped when the view is hidden by then."),
    ])

    public static let effects = LoomLibrary(name: "effects", summary: "One-shot overlay effects drawn above the document and its native views, public: an animation played once at an element, and a parabolic flight of a picture from one place to an element. Names go to the host's overlay effect factory (LoomView.overlayEffects); without a factory, or for a name it doesn't know, nothing is drawn and the completion event still arrives. Overlays never take clicks.", functions: [
        LoomFunction("play", ["name", "at", "options"], parameterTypes: ["string", "string", "record"], optional: 1, kind: .action, example: "effects.play(\"effect:7\", \"row-7\", [\"size\": 80, \"anchor\": \"trailing\", \"inset\": 14])", summary: "Plays the effect once above the element with id at: its centre sits at anchor (\"center\" or an edge such as \"trailing\"), inset points in from that edge, at size (a number or [w, h]; default the element's size), and removes it when the host reports it finished or after duration seconds (default 3). then names an on handler called when it is removed."),
        LoomFunction("fly", ["name", "from", "to", "options"], parameterTypes: ["any", "any", "string", "record"], optional: 1, kind: .action, example: "effects.fly(\"sticker:7\", origin, \"status\", [\"then\": \"landed\"])", summary: "Flies the picture from a rect [x, y, w, h] in the view's points (or an element id) to the centre of the element with id to along a parabola that bends elevation points (default 50) away from the target's side, growing to scale (default 2) halfway, in duration seconds (default 0.2, linear), then removes it and calls the on handler named then. size defaults to the target's size. With Reduce Motion it doesn't fly and calls then at once."),
    ])

    public static let theme = LoomLibrary(name: "theme", summary: "The view's live theme and backing scale as values, for documents that hand colours to a shader or a native renderer as numbers, key a cache by the theme, or snap to device pixels. Sources only, public; components and key update when the view's theme changes (light and dark, palette, accent), scale when the view moves to a screen with another backing scale.", functions: [
        LoomFunction("components", ["color"], parameterTypes: ["any"], kind: .source, returnType: "[number]?", example: "state ink = [0, 0, 0, 1] from theme.components(.text)", summary: "The sRGB [r, g, b, a] (0...1) of a colour (a theme token, a hex string, a light|dark pair, mixColors or color(...) value) resolved against the view's current theme, or a list of them for a list of colours: state inks = [] from theme.components([.text, .accent]). nil for a colour the theme doesn't know."),
        LoomFunction("key", [], kind: .source, returnType: "int", example: "state themeKey = 0 from theme.key()", summary: "An opaque integer that changes whenever the theme's colours, fonts or light/dark mode change, for cache keys such as a Media name. It is not stable across launches; compare it, never store it."),
        LoomFunction("scale", [], kind: .source, returnType: "double", example: "state scale = 2 from theme.scale()", summary: "The backing scale the view renders at (2 on Retina, 1 on a standard display), updated when its window moves to a screen with another one, for snapping positions to device pixels (floor(y * scale) / scale) or sizing a raster. Instead of a scale a library hands the document. Without a view (loom test) the state keeps its initial value."),
    ])

    public static var pluginActions: [String: ([Value], LoomCall) -> Void] = [:]
    public static var pluginQueries: [String: ([Value]) -> Value] = [:]
    static func trimCharacters(_ text: String) -> String {
        var string = text.replacingOccurrences(of: "\u{2028}", with: "\n")
        while !string.isEmpty, let range = string.rangeOfCharacter(from: .whitespacesAndNewlines), range.lowerBound == string.startIndex {
            string = String(string[range.upperBound...])
        }
        while !string.isEmpty, let range = string.rangeOfCharacter(from: .whitespacesAndNewlines, options: .literal, range: string.index(before: string.endIndex)..<string.endIndex) {
            string = String(string[..<range.lowerBound])
        }
        return string
    }

    public static var scopedPluginQueries: [String: ([Value], AnyObject?) -> Value] = [:]
    public static var environmentQueries: [String: ([Value], LoomEnvironment?) -> Value] = {
        var queries: [String: ([Value], LoomEnvironment?) -> Value] = [:]
        #if canImport(AppKit) && canImport(CoreText)
        queries["text.drawingSize"] = { args, env in
            LoomTextMeasure.drawingSize(args.first?.text ?? "", font: args.count > 1 ? args[1] : .null, fonts: env as? LoomTextFontProvider)
        }
        queries["text.measure"] = { args, env in
            if let rendered = LoomTextMeasure.rendererMeasure(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, layout: env as? LoomSpanTextLayout) {
                return LoomTextMeasure.value(rendered)
            }
            return LoomTextMeasure.value(LoomTextMeasure.measure(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, fonts: env as? LoomTextFontProvider))
        }
        queries["text.frames"] = { args, env in
            LoomTextMeasure.frameValues(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, fonts: env as? LoomTextFontProvider)
        }
        queries["text.containerSize"] = { args, env in
            LoomTextMeasure.containerValue(args.first?.text ?? "", font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, fonts: env as? LoomTextFontProvider)
        }
        queries["text.size"] = { args, env in
            LoomTextMeasure.value(LoomTextMeasure.measure(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, exact: true, fonts: env as? LoomTextFontProvider))
        }
        queries["text.clusters"] = { args, env in
            LoomTextMeasure.clusterValues(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, fonts: env as? LoomTextFontProvider)
        }
        #endif
        return queries
    }()
    public static var pluginSources: [String: ([Value], LoomCall, @escaping (Value) -> Void) -> () -> Void] = [:]

    public static var reduceMotionOverride: Bool?

    public static var reduceMotionSource: (current: () -> Bool, observe: (@escaping () -> Void) -> () -> Void)?

    public static var reduceMotion: Bool { reduceMotionOverride ?? reduceMotionSource?.current() ?? false }

    static let minimumTickMs = 33.0
    static var clockFactory: ((Double, Bool, @escaping () -> Bool) -> () -> Void)?

    static let maximumClockIntervalSeconds = 9_000_000_000.0

    static func clock(intervalMs: Double, aligned: Bool, fire: @escaping () -> Bool) -> () -> Void {
        let milliseconds = max(minimumTickMs, intervalMs.isFinite ? intervalMs : 1000)
        let interval = min(milliseconds / 1000, maximumClockIntervalSeconds)
        if let clockFactory { return clockFactory(interval * 1000, aligned, fire) }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let leeway = DispatchTimeInterval.milliseconds(Int(min(interval * 100, 50)))
        let untilMultiple = { interval - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: interval) }
        let tick = { if !fire() { timer.cancel() } }
        timer.setEventHandler(handler: tick)
        #if canImport(Darwin)
        if aligned {
            let align = { timer.schedule(wallDeadline: .now() + untilMultiple(), repeating: interval, leeway: leeway) }
            align()
            let token = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { _ in
                tick()
                align()
            }
            timer.resume()
            return {
                NotificationCenter.default.removeObserver(token)
                timer.cancel()
            }
        }
        #endif
        timer.schedule(deadline: .now() + (aligned ? untilMultiple() : interval), repeating: interval, leeway: leeway)
        timer.resume()
        return { timer.cancel() }
    }

    private static let formatLock = NSLock()
    private static let utcTimeZone = TimeZone(secondsFromGMT: 0) ?? .current
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utcTimeZone
        return calendar
    }()
    private static var cachedLocalTimeZone: TimeZone = .current
    private static var localCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = cachedLocalTimeZone
        return calendar
    }()

    static let grouping: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = LoomEnvironmentDefaults.locale
        f.numberStyle = .decimal
        LoomLocaleFormatters.applyGrouping(to: f, locale: LoomEnvironmentDefaults.locale)
        return f
    }()

    static let dateTimeFormatter = clockFormatter(includeDate: true)
    static let timeFormatter = clockFormatter(includeDate: false)

    static func clockFormatter(includeDate: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> DateFormatter {
        let f = DateFormatter()
        if let locale = environment["LOOM_CLOCK_LOCALE"], !locale.isEmpty {
            f.locale = Locale(identifier: locale)
        } else {
            f.locale = .autoupdatingCurrent
        }
        f.timeZone = .autoupdatingCurrent
        f.doesRelativeDateFormatting = includeDate
        f.dateStyle = includeDate ? .medium : .none
        f.timeStyle = .short
        return f
    }

    private static let byteUnits = ["B", "KB", "MB", "GB", "TB"]
    private static let percentFormats = ["%.0f%%", "%.1f%%", "%.2f%%", "%.3f%%", "%.4f%%"]

    struct Currency {
        let symbol: String
        let thousands: String
        let decimal: String
        let left: Bool
        let space: Bool
        let digits: Int
        let unit: UInt

        init(symbol: String, thousands: String, decimal: String, left: Bool, space: Bool, digits: Int) {
            self.symbol = symbol
            self.thousands = thousands
            self.decimal = decimal
            self.left = left
            self.space = space
            self.digits = digits
            var factor: UInt = 1
            for _ in 0 ..< digits { factor *= 10 }
            self.unit = factor
        }
    }

    private static let defaultCurrency = Currency(symbol: "$", thousands: ",", decimal: ".", left: true, space: false, digits: 2)

    private static func resolvedCurrency(_ code: String) -> Currency {
        if let direct = currencies[code] { return direct }
        if code.utf8.contains(where: { $0 >= 97 && $0 <= 122 }) {
            return currencies[code.uppercased()] ?? defaultCurrency
        }
        return defaultCurrency
    }

    private static func appendUnsigned(_ value: UInt, into bytes: inout [UInt8]) {
        if value < 10 {
            bytes.append(UInt8(48 + value))
            return
        }
        var digits: [UInt8] = []
        digits.reserveCapacity(20)
        var current = value
        while current > 0 {
            digits.append(UInt8(48 + current % 10))
            current /= 10
        }
        for digit in digits.reversed() {
            bytes.append(digit)
        }
    }

    static func currency(_ amount: Int, _ code: String, trimZeros: Bool = false) -> String {
        let c = resolvedCurrency(code)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        if amount < 0 { bytes.append(45) }
        if c.left {
            bytes.append(contentsOf: c.symbol.utf8)
            if c.space { bytes.append(32) }
        }
        let magnitude = amount.magnitude
        let whole = magnitude / c.unit
        if whole < 1000 {
            appendUnsigned(whole, into: &bytes)
        } else {
            var reversedDigits: [UInt8] = []
            reversedDigits.reserveCapacity(20)
            var current = whole
            while current > 0 {
                reversedDigits.append(UInt8(48 + current % 10))
                current /= 10
            }
            let count = reversedDigits.count
            for i in 0 ..< count {
                if i > 0 && (count - i) % 3 == 0 {
                    bytes.append(contentsOf: c.thousands.utf8)
                }
                bytes.append(reversedDigits[count - 1 - i])
            }
        }
        if c.digits > 0 {
            bytes.append(contentsOf: c.decimal.utf8)
            var frac = magnitude % c.unit
            let start = bytes.count
            bytes.append(contentsOf: repeatElement(48, count: c.digits))
            var cursor = start + c.digits - 1
            while frac > 0 && cursor >= start {
                bytes[cursor] = UInt8(48 + frac % 10)
                frac /= 10
                cursor -= 1
            }
            if trimZeros {
                var end = bytes.count
                while end > start && bytes[end - 1] == 48 { end -= 1 }
                bytes.removeSubrange(end...)
                if end == start { bytes.removeLast(c.decimal.utf8.count) }
            }
        }
        if !c.left {
            if c.space { bytes.append(32) }
            bytes.append(contentsOf: c.symbol.utf8)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func formatDateTime(_ date: Date) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        let text = clockText(dateTimeFormatter, date)
        #if canImport(Darwin)
        return text
        #else
        return namingNearDay(date, writtenAs: clockText(dayFormatter, date), in: text, locale: dateTimeFormatter.locale, timeZone: .current)
        #endif
    }

    #if !canImport(Darwin)
    private static let dayFormatter: DateFormatter = {
        let f = clockFormatter(includeDate: true)
        f.timeStyle = .none
        return f
    }()

    static func namingNearDay(_ date: Date, writtenAs day: @autoclosure () -> String, in text: String, now: Date = Date(), locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var utc = calendar
        utc.timeZone = utcTimeZone
        let fields: Set<Calendar.Component> = [.year, .month, .day]
        guard let today = utc.date(from: calendar.dateComponents(fields, from: now)), let near = utc.date(from: calendar.dateComponents(fields, from: date)),
              let distance = utc.dateComponents([.day], from: today, to: near).day, (-2...2).contains(distance) else { return text }
        let name = Date.AnchoredRelativeFormatStyle(anchor: near, allowedFields: [.day], presentation: .named, unitsStyle: .wide, locale: locale, calendar: utc, capitalizationContext: .beginningOfSentence).format(today)
        let countsDays = name.unicodeScalars.contains { $0.properties.generalCategory == .decimalNumber }
        guard !countsDays, let range = text.range(of: day()) else { return text }
        return text.replacingCharacters(in: range, with: name)
    }
    #endif

    private static func formatTime(_ date: Date) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        return clockText(timeFormatter, date)
    }

    private static func clockText(_ formatter: DateFormatter, _ date: Date) -> String {
        let zone = LoomLocaleFormatters.formatterZone(.current, at: date)
        if formatter.timeZone != zone { formatter.timeZone = zone }
        return formatter.string(from: date)
    }

    private static func formatNumber(_ value: Int64) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        return grouping.string(from: LoomFormatters.exactNumber(value)) ?? String(value)
    }

    private static func localDayStart(year: Int, month: Int, day: Int) -> Int? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        formatLock.lock()
        defer { formatLock.unlock() }
        let tz = TimeZone.current
        if cachedLocalTimeZone != tz {
            cachedLocalTimeZone = tz
            localCalendar.timeZone = tz
        }
        guard let date = localCalendar.date(from: DateComponents(year: year, month: month, day: day)),
              localCalendar.component(.day, from: date) == day else { return nil }
        return Int(localCalendar.startOfDay(for: date).timeIntervalSince1970)
    }

    private static func formatDateParts(_ date: Date, utc: Bool) -> Value {
        let components: DateComponents
        let offset: Int
        formatLock.lock()
        if utc {
            components = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            offset = 0
        } else {
            let tz = TimeZone.current
            if cachedLocalTimeZone != tz {
                cachedLocalTimeZone = tz
                localCalendar.timeZone = tz
            }
            components = localCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            offset = tz.secondsFromGMT(for: date)
        }
        formatLock.unlock()
        return .record([
            "year": .int(components.year ?? 1970),
            "month": .int(components.month ?? 1),
            "day": .int(components.day ?? 1),
            "hour": .int(components.hour ?? 0),
            "minute": .int(components.minute ?? 0),
            "second": .int(components.second ?? 0),
            "weekday": .int(components.weekday ?? 1),
            "tzOffset": .int(offset),
        ])
    }

    private static func formatBytes(_ n: Double) -> String {
        var v = max(0, n)
        var i = 0
        while v >= 1024 && i < byteUnits.count - 1 {
            v /= 1024
            i += 1
        }
        if i == 0 { return "\(Int(v)) B" }
        let tenths = (v * 10).rounded()
        if tenths < 9_007_199_254_740_992 {
            let scaled = Int64(tenths)
            let whole = scaled / 10
            let frac = scaled % 10
            return frac == 0 ? "\(whole) \(byteUnits[i])" : "\(whole).\(frac) \(byteUnits[i])"
        }
        let rounded = tenths / 10
        return (rounded == rounded.rounded() ? String(format: "%.0f", rounded) : String(format: "%.1f", rounded)) + " " + byteUnits[i]
    }

    private static func formatDuration(_ n: Double) -> String {
        let total = Int(max(0, min(n, 1e9)))
        let h = total / 3600
        let m = total / 60 % 60
        let s = total % 60
        var bytes: [UInt8] = []
        bytes.reserveCapacity(12)
        if h > 0 {
            appendUnsigned(UInt(h), into: &bytes)
            bytes.append(58)
            bytes.append(UInt8(48 + m / 10))
            bytes.append(UInt8(48 + m % 10))
        } else {
            appendUnsigned(UInt(m), into: &bytes)
        }
        bytes.append(58)
        bytes.append(UInt8(48 + s / 10))
        bytes.append(UInt8(48 + s % 10))
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func localeName(_ args: [Value], _ name: (Locale, String) -> String?) -> Value {
        guard (1...2).contains(args.count), case let .string(code) = args[0], !code.isEmpty, code.utf8.count <= 32 else { return .null }
        let locale: Locale
        switch args.count > 1 ? args[1] : .null {
        case .null:
            locale = LoomEnvironmentDefaults.locale
        case let .string(identifier) where !identifier.isEmpty && identifier.utf8.count <= 64:
            locale = Locale(identifier: identifier)
        default:
            return .null
        }
        guard let result = name(locale, code), !result.isEmpty else { return .null }
        return .string(result)
    }

    private static func formatPercent(_ f: Double, digits: Int) -> String {
        let pct = f * 100
        if digits == 0 && abs(pct) < 9_007_199_254_740_992 {
            let rounded = pct.rounded(.toNearestOrEven)
            let integer = Int64(rounded)
            if integer == 0 && rounded.sign == .minus { return "-0%" }
            return "\(integer)%"
        }
        return String(format: percentFormats[digits], pct)
    }

    private static func digitsOnly(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var out: [UInt8] = []
            for byte in text.utf8 where byte >= 48 && byte <= 57 {
                out.append(byte)
            }
            return String(decoding: out, as: UTF8.self)
        }
        return String(text.filter { $0.isASCII && $0.isNumber })
    }

    private static func parseDigitNumber(_ text: String) -> Int? {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var count = 0
            var result = 0
            for byte in text.utf8 where byte >= 48 && byte <= 57 {
                result = result * 10 + Int(byte - 48)
                count += 1
                if count == 18 { break }
            }
            return count > 0 ? result : nil
        }
        var count = 0
        var result = 0
        for ch in text where ch.isASCII && ch.isNumber {
            guard let scalar = ch.unicodeScalars.first else { continue }
            result = result * 10 + Int(scalar.value - 48)
            count += 1
            if count == 18 { break }
        }
        return count > 0 ? result : nil
    }

    private static func withoutEmoji(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        return String(text.filter { !isOnlyEmoji($0) })
    }

    static func resumes(_ args: [Value], _ call: LoomCall, restartIndex i: Int) -> Bool {
        guard let previous = call.previous else { return false }
        return (i < previous.count ? previous[i] : .null) == (i < args.count ? args[i] : .null)
    }

    static func date(_ args: [Value]) -> Date? {
        guard let n = args.first?.asDouble, n.isFinite, abs(n) < 1e12 else { return nil }
        return Date(timeIntervalSince1970: n)
    }

    static func isOnlyEmoji(_ character: Character) -> Bool {
        var needsVariationSelector = false
        var takesSkinTone = false
        for scalar in character.unicodeScalars {
            if needsVariationSelector {
                guard scalar.value == 0xFE0F || takesSkinTone && scalar.properties.isEmojiModifier else { return false }
                needsVariationSelector = false
                continue
            }
            takesSkinTone = scalar.properties.isEmojiModifierBase
            if !isEmojiScalar(scalar) && mayBeEmojiScalar(scalar) {
                needsVariationSelector = true
            } else if !isEmojiScalar(scalar) && scalar.value != 0x200D {
                return false
            }
        }
        return !needsVariationSelector
    }

    static func isEmojiScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isEmoji && scalar.properties.isEmojiPresentation { return true }
        switch scalar.value {
        case 0x1F600...0x1F64F, 0x1F300...0x1F5FF, 0x1F680...0x1F6FF, 0x1F1E6...0x1F1FF, 0xE0020...0xE007F, 0xFE00...0xFE0F, 0x1F900...0x1F9FF, 0x1F018...0x1F0F5, 0x1F200...0x1F270, 9100...9300, 8400...8447, 0x1F004, 0x1F18E, 0x1F191...0x1F19A, 0x1F5E8, 0x1FA70...0x1FA73, 0x1FA78...0x1FA7A, 0x1FA80...0x1FA82, 0x1FA90...0x1FA95, 0x1F382, 0x1FAF1, 0x1FAF2:
            return true
        case 0x2603, 0x265F, 0x267E, 0x2692, 0x26C4, 0x26C8, 0x26CE, 0x26CF, 0x26D1...0x26D3, 0x26E9, 0x26F0...0x26F9, 0x2705, 0x270A, 0x270B, 0x2728, 0x274E, 0x2753...0x2755, 0x274C, 0x2795...0x2797, 0x27B0, 0x27BF:
            return true
        default:
            return false
        }
    }

    static func mayBeEmojiScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2A, 0x23, 0x30...0x39, 0xA9, 0xAE, 0x2600...0x26FF, 0x2700...0x27BF, 0x1F100...0x1F1FF:
            return true
        case 0x203C, 0x2049, 0x2122, 0x2194...0x2199, 0x21A9, 0x21AA, 0x2139, 0x2328, 0x231A, 0x231B, 0x24C2, 0x25AA, 0x25AB, 0x25B6, 0x25FB...0x25FE, 0x25C0, 0x2934, 0x2935, 0x2B05...0x2B07, 0x2B1B...0x2B1E, 0x2B50, 0x2B55, 0x3030, 0x3297, 0x3299:
            return true
        default:
            return false
        }
    }

    static func implement(_ l: LoomLibraries) {
        for f in p2d.functions + g3d.functions + audio.functions + scroll.functions + haptic.functions + effects.functions {
            let name = f.name
            switch f.kind {
            case .action: l.implementAction(name) { args, call in pluginActions[name]?(args, call) }
            case .pure: l.implement(name) { args in pluginQueries[name]?(args) ?? .null }
            case .source: l.implementSource(name) { args, call, emit in pluginSources[name]?(args, call, emit) ?? {} }
            case .async: break
            }
        }
        l.implementSource("time.tick") { args, call, emit in
            let limit = max(0, args.count > 1 ? (args[1].asInt ?? 0) : 0)
            let running = args.count > 3 ? args[3].isTruthy : true
            let resume = resumes(args, call, restartIndex: 2)
            var count = resume ? max(0, call.current.asInt ?? 0) : 0
            if !resume { emit(.int(0)) }
            let cap = limit > 0 ? limit : Int.max
            guard running, count < cap else { return {} }
            return clock(intervalMs: args.first?.asDouble ?? 1000, aligned: false) {
                count += 1
                emit(.int(count))
                return count < cap
            }
        }
        l.implement("motion.springRemaining") { args in
            guard args.count >= 3, let t = args[0].asDouble, let omega = args[1].asDouble, let damping = args[2].asDouble else { return .null }
            return .double(LoomSpringCurve(omega: omega, damping: damping).remaining(at: t))
        }
        l.implement("motion.springImpulse") { args in
            guard args.count >= 3, let t = args[0].asDouble, let omega = args[1].asDouble, let damping = args[2].asDouble else { return .null }
            return .double(LoomSpringCurve(omega: omega, damping: damping).impulse(at: t))
        }
        l.implement("motion.springSettle") { args in
            guard args.count >= 4, let distance = args[0].asDouble, let tolerance = args[1].asDouble, let omega = args[2].asDouble, let damping = args[3].asDouble else { return .null }
            let rate = args.count > 4 ? args[4].asDouble ?? 120 : 120
            let limit = args.count > 5 ? args[5].asDouble ?? 2 : 2
            return .double(LoomSpringCurve(omega: omega, damping: damping).settlingTime(distance: distance, tolerance: tolerance, rate: rate, limit: limit))
        }
        l.implement("motion.ease") { args in
            guard let t = args.first?.asDouble, t.isFinite else { return .null }
            let timing = LoomTiming.parse(args.count > 1 ? args[1] : .string("linear")) ?? .named("linear")
            return .double(LoomTimingCurve(timing).value(at: t))
        }
        l.implement("motion.springSamples") { args in
            guard args.count >= 6, let from = args[0].asDouble, let to = args[1].asDouble, let omega = args[2].asDouble, let damping = args[3].asDouble,
                  let count = args[4].asInt, let duration = args[5].asDouble, duration.isFinite else { return .null }
            let n = max(2, min(LoomKeyframes.maxFrames, count))
            let spring = LoomSpringCurve(omega: omega, damping: damping)
            return .list((0..<n).map { i in
                i == n - 1 ? .double(to) : .double(to + (from - to) * spring.remaining(at: Double(i) / Double(n - 1) * duration))
            })
        }
        l.implementSource("theme.key") { _, call, emit in
            guard let reader = call.origin as? LoomThemeReader else {
                emit(.null)
                return {}
            }
            emit(reader.loomThemeKey)
            return reader.loomObserveTheme { [weak reader] in
                guard let reader else { return }
                emit(reader.loomThemeKey)
            }
        }
        l.implementSource("theme.scale") { _, call, emit in
            guard let reader = call.origin as? LoomThemeReader else { return {} }
            emit(reader.loomBackingScale)
            return reader.loomObserveTheme { [weak reader] in
                guard let reader else { return }
                emit(reader.loomBackingScale)
            }
        }
        l.implementSource("theme.components") { args, call, emit in
            let color = args.first ?? .null
            guard let reader = call.origin as? LoomThemeReader else {
                emit(.null)
                return {}
            }
            emit(reader.loomColorComponents(color))
            return reader.loomObserveTheme { [weak reader] in
                guard let reader else { return }
                emit(reader.loomColorComponents(color))
            }
        }
        l.implementSource("motion.reduced") { _, _, emit in
            emit(.bool(reduceMotion))
            return reduceMotionSource?.observe { emit(.bool(reduceMotion)) } ?? {}
        }
        l.implementSource("time.now") { args, _, emit in
            emit(.double(Date().timeIntervalSince1970))
            guard args.count < 2 || args[1].isTruthy else { return {} }
            return clock(intervalMs: args.first?.asDouble ?? 1000, aligned: true) {
                emit(.double(Date().timeIntervalSince1970))
                return true
            }
        }
        l.implementAction("time.cancelAwaits") { _, call in call.cancelPendingAwaits() }
        l.implement("time.media") { _ in .double(LoomTraceClock.uptime()) }
        l.implement("time.tzOffset") { args in
            let at = date(args) ?? Date()
            return .int(TimeZone.current.secondsFromGMT(for: at))
        }
        l.implement("time.dayStart") { args in
            guard args.count == 3, let year = args[0].asInt, let month = args[1].asInt, let day = args[2].asInt else { return .null }
            return localDayStart(year: year, month: month, day: day).map { .int($0) } ?? .null
        }
        l.implement("time.dateParts") { args in
            guard let at = date(args) else { return .null }
            let utc = args.count > 1 ? args[1].isTruthy : false
            return formatDateParts(at, utc: utc)
        }
        l.implementAsync("time.sleep") { args, call in
            let raw = args.first?.asDouble ?? 0
            let ms = raw.isFinite ? max(0, min(3_600_000, raw)) : 0
            if ms <= 0 {
                call.reply(.bool(true))
                return
            }
            let item = DispatchWorkItem { call.reply(.bool(true)) }
            call.onCancel { item.cancel() }
            DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000.0, execute: item)
        }
        l.implementSource("time.frame") { args, call, emit in
            let running = args.count > 2 ? args[2].isTruthy : true
            let resume = resumes(args, call, restartIndex: 1)
            var elapsed = resume ? max(0, call.current.asFiniteDouble ?? 0) : 0
            if !resume { emit(.int(0)) }
            let exact = args.count > 3 ? args[3].isTruthy : false
            guard running, let driver = call.origin as? LoomFrameDriver else { return {} }
            return driver.loomFrames(maxFps: args.first?.asDouble ?? 0) { dt in
                guard dt > 0 else { return }
                elapsed += min(dt, 0.25) * 1000
                let rounded = elapsed.rounded()
                emit(exact ? .double(elapsed) : .int(rounded < Double(Int.max) ? Int(rounded) : Int.max))
            }
        }
        l.implement("format.dateTime") { args in
            date(args).map { .string(formatDateTime($0)) } ?? .null
        }
        l.implement("format.currency") { args in
            guard args.count == 2 || args.count == 3, let amount = args[0].asInt else { return .null }
            return .string(currency(amount, args[1].text, trimZeros: args.count == 3 && args[2].isTruthy))
        }
        l.implement("format.time") { args in
            date(args).map { .string(formatTime($0)) } ?? .null
        }
        l.implement("text.digits") { args in
            .string(digitsOnly(args.first?.text ?? ""))
        }
        l.implement("text.withoutEmoji") { args in
            .string(withoutEmoji(args.first?.text ?? ""))
        }
        l.implement("text.drawingSize") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.drawingSize(args.first?.text ?? "", font: args.count > 1 ? args[1] : .null)
            #else
            return .null
            #endif
        }
        l.implement("text.measure") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.value(LoomTextMeasure.measure(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil))
            #else
            return .null
            #endif
        }
        l.implement("text.frames") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.frameValues(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil)
            #else
            return .null
            #endif
        }
        l.implement("text.containerSize") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.containerValue(args.first?.text ?? "", font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil)
            #else
            return .null
            #endif
        }
        l.implement("text.size") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.value(LoomTextMeasure.measure(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil, exact: true))
            #else
            return .null
            #endif
        }
        l.implement("text.clusters") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.clusterValues(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil, lineLimit: args.count > 3 ? args[3] : nil)
            #else
            return .null
            #endif
        }
        l.implement("text.lines") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.lineValues(args.first ?? .null, font: args.count > 1 ? args[1] : .null, maxWidth: args.count > 2 ? args[2] : nil)
            #else
            return .null
            #endif
        }
        l.implement("text.glyphCount") { args in LoomTextMeasure.glyphCount(args.first?.text ?? "").map(Value.int) ?? .null }
        l.implement("text.rightToLeft") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return .bool(LoomTextMeasure.rightToLeft(args.first?.text ?? ""))
            #else
            return .bool(LoomTextDirection.isRightToLeft(args.first?.text ?? ""))
            #endif
        }
        l.implement("text.font") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.fontMetrics(args.first ?? .null)
            #else
            return .null
            #endif
        }
        l.implement("text.ink") { args in
            #if canImport(AppKit) && canImport(CoreText)
            return LoomTextMeasure.ink(args.first?.text ?? "", font: args.count > 1 ? args[1] : .null, scale: args.count > 2 ? args[2] : .null)
            #else
            return .null
            #endif
        }
        l.implement("text.trimCharacters") { args in
            guard args.count == 1, case let .string(text) = args[0], text.utf16.count <= 65_536 else { return .null }
            return .string(trimCharacters(text))
        }
        l.implement("text.find") { args in
            guard args.count == 2, case let .string(text) = args[0], case let .string(target) = args[1], !target.isEmpty,
                  text.utf16.count <= 65_536, target.utf16.count <= 65_536 else { return .null }
            #if os(Linux) || os(Windows)
            guard let range = text.firstRange(of: target) else { return .null }
            #else
            guard let range = text.range(of: target) else { return .null }
            #endif
            return .int(text.utf16.distance(from: text.utf16.startIndex, to: range.lowerBound))
        }
        l.implement("text.replacing") { args in
            guard args.count == 3, case let .string(text) = args[0], case let .string(target) = args[1], case let .string(replacement) = args[2],
                  text.utf16.count <= 65_536, target.utf16.count <= 65_536, replacement.utf16.count <= 65_536 else { return .null }
            guard !target.isEmpty else { return .string(text) }
            #if os(Linux) || os(Windows)
            let result = text.replacing(target, with: replacement)
            #else
            let result = text.replacingOccurrences(of: target, with: replacement)
            #endif
            return result.utf16.count <= 65_536 ? .string(result) : .null
        }
        l.implement("text.double") { args in
            guard args.count == 1, case let .string(text) = args[0], text.utf8.count <= 1024, let value = Double(text), value.isFinite else { return .null }
            return .double(value)
        }
        l.implement("format.double") { args in
            guard args.count == 1, let value = args[0].asDouble, value.isFinite else { return .null }
            return .string("\(value)")
        }
        l.implement("format.languageName") { args in
            localeName(args) { $0.localizedString(forLanguageCode: $1) }
        }
        l.implement("format.regionName") { args in
            localeName(args) { $0.localizedString(forRegionCode: $1) }
        }
        l.implement("format.scriptName") { args in
            localeName(args) { $0.localizedString(forScriptCode: $1) }
        }
        l.implement("text.number") { args in
            parseDigitNumber(args.first?.text ?? "").map { .int($0) } ?? .null
        }
        l.implement("format.bytes") { args in
            guard let n = args.first?.asDouble, n.isFinite else { return .null }
            return .string(formatBytes(n))
        }
        l.implement("format.duration") { args in
            guard let n = args.first?.asDouble, n.isFinite else { return .null }
            return .string(formatDuration(n))
        }
        l.implement("format.number") { args in
            if case let .int(integer)? = args.first {
                return integer.magnitude < 1_000_000_000_000_000_000 ? .string(formatNumber(Int64(integer))) : .null
            }
            guard let n = args.first?.asDouble, n.isFinite, abs(n) < 1e18 else { return .null }
            return .string(formatNumber(Int64(n.rounded())))
        }
        l.implement("format.percent") { args in
            guard let f = args.first?.asDouble, f.isFinite else { return .null }
            let digits = max(0, min(4, args.count > 1 ? (args[1].asInt ?? 0) : 0))
            return .string(formatPercent(f, digits: digits))
        }
    }
}
