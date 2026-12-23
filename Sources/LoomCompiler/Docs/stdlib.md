# Standard library

The built-in functions every document can call without an import: collections, numbers, strings, colours, localisation, formatting, regular expressions, JSON and dates. Read it when you need a helper; the lambda forms (`map`, `filter`, `sortBy`, …) are explained in the `language` topic.

[Built-in functions](#built-in-functions) · [Standard library](#standard-library) · [Locale and localization](#locale-and-localization) · [Typed JSON and dates](#typed-json-and-dates)

## Built-in functions

- Collections: `count` (`len`), `sum`, `sort` (`sorted`), `reverse` (`reversed`), `slice(list, from, to)`, `first`, `last`, `keys`, `contains`, `join(list, sep)`, `range(n)`, `filterEq(list, field, value)` (`where`: the records whose field equals the value; it works in tests, where lambdas don't), `removeAt(list, i)` (a copy without item `i`; an index outside the list returns it unchanged).
- Numbers: `min`, `max`, `abs`, `round`, `floor`, `ceil`, `fixed(n, digits)`, `compact(12345)` → `12.3K`, `hex(n)`.
- Colours: `color(c, opacity: o)`, `color(light: a, dark: b[, opacity: o])`, `hsl(h, s, l[, a])` (see Colour and surface).
  `darker(c[, amount])` and `lighter(c[, amount])` scale the HSB brightness by `1 - amount` or `1 + amount` (default 0.15, the same as `"red.darker"`); `mix(a, b[, t])` blends two colours in sRGB with premultiplied alpha (`t` 0 is `a`, 1 is `b`, default 0.5; `.clear` blends towards transparent).
  Tokens stay tokens and follow the theme; literals fold to `#rrggbbaa`. They return `nil` for a value that isn't a colour or a result longer than 64 characters.
  `oklch([r, g, b])` turns an sRGB colour (components 0…1) into OKLCH `[lightness, chroma, hue]` (hue in radians);
  `oklchToRGB([l, c, h], steps, factor)` turns it back into sRGB 0…1, multiplying the chroma by `factor` (default 0.95) up to `steps` times (default 40) until the colour fits in sRGB. Both return `nil` unless the colour is a list of three numbers.
  `luma(c)` is the Rec. 709 luma `0.2126 r + 0.7152 g + 0.0722 b` (0…1) of a literal colour (`"#rrggbb"`, `"#rrggbbaa"`, `"#rgb"`) or an sRGB list `[r, g, b]`, ignoring alpha, so `luma(fill) > 0.8 ? "black" : "white"` picks the ink for a fill; `nil` for a token, which only the renderer resolves.
- More numbers: `sin`, `cos`, `tan` (radians), `atan2(y, x)`, `pow(x, y)` (an integer for integer arguments), `sqrt` (nil below 0), `random(seed)` (a deterministic 0…1 number for an integer seed; `random(seed, n)` is an integer 0…n-1). The result is the same on every run, so a document can scatter or shuffle without a clock.
  `log(x)` is the natural logarithm and `log(x, base)` the logarithm in `base`, so `log(abs(d), 25) * 25` is a rubber-band resistance; both are nil unless `x` and `base` are positive and `base` isn't 1.
- `placeDisc(spec)` places a disc on a grid in a box, in native code, so a document can lay out stickers, badges or pins among obstacles in well under a millisecond. The grid runs from `margin` to `size - margin` in `step`s, rows outside, each coordinate added up as `x += step`.
  `points: [[x, y]]` replaces the grid with given points. Obstacles are `rects` (`[[x, y, w, h]]`) and `discs` (`[[x, y, r]]`), at most 64 of each and 20,000 points, and points × (rects + discs × (2 + terms)) at most 2,000,000. It returns `nil` when no point qualifies or the spec is malformed or over a limit.
  `mode: "nearest"` returns `[x, y]`, the point closest to `to` (within `reach`, if given) where the point lies in the box inset by `inset` (left and top inclusive), keeps at least `clearance` from every rect and at least `r` from every disc centre.
  `mode: "best"` returns `[x, y, scale]` with the best score. At each point the scale is `min(limit, edgeRoom / room[0], rectRoom / room[1], min(distance / room[2] - r))`, times `ease[0] + ease[1] * clamp((edgeRoom - room[0] * scale) / ease[2], 0, 1)`; points under `min` are skipped.
  The score adds `weight * value * times` of each of `terms` in order (ties keep the earlier point): `"size"` (the scale), `"distance"` to `to`, `"room"` (the edge or rect room, at most `cap`), `"gap"` (the smallest `distance - spacing * (r + scale)`, times `overlap` when negative, else at most `cap`),
  `"balance"` (the distance from `to` to the centroid weighted by `scale²` and `r²`), `"align"` (the sum of `max(0, 1 - |dx| / width)` and the same for `dy` over the discs) and `"noise"` (`random(seed + i)` for the `i`th point).
- `mixColors(from, to, fraction)` blends two colours in the Generic RGB space, exactly as `NSColor.blended(withFraction:of:)` does: `mixColors(.background, .text, 0.06)` is a colour 6% of the way from the background to the text colour. Both colours may be theme tokens, hex
  strings or `color(...)` values; the blend is made when the colour is drawn, against the live theme, so it follows dark mode and palette changes. `color(c, opacity: o)` sets the alpha of a colour or of a blend. A blend of themed colours keeps both
  variants.
- `mixColors(from, to, fraction, "hsb")` uses each colour’s sRGB HSB values. Hue follows the shorter arc. Saturation and brightness change linearly. The result uses Generic RGB, like `NSColor(calibratedHue:saturation:brightness:alpha:)`. Fractions 0 and 1 return the original colours. `mixColors(.accent, .redUI, progress, "hsb")` tints a slider thumb from accent to red.
- Integer bits: `bitAnd(a, b)`, `bitOr(a, b)`, `bitXor(a, b)`, `shiftLeft(a, n)`, `shiftRight(a, n)` and `wrapMul(a, b)` work on 64-bit integers exactly as Swift's `&`, `|`, `^`, `<<`, `>>` and `&*` on `Int` (a plain `*` that overflows becomes a double). `bitAnd(x, 4294967295)` truncates to 32 bits like `UInt32(truncatingIfNeeded:)`.
  `hash32(a, salt)` is a deterministic 32-bit mix (`a &* 73856093 ^ salt &* 19349663`, then `x ^= x >> 13`, `x &*= 0x5bd1e995`, `x ^= x >> 15` in `UInt32`), so `hash32(i, 52) % 10000 / 10000.0` is per-item noise and `bitAnd(bitXor(bitXor(wrapMul(i, 2654435761), wrapMul(tick, 40503)), wrapMul(salt, 97)), 2147483647) % 62` picks a glyph. They return `nil` unless both arguments are integers.
- Strings: `str` (`string`), `upper`, `lower`, `trim`, `isEmpty`, `count(text)` (characters as the user sees them: `count("😀a")` is 2), `substring(s, from, to)` in the same characters (`to` optional), `padStart(s, width, pad)` and `padEnd` (`pad` defaults to a space), `parseInt(value)`, `parseDouble(value)`.
- `capitalize(text)` is Foundation's `String.capitalized`: every word starts with its titlecase letter and goes on in lower case (`"snake_case_key"` → `"Snake_Case_Key"`, `"2nd place"` → `"2Nd Place"`, `"ß"` → `"Ss"`); a word starts after anything that is not a cased letter or a case-ignorable mark, so `'` stays inside (`"don't"` → `"Don't"`).
- `symbolAvailable(name)` is true when the SF Symbol exists on this Mac (always false before macOS 11; in LoomDesktop, when `--icons` or `--media` has a picture of that name), so a document can show other content where it is missing: `if symbolAvailable("lock.shield.fill") { Image("lock.shield.fill").symbol(size: 15) } else { Text("On") }`.
- `imageSize(name)` is `[width, height]` in points of the image the host draws for a theme or host image name at its natural size (what an unframed `Image(name)` measures), or `nil` when the host does not know it; `loom shot` and `loom test` answer from the exported theme images.
- `utf16(text)` (`length`) is the length in UTF-16 units (`utf16("😀a")` is 3), as a host counts a length limit; it is not an index for `substring`.
- Whitespace and Unicode scalars: `splitWhitespace(text)` splits at runs of Unicode whitespace (tabs, newlines, no-break and ideographic spaces, as Swift `Character.isWhitespace`) and drops empty pieces, so `lower(join(splitWhitespace(query), " "))` collapses a typed search query. `trim` strips the same characters only at the ends.
  `codepoints(text)` lists the Unicode scalar values (`codepoints("👍🏽")` is `[128077, 127997]`) and `fromCodepoints(values)` builds the string back, or `nil` for a value that is not a scalar.
- Emoji: `emojiStripSkinTone(e)` removes skin tone modifiers (U+1F3FB…U+1F3FF) and U+FE0F. `emojiNormalize(e)` adds U+FE0F after scalars that default to text presentation (`emojiNormalize("❤")` is `"❤️"`).
  `emojiWithSkinTone(e, "🏽")` inserts a modifier before every zero width joiner, or appends it. A string literal may start with a lone modifier or combining mark.
  Whether an emoji takes a skin tone depends on the font: `text.glyphCount(emojiWithSkinTone(e, "🏻")) == 1` (the `text` module).
- `textRuns(text, marks, base)` splits `text` into `Text(spans:)` records at UTF-16 ranges, as a host counts message entities: each mark has `offset`, `length` and span fields (`weight`, `italic`, `mono`, `color`, `link`, `emoji`, …); a run takes the `base` fields, then those of every mark covering it, in list order. At most 512 runs.
  A string `replacement` on a mark substitutes its source range before the runs are split. All marks use original offsets. See `text` for insertions, overlap rules and the Swift API.
- `contains(text, part)` is true when `part` is `""`. `indexOf(text, part, from)` is the character index of the first `part` at or after `from` (optional, default 0), or -1; on a list it finds an equal item.
- Localisation: `l10n("Key", args…)` (`tr`), `plural(n, "# file", "# files")`. With arguments, `l10n` fills `%1$@`, `%2$d` … by position, `%@` and `%d` in order and `{0}` by index in one pass (a filled value is never re-scanned), and turns `%%` into `%`.
  A host with its own localisation formatter receives the key and the arguments instead and may resolve plural forms: with a count, a `…_other` key can pick `_zero`/`_one`/`_few`/`_many` by the current language. The engine formatting above is the fallback for unknown keys and hosts without a formatter.

## Standard library

Functions can also use method syntax, for example `names.unique().join(", ")`.

| Use | Functions and examples |
| --- | --- |
| Transform collections | `map(items, x => x.title)`, `filter(items, x => x.active)`, `sort(items)`, `sortBy(items, x => x.title)`, `reduce(items, 0, (sum, x) => sum + x.count)` |
| Group and combine | `groupBy(items, x => x.section)` returns a record of lists keyed by the scalar key's string value. `unique([3, 1, 3.0])` keeps the first occurrence of each value. Integers and doubles match when the double represents the same integer exactly. `zip([1, 2], ["a"])` returns `[[1, "a"]]`. `chunk([1, 2, 3], 2)` returns `[[1, 2], [3]]`. |
| Read collections | `first(items)`, `last(items)`, `contains(items, value)`, `slice(items, start, end)` with an exclusive end index. `first` and `last` of an empty list return `nil`. |
| Work with strings | `split("a,b", ",")`, `join(items, ", ")`, `trim(text)`, `replace(text, "old", "new")`, `padStart(text, 4, "0")`, `padEnd(text, 4)`, `upper(text)`, `lower(text)`, `contains(text, part)`, `startsWith(text, prefix)`, `endsWith(text, suffix)` |
| Format a template | `format("{0} of {1}", current, total)` substitutes zero-based placeholders. It also accepts `%@`, `%d`, positional `%1$@`, and `%%`. |
| Work with numbers | `min(a, b)`, `max(a, b)`, `clamp(value, 0, 100)`, `round(value)`, `abs(value)`, `pow(2, 8)`, `sqrt(16)` |
| Encode and identify | `sha256("abc")` returns lowercase SHA-256 hex. `base64(text)` and `base64Decode(encoded)` use UTF-8 and return `nil` for invalid Base64 or UTF-8. `uuid("inbox:42")` derives a stable version-8 UUID from the seed string. |
| Test a pattern | `regexMatches("ticket42", "^[a-z]+[0-9]+$")` returns a boolean, or `nil` for an unsupported pattern or an input over budget. `regexExtract(text, pattern, group?)` returns the first match (or a group of it), `regexFindAll(text, pattern, limit?, group?)` every match. |

`parseInt` and `parseDouble` skip trimming when the input starts and ends with printable nonspace ASCII. Other string inputs still trim whitespace and newlines before conversion.

`\\p{L}`, `\\p{M}` and `\\p{N}` match a letter, a combining mark and a number of any script, alone or in a class; `\\P{L}` matches anything else. `\\w` and `\\d` stay ASCII.
To trim what is not a letter, mark or number from both ends: `regexExtract(text, "[\\p{L}\\p{M}\\p{N}]((.|\\n|\\r)*[\\p{L}\\p{M}\\p{N}])?") ?? ""`.
A regex searches for a substring unless anchored. Extraction includes empty matches.
For example, `regexFindAll("receipt", "$")` returns `[""]` with one match at the end.
It supports literals, dot,
character classes and ranges, grouping, alternation, `^$`, `?*+`, and escapes such as `\\d`.
`\\b` matches a position between a word and a non-word scalar; `\\B` matches
any other position. Word scalars are the same ASCII letters, digits and underscore
as `\\w`. Outside the input counts as non-word, so `\\B` matches an empty input.
For example, `regexFindAll("cat_1 cat bobcat", "\\bcat\\b")` returns `["cat"]`.
Assertions consume no scalars. A subsequent search still sees the preceding
scalar in the original input. Neither escape is supported inside a class.
Greedy counts apply to a scalar, class or group: `{n}` means exactly n, `{n,m}`
means n through m, and `{n,}` means at least n. For example,
`regexExtract("code 0042", "[0-9]{4}")` returns `"0042"`. A repeated group keeps
its last capture. Escape literal braces with `\\{` and `\\}`.
It runs without backtracking. The pattern limit is 128 UTF-8 bytes and the
input limit is 4,096 UTF-8 bytes. The product of their lengths plus one per
operand is limited to 65,536. Counted patterns also pay for expansion under both
limits: charge each repetition at least its written size, counting each optional
copy with a `?` and an open tail with `*` or `+`. Groups can nest up to 16 levels.
Backreferences and lookaround are not supported. Collection functions share the normal expression
budget, and string results are limited to 1 MiB.

## Locale and localization

```loom
state total = 1234.567
state price = 19.99
state messageTimestamp = 1700000000
state referenceTimestamp = 1700003600
state bytes = 1536000
state seconds = 125
state messages = []

Text(formatNumber(total, 2))
Text(formatCurrency(price, "USD"))
Text(formatDate(messageTimestamp, "dateTime"))
Text(relativeDate(messageTimestamp, referenceTimestamp))
Text(formatFileSize(bytes))
Text(formatDuration(seconds))
Text(l10nPlural("Inbox.Messages", count(messages)))
```

`formatNumber` accepts an optional maximum number of fractional digits.
`formatCurrency` takes a three-letter currency code. `formatFileSize` takes
bytes, and `formatDuration` takes elapsed seconds. `formatDate` and
`relativeDate` take Unix seconds. Absolute date styles are `short`, `medium`, `long`,
`time`, `dateTime` (a medium date and a short time), `shortDateTime` and `longDateTime` (a short or long date and a short time) and `mediumDateTime` (a medium date and a time
with seconds, `DateFormatter` medium and medium, with the locale's own joining words; `dateTimeSeconds` is the same style). Relative dates take an explicit reference time, so
the same input and locale give the same result. File sizes use decimal units.
A record instead of the style fixes the format: `formatDate(ts, ["pattern": "MMM d", "calendar": "gregorian"])` writes exactly that
`DateFormatter` pattern, with no template lookup, and `"calendar": "gregorian"` keeps the Gregorian calendar where the locale uses another
one (`ar_SA`, `fa`, `th_TH`). `["style": "medium", "calendar": "gregorian"]` is a named style in that calendar. An unknown field, style or calendar gives `nil`.
`l10nPlural` resolves the catalog's `_other` key with the count as its first
argument. The host can supply language-specific plural rules through its
localization formatter. A plain lookup host falls back to `_one` and `_other`.
Locale-dependent calls use the rendering environment and run when evaluated.

### Locale, date and number helpers

These builtins read the environment's locale and time zone (`loomLocale`, `loomTimeZone`), so a host that sets them to the app language gets the app's formatting, and tests that pass a fixed environment get fixed output. A trailing `locale` argument
(an identifier such as `"ru"`) or `zone` argument (an IANA name) overrides them for one call. The command-line tools take them from `LOOM_LOCALE` and `LOOM_TIMEZONE` when set. Every function returns `nil` for a bad argument.
The system clock functions `format.time` and `format.dateTime` use the machine’s clock preferences. For reproducible CLI shots set `LOOM_CLOCK_LOCALE` and `TZ` alongside the document locale and time zone.

- `formatDate(ts, template, locale?, zone?)`: `"full"` is the locale's full date with the weekday (`Wednesday, 11 February 2026`). Besides the named styles, any other string made of ICU date-template letters is a template localized for the locale (`setLocalizedDateFormatFromTemplate`): `formatDate(ts, "d MMM yyyy")` is `15 Mar 2024`
  in British English and `15 мар. 2024 г.` in Russian.
- `dateParts(ts, zone?)` is a record of the local time: `year`, `month` (1-12), `day`, `hour`, `minute`, `second`, `weekday` (1 is Sunday), `dayOfYear` (1-based) and `tzOffset` in seconds. Pass the current time from `time.now` to compare a date with
  today.
- `shortTime(hour, minute, locale?)` writes a time of day in the locale's short style (`13:05`, or `1:05 PM`); `uses12HourClock(locale?)` says whether the locale writes an AM/PM marker; `datePattern(template, locale?)` is the locale's pattern for a
  template (`datePattern("MdY")` is `M/d/y` in en_US), so a document can read the separator and the order of month and day.
- `formatDatePattern(ts, pattern, locale?, zone?, calendar?)` writes a timestamp with an exact pattern (`DateFormatter.dateFormat`), not a localized template: `formatDatePattern(ts, "dd MMMM yyyy", "en")` is `05 March 2027`. calendar is `"locale"` (default) or `"current"`, the system calendar, for hosts that format with `Calendar.current`.
- `formatPercent(fraction, maxDigits?, locale?)` writes a fraction in the locale's percent style (`formatPercent(0.0125, 2)` is `1.25%`, `1,25 %` in French); `currencyName(code, locale?)` is the locale's name for a currency code with the English name
  as fallback.
- `formatCompactNumber(value, locale?)` abbreviates a count as Telegram counters do: `999`, `1.2K`, `15.3K`, `1M`, with the locale's decimal separator, and nil from 10^15.
- `formatUnits(value, decimals, maxDigits?, minDigits?, decimalSeparator?, groupingSeparator?)` writes an integer, or a string of up to 80 digits, as a decimal number by moving the point `decimals` places, without going through a `double`:
  `formatUnits(amount, 9, 2)` shows 1234567890123456789 as `1,234,567,890.12`. Extra fraction digits are cut, not rounded; trailing zeros are dropped down to `minDigits`; the integer part is grouped in threes; the separators default to the locale's.
  Runtime integers are exact in 64 bits (`+`, `-`, `*` and `%` stay integer until they overflow, integer literals in range keep every digit, `parseInt` reads a digit string and a host passes an `int`), but `/` is a real division, so show a
  nanogram amount with `formatUnits`, not with a division.

`join`, `plural` and formatted `l10n` accept output up to 1 MiB in UTF-8.
The output count includes inserted separators and rendered text. The localization
template is also limited to 1 MiB before interpolation.

## Typed JSON and dates

`jsonParse(text)` returns Loom data, or `nil` for invalid or oversized JSON.

Swift hosts can read metadata with `LoomJSON.decodeUTF8(data, maxBytes: limit, maxNodes: budget, strict: true)`.
Strict mode rejects trailing commas and duplicate object keys, including escaped equivalents.
Only integer tokens in range become `.int`. Both `1.0` and `1e0` stay `.double`, so a schema can require an integer literal.
The default reader and `jsonParse` still accept trailing commas and recover exact integers from decimal notation.

`percentEncode(text, allowed)` escapes what a part of a URL does not allow, as Foundation's `addingPercentEncoding`: `"https://example.com/gift/" + percentEncode(slug, "segment")`. `allowed` is `"path"` (the default, keeps `/`),
`"segment"` (one path component: `/`, `?`, `#` and `%` are escaped too), `"query"`, `"fragment"`, `"host"` or `"unreserved"` (letters, digits and `-._~`, for a query value). An unknown set gives `nil`.

`jsonEncode(value)` returns JSON text with sorted object keys, or `nil` for values
that exceed the parser's limits. `jsonDecode(text, Ticket)` checks named types at
run time, including nested lists and records. Type names resolve in the current
module, and imported types can be qualified as `schema.Ticket`. Required fields
must be present, optional fields may be absent or null, and extra fields fail
the check. The result has type `Ticket?`. Use `value?.field` and `??` to supply
fallbacks.
Field chaining returns `nil` when its receiver is `nil`.

`jsonEncode` can write flat arrays of integers, booleans, null and plain printable ASCII strings directly. Strings with a quote, slash, backslash, control character or non-ASCII text use the standard JSON encoder for the entire array. The output limit is 65,536 UTF-8 bytes and the value budget is 8,192 values, including the list.

`dateParse(text)` returns `date?`. It accepts seconds with up to three fractional digits in the form
`2026-11-24T12:00:00Z` or `2026-11-24T16:00:00+04:00`. A `date` carries a
`seconds` field with the Unix timestamp. `dateFormat(date, zone?)` formats an
ISO timestamp. `dateDayRange(date, zone?)` returns two dates: the start of
the local day and the start of the next day. The interval includes the first
instant and excludes the second. A daylight-saving transition can produce
a day shorter or longer than 24 hours. Both functions default to UTC and
accept IANA zones such as `America/New_York`.

```loom
type Ticket { label: string, starts: string, notes: string? }
state input = "{\"label\":\"Review\",\"starts\":\"2026-11-24T12:00:00Z\"}"
VStack {
    let ticket = jsonDecode(input, Ticket)
    Text(ticket?.label ?? "Invalid ticket")
    Text(dateFormat(dateParse(ticket?.starts), "Asia/Dubai") ?? "Invalid date")
}
```
