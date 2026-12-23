import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let layout = LoomGalleryPage(id: "layout", title: "Layout", summary: "Stacks, Grid, LazyGrid reflow, List with sticky headers and swipe actions, ScrollView, Pager, Wrap", source: #"""
title "Layout"
state columns = 3
state tiles = [1, 2, 3, 4, 5, 6, 7]
state next = 8
state page = 0
state chats = [["id": 0, "name": "Pinned", "header": true], ["id": 1, "name": "Saved Messages"], ["id": 2, "name": "Loom team"], ["id": 3, "name": "Chats", "header": true], ["id": 4, "name": "Alice"], ["id": 5, "name": "Bob"], ["id": 6, "name": "Carol"], ["id": 7, "name": "Dave"], ["id": 8, "name": "Erin"], ["id": 9, "name": "Frank"], ["id": 10, "name": "Archive", "header": true], ["id": 11, "name": "Old group"], ["id": 12, "name": "Newsletter"]]
state swiped = ""
state tags = ["Swift", "Rust", "Loom", "AppKit", "macOS", "Metal", "Core Animation", "Fast"]

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

component Tag(label) {
    Text(label).font(.caption).padding(h: 10, v: 5).background(.accent, opacity: 0.12).color(.accent).cornerRadius(12)
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Layout").font(.largeTitle)
            Text("Stacks, grids, lazy lists, scroll views, pagers and flow layout").color(.secondary)
        }

        Demo(title: "Stacks", note: "VStack, HStack and ZStack: spacing, alignment, justify, grow() and alignSelf()") {
            HStack(spacing: 8) {
                Text("leading").padding(8).background(.surface).cornerRadius(8)
                Text("grow()").padding(8).background(.accent, opacity: 0.15).cornerRadius(8).grow()
                Text("trailing").padding(8).background(.surface).cornerRadius(8)
            }.id("hstack")
            HStack(spacing: 8, alignment: .top) {
                for a in ["top", "center", "bottom"] key a {
                    VStack(spacing: 0) {
                        Text(a).font(.caption).padding(6).background(.accent).color(.accentText).cornerRadius(6).alignSelf(a == "top" ? .leading : a == "center" ? .center : .trailing)
                    }.frame(height: 60).fillWidth().justify(a == "top" ? .start : a == "center" ? .center : .end).background(.surface).cornerRadius(8)
                }
            }.id("alignment")
            ZStack {
                Rect().fill(.accent).frame(width: 140, height: 64).cornerRadius(12)
                Text("ZStack").color(.accentText).font(.headline)
                Circle().fill(.orange).frame(width: 18, height: 18).offset(x: 54, y: -20)
            }.id("zstack")
        }

        Demo(title: "Grid", note: "Grid(columns:) builds every cell eagerly; good for short, fixed collections") {
            Grid(columns: 4, spacing: 8) {
                for c in ["red", "orange", "yellow", "green", "teal", "blue", "indigo", "purple"] key c {
                    VStack(spacing: 4) {
                        Circle().frame(width: 22, height: 22).fill(c)
                        Text(c).font(.caption).color(.secondary)
                    }.padding(8).background(.surface).cornerRadius(10).fillWidth()
                }
            }.id("grid")
        }

        Demo(title: "LazyGrid", note: "A keyed lazy grid: change the column count, add or remove cells, and the cells reflow with grow/shrink transitions") {
            HStack(spacing: 8) {
                for n in [2, 3, 4] key n {
                    Text("\(n) columns").font(.caption).padding(h: 10, v: 6).background(columns == n ? .accent : .surface).color(columns == n ? .accentText : .text).cornerRadius(8).onTap { withAnimation(0.35) { columns = n } }
                }
                Spacer()
                Button("Add") { withAnimation(0.35) { tiles = [next] + tiles; next += 1 } }.id("grid.add")
                Button("Remove") { withAnimation(0.35) { if count(tiles) > 0 { tiles.remove(at: 0) } } }.id("grid.remove")
            }
            ScrollView {
                LazyGrid(columns: columns, spacing: 8, rowSpacing: 8) {
                    for t in tiles key t {
                        ZStack { Text("\(t)").font(.title).color(.accentText) }.frame(height: 56).fillWidth().background(hsl(t * 37 % 360, 60, 55)).cornerRadius(10).transition("grow|shrink").animation(.snappy).id("tile\(t)")
                    }
                }
            }.frame(height: 200).id("lazygrid")
        }

        Demo(title: "List", note: "A lazy List with sticky section headers and swipe actions (swipe a row sideways on the trackpad)") {
            ScrollView {
                List(spacing: 0) {
                    for c in chats key c.id {
                        if c.header ?? false {
                            Text(upper(c.name)).font(.caption).color(.secondary).padding(h: 12, v: 6).fillWidth().background(.surface).sticky()
                        } else {
                            HStack(spacing: 10) {
                                Circle().fill(hsl(c.id * 53 % 360, 55, 60)).frame(width: 30, height: 30)
                                Text(c.name)
                                Spacer()
                            }.padding(h: 12, v: 8).background(.card).fillWidth()
                                .reveal(leading: [["id": "read", "title": "Read", "color": "#8e8e93"]], trailing: [["id": "pin", "title": "Pin", "color": "#34c759"], ["id": "delete", "title": "Delete", "color": "#ff3b30", "destructive": true]]) { swiped = c.name + ": " + action }
                        }
                    }
                }
            }.frame(height: 240).cornerRadius(10).id("list")
            Text(swiped == "" ? "No swipe yet" : "Swiped \(swiped)").font(.caption).color(.secondary)
        }

        Demo(title: "ScrollView(.horizontal)", note: "A horizontal strip: the wheel and vertical trackpad deltas scroll it sideways") {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    for i in range(16) key i {
                        VStack(spacing: 4) {
                            Rect().fill(hsl(i * 22, 65, 60)).frame(width: 64, height: 44).cornerRadius(8)
                            Text("#\(i + 1)").font(.caption).color(.secondary)
                        }
                    }
                }.padding(v: 4)
            }.frame(height: 72).id("hscroll")
        }

        Demo(title: "Pager", note: "Pages as big as the pager; drag sideways or use the tabs") {
            HStack(spacing: 6) {
                for i in range(3) key i {
                    Text(["Photos", "Videos", "Files"][i]).font(.caption).padding(h: 12, v: 6).background(page == i ? .accent : .surface).color(page == i ? .accentText : .text).cornerRadius(14).onTap { withAnimation(0.3) { page = i } }
                }
            }
            Pager(selection: $page) {
                for i in range(3) key i {
                    VStack(spacing: 6) {
                        Text(["Photos", "Videos", "Files"][i]).font(.title)
                        Text("Page \(i + 1) of 3").color(.secondary)
                    }.fillWidth().fillHeight().justify(.center).background(hsl(200 + i * 50, 60, 92)).cornerRadius(12)
                }
            }.frame(height: 130).id("pager")
        }

        Demo(title: "Wrap", note: "Wrap (Flow) lays children in rows and wraps them") {
            Wrap(spacing: 6) {
                for t in tags key t { Tag(label: t) }
            }.id("wrap")
        }

        Demo(title: "ViewThatFits", note: "The first child that fits the width wins; resize the preview to see it switch") {
            ViewThatFits {
                HStack(spacing: 8) { Text("Wide layout: everything on one line").frame(minWidth: 280); Button("Action") { } }
                VStack(spacing: 6, alignment: .leading) { Text("Narrow layout"); Button("Action") { } }
            }.id("fits")
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let text = LoomGalleryPage(id: "text", title: "Text", summary: "Spans, links, markdown, spoilers, custom emoji, quotes, selection, TextField, SearchField, CodeField, RichInput", source: #"""
title "Text"
state name = ""
state password = ""
state query = ""
state code = ""
state rich = ""
state link = ""
state likes = 1280
state emojiFile = ""

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Text").font(.largeTitle)
            Text("Fonts, spans, links, spoilers, custom emoji, quotes, selection and every text input").color(.secondary)
        }

        Demo(title: "Fonts and styles", note: "Theme font styles, weights, designs, decorations and truncation") {
            Text("Large title").font(.largeTitle)
            Text("Headline").font(.headline)
            Text("Body text in the theme's body style").font(.body)
            HStack(spacing: 12) {
                Text("Bold").bold()
                Text("Strike").strikethrough()
                Text("Underline").underline()
                Text("12:30").monospaced()
                Text("Rounded").font(size: 15, weight: .semibold, design: .rounded)
                Text("Serif").fontDesign(.serif)
            }
            Text("A long line that is cut to one line with an ellipsis at its end, because lineLimit is one").lineLimit(1).color(.secondary)
            Text("a_really_long_file_name_that_keeps_its_ending_visible.pdf").lineLimit(1).lineBreak(.middle).color(.secondary)
        }

        Demo(title: "Spans and links", note: "Text { Span(…) } styles runs inside one paragraph; onLink receives the clicked target") {
            Text {
                Span("Run ")
                Span("swift build").code()
                Span(", then read ")
                Span("the docs").link("https://example.com")
                Span(" and ")
                Span("ship it").bold().color(.red)
                Span(".")
            }.onLink { link = url }.id("spans")
            Text(link == "" ? "Click the link" : "Clicked \(link)").font(.caption).color(.secondary)
        }

        Demo(title: "Markdown", note: "markdown(.rich): **bold**, *italic*, `code`, ~~strike~~, ||spoiler|| and links") {
            Text("**Bold**, *italic*, `code`, ~~strike~~, ||a hidden spoiler|| and [a link](https://example.com).").markdown(.rich).onLink { link = url }.id("markdown")
        }

        Demo(title: "Spoilers", note: "Span(…).spoiler() hides glyphs under animated dust; click to reveal") {
            Text {
                Span("The answer is ")
                Span("forty-two").spoiler()
                Span(", and the password is ")
                Span("hunter2").spoiler().bold()
                Span(".")
            }.id("spoilers")
        }

        Demo(title: "Custom emoji", note: "Span(\"🔥\").emoji(fileId) keeps the emoji's place in the line; the host's image source draws the sticker") {
            Text {
                Span("Loom draws custom emoji ")
                Span("🔥").emoji(emojiFile == "" ? "emoji:demo" : emojiFile)
                Span(" inline with the text ")
                Span("⭐️").emoji(emojiFile == "" ? "emoji:star" : emojiFile)
            }.font(size: 15).id("emoji")
        }

        Demo(title: "Quotes and code blocks", note: "Prelude Quote and CodeBlock: block quotes with the accent bar") {
            Quote(text: "Simple things should be simple, complex things should be possible.").id("quote")
            CodeBlock(code: "VStack { Text(\"Hello\") }.padding(20)", language: "loom").id("code")
        }

        Demo(title: "Selection", note: "selectable() texts select with the mouse; ⌘C copies, right click shows the text menu") {
            Text("Select any part of this paragraph with the mouse. Double click selects a word, and the selection survives updates of other views.").selectable().id("selectable")
        }

        Demo(title: "Animated counter", note: "Text(…).counter() rolls only the characters that changed") {
            HStack(spacing: 12) {
                Text("\(likes)").counter().font(size: 24, weight: .bold).monospaced("digits").id("counter")
                Button("+1") { likes += 1 }
                Button("+99") { likes += 99 }
                Button("−50") { likes -= 50 }
            }
        }

        Demo(title: "TextField", note: "Native text fields bound to state; secure() makes a password field") {
            TextField("Your name", text: $name).id("name")
            TextField("Password", text: $password).secure().id("password")
            if name != "" { Text("Hello, \(name)!").transition(.fade) }
        }

        Demo(title: "SearchField", note: "The native search field: centred placeholder at rest, clear button, Esc clears") {
            SearchField("Search", text: $query).id("search")
            Text(query == "" ? "Type to search" : "Searching for \"\(query)\"").font(.caption).color(.secondary)
        }

        Demo(title: "CodeField", note: "Login code cells: digits pop in, the focused cell is outlined") {
            CodeField(count: 5, code: $code).frame(width: 252, height: 40).id("codefield")
            Text(utf16(code) == 5 ? "Code \(code) complete" : "\(utf16(code)) of 5 digits").font(.caption).color(.secondary)
        }

        Demo(title: "RichInput", note: "RichInputRow: formatted input with entities, a limit counter and link detection") {
            RichInputRow(text: $rich, id: "rich", entities: [], placeholder: "Write a caption with **bold** or a link", limit: 200, counter: true, linkHosts: ["example.com"])
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let controls = LoomGalleryPage(id: "controls", title: "Controls", summary: "Button, Switch, Slider and the knob slider, Segments, Date/Time/Color pickers, menus, tooltips, keyboard", source: #"""
title "Controls"
import ui

state taps = 0
state notifications = true
state sounds = false
state volume = 0.4
state progress = 0.3
state size = 2
state tab = 0
state checked = true
state option = 1
state time = ["hours": 9, "minutes": 30, "seconds": nil]
state color = "#2481cc"
state picked = "Nothing picked yet"
state focus = "Press Tab to move focus"

on chosen(value) { picked = "Picked \(value)" }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Controls").font(.largeTitle)
            Text("Buttons, switches, sliders, pickers, menus, tooltips and keyboard navigation").color(.secondary)
        }

        Demo(title: "Button", note: "Button(\"title\") is styled like the app's buttons; Button { label } draws only its label; pressScale, hoverColor and disabled states") {
            HStack(spacing: 10) {
                Button("Default") { taps += 1 }.id("plain")
                Button { Text("Plain").color(.accent) }.onTap { taps += 1 }.id("label")
                Button { HStack(spacing: 6) { Image("star.fill").frame(width: 14, height: 14); Text("Filled") } }.onTap { taps += 1 }.padding(h: 14, v: 7).background(.accent).color(.accentText).cornerRadius(9).pressScale(0.97).id("filled")
                Text("Hover me").padding(h: 14, v: 7).background(.surface).hoverColor(.highlight).cornerRadius(9).cursor("pointingHand").onTap { taps += 1 }.id("hover")
                Button("Disabled") { taps += 1 }.disabled(true).id("disabled")
            }
            Text(plural(taps, "# tap", "# taps")).font(.caption).color(.secondary)
        }

        Demo(title: "Switch", note: "Toggle animates its knob on a spring; a host can supply its native control instead") {
            HStack { Text("Notifications"); Spacer(); Toggle(isOn: $notifications).id("toggle") }
            HStack { Text("Sounds"); Spacer(); Switch(on: sounds).onTap { sounds = !sounds }.id("switch") }
            HStack(spacing: 12) {
                Checkbox(selected: checked).onTap { checked = !checked }.pressScale(1.03).id("checkbox")
                Text("Checkbox")
                Spacer()
                for i in range(3) key i { Radio(selected: option == i).onTap { option = i }.id("radio\(i)") }
                Text("Radio")
            }
        }

        Demo(title: "Slider", note: "A plain slider, the LinearProgressControl knob slider (lineWidth:) and the vertical volume slider") {
            HStack(spacing: 10) {
                Image("speaker.fill").color(.secondary)
                Slider(value: $volume).fillWidth().id("slider")
                Text("\(round(volume * 100))%").monospaced("digits").frame(width: 44).textAlign(.trailing)
            }
            HStack(spacing: 10) {
                Slider(progress, lineWidth: 3).frame(height: 20).fillWidth().onChange { progress = newValue }.id("knob")
                Text("\(round(progress * 100))%").monospaced("digits").frame(width: 44).textAlign(.trailing)
            }
            HStack(spacing: 16) {
                Slider(value: $volume, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).id("vertical")
                VStack(spacing: 8, alignment: .leading) {
                    Progress(volume).tint(volume > 0.8 ? .red : .green).frame(width: 160)
                    StepSlider(value: size, steps: ["XS", "S", "M", "L", "XL"]).frame(width: 240, height: 70).onChange { size = newValue }.id("steps")
                }
            }
        }

        Demo(title: "Segments", note: "The liquid-glass segment control with a sliding selection pill") {
            Segments(titles: ["Day", "Week", "Month"], selected: tab, compact: true).frame(width: 260, height: 30).onChange { tab = newValue }.id("segments")
        }

        Demo(title: "Pickers", note: "DatePicker capsule, TimePicker fields and the WallpaperColorPicker plane") {
            HStack(spacing: 12) {
                DatePicker(title: "23 Nov 2026", width: 124, label: "Date").onTap { picked = "Date picker tapped" }.id("date")
                TimePicker(time: time).frame(width: 120, height: 30).glass(radius: 16).onChange { time = newValue }.id("time")
                Text("\(time.hours):\(padStart(str(time.minutes), 2, "0"))").monospaced("digits").color(.secondary)
            }
            HStack(spacing: 12) {
                ColorPicker(color: color).frame(width: 220, height: 122).onChange { color = newValue }.id("color")
                VStack(spacing: 6) {
                    Rect().fill(color).frame(width: 60, height: 60).cornerRadius(12)
                    Text(color).font(.caption).monospaced()
                }
            }
        }

        Demo(title: "Menus", note: "ui.menu opens the app menu; right click (onMenu) works anywhere; Menu draws the rows inline") {
            HStack(spacing: 10) {
                Button("Open menu") { ui.menu("chosen", ["Every 30 minutes", "Every hour", ["title": "Every day", "id": "day"], ["separator": true], ["title": "Never", "id": "never", "destructive": true]]) }.id("menu.button")
                Text("Right click me").padding(h: 12, v: 6).background(.surface).cornerRadius(8).onMenu { ui.menu("chosen", ["Copy", "Forward", ["title": "Delete", "id": "delete", "destructive": true]]) }.id("menu.right")
            }
            Text(picked).font(.caption).color(.secondary)
            Menu(items: [["title": "Reply", "key": "⌘R"], ["title": "Copy Link", "key": "⌘C"], ["separator": true], ["title": "Pin", "checked": true], ["title": "Delete", "destructive": true]], selected: -1, hovered: 1).frame(width: 220).id("menu.inline")
        }

        Demo(title: "Tooltips", note: "tooltip(…) shows the system help tag after the hover delay") {
            HStack(spacing: 10) {
                Image("info.circle").frame(width: 18, height: 18).color(.accent).tooltip("Loom shows the system help tag")
                Text("Hover the icon and this text").tooltip("Tooltips follow clipping and scrolling")
            }.id("tooltips")
        }

        Demo(title: "Keyboard", note: "Tab and Shift-Tab move focus through these rows; Space or Return activates, arrows move sliders, Esc clears") {
            for r in ["Account", "Privacy", "Appearance"] key r {
                HStack { Text(r); Spacer(); Text("›").color(.secondary) }.padding(h: 12, v: 8).background(.surface).cornerRadius(8).fillWidth().onTap { focus = "Opened \(r)" }.id("key.\(r)")
            }
            Text(focus).font(.caption).color(.secondary)
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let visuals = LoomGalleryPage(id: "visuals", title: "Visuals", summary: "Shapes, gradients, shadows, animated blur, glass and glassGroup, materials, particles, shaders, a Path waveform, charts", source: #"""
title "Visuals"
state blurred = false
state glassTint = false
state burst = 0
state effect = 0
state playing = 0.35
state picked = ""
state peaks = [0.2, 0.5, 0.9, 0.6, 0.3, 0.8, 1, 0.7, 0.4, 0.2, 0.5, 0.9, 0.6, 0.35, 0.7, 0.95, 0.5, 0.3, 0.6, 0.8, 0.4, 0.25, 0.55, 0.85, 0.65, 0.3, 0.45, 0.7]
state usage = [["id": "photos", "count": 420, "color": "#3d9df5"], ["id": "videos", "count": 260, "color": "#f5a33d"], ["id": "files", "count": 120, "color": "#5ac85a"], ["id": "music", "count": 60, "color": "#c35af5"]]
state series = [12, 18, 15, 26, 22, 31, 28, 36, 33, 41]
component Waveform(peaks, width = 200, height = 34, from = 0, to = nil, progress = 0, color = "accent", outside = nil, played = nil, bars = nil) {
    let metrics = bars ?? ["width": 2]
    let bar = max(0.5, metrics.width ?? 2)
    let gap = max(0, metrics.gap ?? 1)
    let shortest = max(0, metrics.min ?? 2)
    let tallest = max(0, metrics.max ?? 11)
    let radius = max(0, metrics.radius ?? 1)
    let bottom = metrics.alignment == "bottom"
    let step = bar + gap
    let slots = max(0, min(count(peaks), floor((width + gap) / step)))
    let every = to == nil || (from == 0 && to == 0)
    let heights = map(range(slots), i => min(tallest, max(shortest, clamp(peaks[i] ?? 0, 0, 1) * tallest)))
    let tops = map(heights, h => bottom ? height - h : (height - h) / 2)
    let line = radius <= 0 || (radius >= bar / 2 && min(shortest, tallest) >= bar)
    let inset = radius <= 0 ? 0 : bar / 2
    let corners = line ? [] : map(heights, h => min(radius, bar / 2, h / 2))
    let inside = filter(range(slots), i => every || (i * step + bar / 2 >= from && i * step + bar / 2 < to))
    let outer = every ? [] : filter(range(slots), i => !(i * step + bar / 2 >= from && i * step + bar / 2 < to))
    let insidePath = line ? join(map(inside, i => "M\(i * step + bar / 2) \(tops[i] + inset)v\(heights[i] - 2 * inset)"), "") : join(map(inside, i => "M\(i * step + corners[i]) \(tops[i])h\(bar - 2 * corners[i])a\(corners[i]) \(corners[i]) 0 0 1 \(corners[i]) \(corners[i])v\(heights[i] - 2 * corners[i])a\(corners[i]) \(corners[i]) 0 0 1 \(-corners[i]) \(corners[i])h\(2 * corners[i] - bar)a\(corners[i]) \(corners[i]) 0 0 1 \(-corners[i]) \(-corners[i])v\(2 * corners[i] - heights[i])a\(corners[i]) \(corners[i]) 0 0 1 \(corners[i]) \(-corners[i])z"), "")
    let outerPath = line ? join(map(outer, i => "M\(i * step + bar / 2) \(tops[i] + inset)v\(heights[i] - 2 * inset)"), "") : join(map(outer, i => "M\(i * step + corners[i]) \(tops[i])h\(bar - 2 * corners[i])a\(corners[i]) \(corners[i]) 0 0 1 \(corners[i]) \(corners[i])v\(heights[i] - 2 * corners[i])a\(corners[i]) \(corners[i]) 0 0 1 \(-corners[i]) \(corners[i])h\(2 * corners[i] - bar)a\(corners[i]) \(corners[i]) 0 0 1 \(-corners[i]) \(-corners[i])v\(2 * corners[i] - heights[i])a\(corners[i]) \(corners[i]) 0 0 1 \(corners[i]) \(-corners[i])z"), "")
    let start = every ? 0 : from
    let shown = max(0, min(progress, every ? width : to) - start)
    let cap = radius <= 0 ? "butt" : "round"
    ZStack(alignment: .topLeading) {
        if outerPath != "" {
            if line { Path(outerPath).contentMode("original").border(outside ?? color, bar).lineCap(cap).frame(width: width, height: height) }
            else { Path(outerPath).contentMode("original").fill(outside ?? color).frame(width: width, height: height) }
        }
        if insidePath != "" {
            if line { Path(insidePath).contentMode("original").border(color, bar).lineCap(cap).frame(width: width, height: height) }
            else { Path(insidePath).contentMode("original").fill(color).frame(width: width, height: height) }
        }
        if insidePath != "" && shown > 0 {
            ZStack(alignment: .topLeading) {
                if line { Path(insidePath).contentMode("original").border(played ?? color, bar).lineCap(cap).frame(width: width, height: height).offset(x: -start) }
                else { Path(insidePath).contentMode("original").fill(played ?? color).frame(width: width, height: height).offset(x: -start) }
            }.frame(width: shown, height: height).clip().offset(x: start)
        }
    }.frame(width: width, height: height)
}

func chartPath(values, w, h) = join(map(values, (v, i) => (i == 0 ? "M" : "L") + str(i * w / (count(values) - 1)) + " " + str(h - v * h / 45)), " ")

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

component Swatch(label) {
    VStack(spacing: 6) {
        ZStack { content }.frame(width: 96, height: 72)
        Text(label).font(.caption).color(.secondary)
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Visuals").font(.largeTitle)
            Text("Shapes, gradients, shadows, blur, glass, materials, particles, shaders and charts").color(.secondary)
        }

        Demo(title: "Shapes and paths", note: "Rect, Circle, rounded and per-corner radii, borders, dashes, SVG Path and Svg") {
            Wrap(spacing: 12) {
                Swatch(label: "Rect") { Rect().fill(.accent).frame(width: 64, height: 48) }
                Swatch(label: "rounded") { Rect().fill(.green).frame(width: 64, height: 48).cornerRadius(14) }
                Swatch(label: "corners") { Rect().fill(.orange).frame(width: 64, height: 48).cornerRadius(topLeading: 20, bottomTrailing: 20) }
                Swatch(label: "Circle") { Circle().fill(.purple).frame(width: 52, height: 52) }
                Swatch(label: "border") { Rect().frame(width: 64, height: 48).border(.accent, 2).cornerRadius(10) }
                Swatch(label: "dash") { Path("M4 4 H92 V68 H4 Z").frame(width: 88, height: 60).border(.red, 2).dash([6, 4]) }
                Swatch(label: "Path") { Path("M12 2 L15 9 L22 9 L16.5 13.5 L18.5 21 L12 16.5 L5.5 21 L7.5 13.5 L2 9 L9 9 Z").frame(width: 52, height: 52).fill(.yellow) }
                Swatch(label: "Svg") { Svg("""<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="10" fill="currentColor" opacity="0.2"/><path d="M7 12l3 3 7-7" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/></svg>""").frame(width: 52).color(.accent) }
            }.id("shapes")
        }

        Demo(title: "Gradients", note: "Linear and radial gradients, the chat wallpaper gradient and the loading shimmer") {
            Wrap(spacing: 12) {
                Swatch(label: "linear") { Rect().frame(width: 96, height: 64).gradient(colors: ["accent", "purple"], angle: 45).cornerRadius(12) }
                Swatch(label: "radial") { Rect().frame(width: 96, height: 64).gradient(colors: ["#ffd166", "#ef476f"], type: "radial").cornerRadius(12) }
                Swatch(label: "wallpaper") { Rect().frame(width: 96, height: 64).gradient(colors: ["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"], type: "wallpaper", phase: burst).cornerRadius(12).animation(0.5).onTap { burst += 1 } }
                Swatch(label: "shimmer") { Rect().frame(width: 96, height: 64).gradient(type: "shimmer", colors: ["#e6e6eb", "#f7f7fa"], band: 120, duration: 1.5).cornerRadius(12) }
            }.id("gradients")
        }

        Demo(title: "Shadows and blur", note: "shadow(color:radius:x:y:) follows the rounded rect; blur(radius) animates with the view's animation") {
            HStack(spacing: 18) {
                Rect().fill(.card).frame(width: 90, height: 64).cornerRadius(12).shadow(color: "#000000", radius: 10, y: 4, opacity: 0.25).id("shadow")
                ZStack {
                    Rect().frame(width: 90, height: 64).gradient(colors: ["red", "blue"], angle: 0).cornerRadius(12)
                    Text("LOOM").font(size: 20, weight: .bold).color("#ffffff")
                }.blur(blurred ? 8 : 0).animation(.spring).onTap { blurred = !blurred }.id("blur")
                Button(blurred ? "Unblur" : "Blur") { blurred = !blurred }
            }
        }

        Demo(title: "Glass and materials", note: "glass() is liquid glass in the app (a drawn fallback elsewhere); glassGroup() shares one backdrop; backdrop() blurs what is behind") {
            ZStack {
                Rect().frame(height: 130).fillWidth().gradient(colors: ["#ff9a9e", "#fad0c4", "#a1c4fd", "#c2e9fb"], angle: 30)
                HStack(spacing: 10) {
                    Text("glass").padding(h: 16, v: 9).glass(radius: 18, tint: glassTint ? "accent@0.3" : "", interactive: true).onTap { glassTint = !glassTint }.id("glass")
                    HStack(spacing: 6) {
                        ZStack { Image("heart.fill").frame(width: 16, height: 16) }.frame(width: 36, height: 36).glass(radius: 18)
                        ZStack { Image("star.fill").frame(width: 16, height: 16) }.frame(width: 36, height: 36).glass(radius: 18)
                    }.glassGroup(spacing: 6).id("glassgroup")
                    Text("blur 20").padding(h: 14, v: 9).backdrop(blur: 20, saturation: 1.8).cornerRadius(12).id("backdrop")
                    Text("material").padding(h: 14, v: 9).backdrop(material: "ultraDark").color("#ffffff").cornerRadius(12).id("material")
                }
            }.cornerRadius(12).clip()
        }

        Demo(title: "Particles", note: "Core Animation emitters on the render server, plus replicate() and the spoiler dust") {
            HStack(spacing: 12) {
                Rect().frame(width: 120, height: 90).fill(.surface).cornerRadius(10).clip().particles(birthRate: 40, lifetime: 2, velocity: 50, velocityRange: 20, emissionRange: 40, alphaSpeed: -0.5, color: "accent", y: 1, size: 6).id("particles")
                ZStack { Circle().frame(width: 8, height: 8).fill(.accent).offset(y: -26).keyframes(opacity: [1, 0.15], duration: 1, repeat: true) }.frame(width: 70, height: 70).replicate(count: 12, rotation: 30, delay: 0.083).id("replicate")
                Rect().frame(width: 120, height: 90).gradient(colors: ["#5b86e5", "#36d1dc"], angle: 60).cornerRadius(10).clip().particles(style: "spoiler", revealed: false).id("dust")
            }
        }

        Demo(title: "Shaders", note: "Metal effects over a view's content and MetalView fills; tap to switch the effect") {
            HStack(spacing: 12) {
                MetalView("aurora", "accent", "pink", "teal", 0.6, animated: true).frame(width: 120, height: 90).cornerRadius(12).id("aurora")
                VStack(spacing: 6) {
                    if effect == 0 { Text("Wave").font(size: 22, weight: .bold).padding(12).background(.accent).color(.accentText).cornerRadius(10).shader("wave", 3, 30, 2, animated: true) }
                    if effect == 1 { Text("Pixels").font(size: 22, weight: .bold).padding(12).background(.green).color("#ffffff").cornerRadius(10).layerEffect("pixellate", 4) }
                    if effect == 2 { Text("Glow").font(size: 22, weight: .bold).padding(12).color(.accent).layerEffect("glow", "accent", 8, 1.2) }
                    if effect == 3 { Text("Shimmer").font(size: 22, weight: .bold).padding(12).background(.orange).color("#ffffff").cornerRadius(10).colorEffect("shimmer", "#ffffff", 60, 1.6, animated: true) }
                }.frame(width: 160, height: 90).onTap { effect = (effect + 1) % 4 }.id("shader")
            }
        }

        Demo(title: "Waveform", note: "A voice message waveform drawn as one Path of rounded bars, with a clipped copy for the played part") {
            Waveform(peaks, width: 140, height: 28, progress: playing * 140, color: "secondary@0.5", outside: "secondary@0.25", played: "accent", bars: ["width": 3, "gap": 2, "min": 3, "max": 24, "radius": 1.5]).frame(width: 140, height: 28).id("waveform")
            Slider(value: $playing).frame(width: 140)
        }

        Demo(title: "Charts", note: "PieChart (storage usage), and line and bar charts built from Path and Rect") {
            HStack(spacing: 16, alignment: .top) {
                PieChart(usage, text: "860 MB").borderColor(.background).lineWidth(1).color(.text).tint("#ffffff").frame(width: 180, height: 150).onChange { picked = newValue }.id("pie")
                VStack(spacing: 8, alignment: .leading) {
                    ZStack {
                        Path(chartPath(series, 200, 70)).frame(width: 200, height: 70).border(.accent, 2).lineCap("round").lineJoin("round")
                    }.frame(width: 200, height: 70).id("line")
                    HStack(spacing: 4, alignment: .bottom) {
                        for v, i in series key i { Rect().fill(i == count(series) - 1 ? .accent : "accent@0.35").frame(width: 16, height: v * 1.6).cornerRadius(topLeading: 3, topTrailing: 3) }
                    }.frame(height: 70, alignment: .bottom).id("bars")
                    Text(picked == "" ? "Click a pie section" : "Picked \(picked)").font(.caption).color(.secondary)
                }
            }
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let motion = LoomGalleryPage(id: "motion", title: "Motion", summary: "Transitions, springs, 3D flip, keyframes, matchedGeometry, reveal and content transitions", source: #"""
title "Motion"
state shown = true
state items = [1, 2, 3]
state next = 4
state flipped = false
state springy = false
state run = 0
state selected = 0
state expanded = false
state progress = 0.5
state count = 0

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

component Chip(n) {
    ZStack { Text("\(n)").font(.headline).color(.accentText) }.frame(width: 44, height: 44).background(hsl(n * 47 % 360, 60, 55)).cornerRadius(10)
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Motion").font(.largeTitle)
            Text("Transitions, springs, keyframes, matched geometry and content transitions").color(.secondary)
        }

        Demo(title: "Transitions", note: "if/for children appear and leave with fade, pop, slide, bounce and grow|shrink") {
            HStack(spacing: 8) {
                Button(shown ? "Hide" : "Show") { withAnimation(0.3) { shown = !shown } }.id("transition.toggle")
                Button("Insert") { withAnimation(0.3) { items = [next] + items; next += 1 } }.id("transition.insert")
                Button("Remove") { withAnimation(0.3) { if count(items) > 0 { items.remove(at: count(items) - 1) } } }.id("transition.remove")
                Button("Shuffle") { withAnimation(0.35) { items = sortBy(items, x => random(x * 7 + next)) ; next += 1 } }.id("transition.shuffle")
            }
            HStack(spacing: 10) {
                if shown { Text("fade").padding(8).background(.surface).cornerRadius(8).transition(.fade) }
                if shown { Text("pop").padding(8).background(.surface).cornerRadius(8).transition(.pop) }
                if shown { Text("slide").padding(8).background(.surface).cornerRadius(8).transition(.slide) }
                if shown { Text("bounce").padding(8).background(.surface).cornerRadius(8).transition(.bounce) }
            }.frame(height: 40)
            HStack(spacing: 8) {
                for n in items key n { Chip(n: n).transition("grow|shrink").animation(.snappy) }
            }.frame(height: 48).id("keyed")
        }

        Demo(title: "Springs and curves", note: "animation(.spring / .bouncy / .smooth / .snappy), spring(response:bounce:) and cubic curves; tap to run") {
            for c in ["spring", "bouncy", "smooth", "snappy", "easeInOut", "linear"] key c {
                HStack(spacing: 10) {
                    Text(c).font(.caption).monospaced().frame(width: 76)
                    ZStack(alignment: .leading) {
                        Circle().fill(.accent).frame(width: 18, height: 18).offset(x: springy ? 220 : 0).animation(duration: 0.8, curve: c)
                    }.frame(width: 240, height: 18)
                }
            }
            Button("Run") { springy = !springy }.id("springs.run")
        }

        Demo(title: "3D flip", note: "rotation3D with perspective and backface(false) for a two-sided card") {
            ZStack {
                ZStack { Text("Front").font(.title).color(.accentText) }.frame(width: 160, height: 96).background(.accent).cornerRadius(14).backface(false).rotation3D(flipped ? 180 : 0, axis: "y", perspective: 600).animation(.spring)
                ZStack { Text("Back").font(.title).color("#ffffff") }.frame(width: 160, height: 96).background(.purple).cornerRadius(14).backface(false).rotation3D(flipped ? 0 : -180, axis: "y", perspective: 600).animation(.spring)
            }.onTap { flipped = !flipped }.id("flip")
        }

        Demo(title: "Keyframes", note: "keyframes(scale:rotation:opacity:x:y:times:) timelines, replayed by restart: and scrubbed by a slider") {
            HStack(spacing: 24) {
                Rect().fill(.orange).frame(width: 44, height: 44).cornerRadius(10).keyframes(scale: [1, 1.4, 0.8, 1], rotation: [0, 90, 180, 360], times: [0, 0.3, 0.7, 1], duration: 1.2, restart: run).id("keyframes")
                Circle().fill(.green).frame(width: 20, height: 20).keyframes(y: [0, -30, 0], duration: 0.8, repeat: true, curve: "easeInOut").id("bounce")
                Rect().fill(.accent).frame(width: 40, height: 40).cornerRadius(8).keyframes(scale: [0.5, 1.2, 1], rotation: [0, 180, 360], times: [0, 0.6, 1], duration: 1).scrub(by: progress).id("scrub")
            }.frame(height: 70)
            HStack(spacing: 10) {
                Button("Replay") { run += 1 }
                Slider(value: $progress).frame(width: 180)
            }
        }

        Demo(title: "matchedGeometry", note: "The selection pill moves between items because both share one matchedGeometry id") {
            HStack(spacing: 4) {
                for n, i in ["All", "Unread", "Personal", "Bots"] key n {
                    ZStack {
                        if selected == i { Rect().fill(.accent).cornerRadius(14).frame(height: 28).fillWidth().matchedGeometry("pill").animation(.snappy) }
                        Text(n).color(selected == i ? .accentText : .text).padding(h: 12)
                    }.frame(height: 28).onTap { withAnimation(0.3) { selected = i } }
                }
            }.id("matched")
        }

        Demo(title: "Reveal and content transitions", note: "A container that grows to reveal content, and a text that pushes its new value in") {
            VStack(spacing: 8, alignment: .leading) {
                HStack { Text("Details"); Spacer(); Text(expanded ? "▲" : "▼").color(.secondary) }.onTap { withAnimation(0.3) { expanded = !expanded } }
                if expanded {
                    Text("The parent stack animates its height while this paragraph fades in, so nothing jumps.").color(.secondary).transition(.fade)
                }
            }.padding(10).background(.surface).cornerRadius(10).clip().id("reveal")
            HStack(spacing: 10) {
                Text("\(count)").font(.title).contentTransition("push").id("push")
                Button("Next") { count += 1 }
            }
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let media = LoomGalleryPage(id: "media", title: "Media", summary: "Image sources, Svg, Lottie, stickers, custom emoji and hosted video", source: #"""
title "Media"
state symbol = 0
state playing = false
state lottie = "business_hours"
state sticker = ""
state video = ""

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

component Tile(label) {
    VStack(spacing: 6) {
        ZStack { content }.frame(width: 72, height: 72).background(.surface).cornerRadius(12).clip()
        Text(label).font(.caption).color(.secondary)
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Media").font(.largeTitle)
            Text("Image sources, vector drawings, Lottie, stickers and video from the host").color(.secondary)
        }

        Demo(title: "Image sources", note: "SF Symbols tinted with the foreground colour, theme images, content modes and cross-fades") {
            HStack(spacing: 12) {
                Tile(label: "symbol") { Image("paperplane.fill").frame(width: 32, height: 32).color(.accent) }
                Tile(label: "theme") { Image("icon.quote").color(.accent) }
                Tile(label: "crossfade") { Image(["sun.max.fill", "moon.fill", "cloud.fill"][symbol]).frame(width: 32, height: 32).color(.orange).crossfade(0.3) }.onTap { symbol = (symbol + 1) % 3 }.id("crossfade")
                Tile(label: "fill") { Image("photo.artframe").frame(width: 72, height: 72).contentMode("fill").color(.purple) }
                Tile(label: "mask") { Image("person.crop.square.fill").frame(width: 56, height: 56).color(.green).mask("circle") }
            }.id("images")
        }

        Demo(title: "Vector drawings", note: "Svg compiles SVG at build time; currentColor follows .color, so icons follow the theme") {
            HStack(spacing: 16) {
                Svg("""<svg viewBox="0 0 48 48"><rect x="4" y="4" width="40" height="40" rx="10" fill="currentColor" opacity="0.15"/><path d="M14 30 L22 18 L28 26 L32 22 L38 30 Z" fill="currentColor"/><circle cx="32" cy="15" r="4" fill="currentColor"/></svg>""").frame(width: 56).color(.accent)
                Svg("""<svg viewBox="0 0 48 48"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff9a9e"/><stop offset="1" stop-color="#a18cd1"/></linearGradient></defs><circle cx="24" cy="24" r="20" fill="url(#g)"/></svg>""").frame(width: 56)
                Path("M4 40 C30 0 60 80 116 30").frame(width: 120, height: 56).border(.accent, 3).lineCap("round").stroke(end: playing ? 1 : 0.2).animation(duration: 0.8, curve: "easeInOut").onTap { playing = !playing }.id("stroke")
            }
        }

        Demo(title: "Lottie", note: "Media(\"lottie:<name>\") plays a bundled animation with the app's own player; :once and :tint variants") {
            HStack(spacing: 16) {
                Media("lottie:\(lottie)").frame(width: 96, height: 96).id("lottie")
                Media("lottie:\(lottie):tint").frame(width: 64, height: 64).color(.accent).id("lottie.tint")
                VStack(spacing: 6, alignment: .leading) {
                    for n in ["business_hours", "duck_empty", "gift"] key n {
                        Text(n).font(.caption).color(lottie == n ? .accent : .secondary).onTap { lottie = n }
                    }
                }
            }
        }

        Demo(title: "Stickers and custom emoji", note: "Media(\"sticker:<id>\") plays an account sticker the screen registered; Media(\"emoji:<fileId>\") a custom emoji") {
            HStack(spacing: 16) {
                Media(sticker == "" ? "sticker:demo" : sticker).frame(width: 96, height: 96).background(.surface).cornerRadius(12).id("sticker")
                Media("emoji:demo").frame(width: 40, height: 40).id("emoji")
                Text(sticker == "" ? "The host registers stickers with LoomStickerFiles; LoomLab draws a stub" : sticker).font(.caption).color(.secondary).lineLimit(3)
            }
        }

        Demo(title: "Video", note: "Hosted media views (video, players) sit in the layout like any view; aboveNatives() draws Loom content over them") {
            ZStack(alignment: .bottomLeading) {
                Media(video == "" ? "video" : video).frame(height: 150).fillWidth().background("#000000").id("video")
                Text("LIVE").font(size: 11, weight: .bold).color("#ffffff").padding(h: 8, v: 3).background(.red).cornerRadius(6).margin(10).aboveNatives()
            }.cornerRadius(12).clip()
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let loom2d = LoomGalleryPage(id: "loom2d", title: "Loom2D", summary: "A physics scene: bodies, drag, joints, collisions, confetti", source: #"""
title "Loom2D"
import p2d

state balls = [0, 1, 2, 3, 4]
state next = 5
state hits = 0
state rests = 0
state over = true
state name = ""
state alerts = true
state drops = 0

on collide(a, b, speed) { if speed > 300 { hits += 1 } }
on settle() { rests += 1 }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Loom2D").font(.largeTitle)
            Text("Rigid-body physics on ordinary views: bodies, joints, drag, events and confetti").color(.secondary)
        }

        Demo(title: "A 2D scene", note: "Physics { } runs a Box2D-style world; drag the cards and balls, shake the box, throw confetti") {
            HStack(spacing: 8) {
                Button("Add ball") { balls = balls + [next]; next += 1 }.id("p2d.add")
                Button("Shake") { p2d.shake(900) }.id("p2d.shake")
                Button("Confetti") { p2d.confetti(120) }.id("p2d.confetti")
                Button("Reset") { p2d.reset() }.id("p2d.reset")
                Spacer()
                Text("\(hits) hits · \(rests) rests").font(.caption).color(.secondary).monospaced("digits")
            }
            Physics(gravity: [0, 1400]) {
                ZStack { Text("Drag me").font(.headline).color(.accentText) }.frame(width: 130, height: 60).background(.accent).cornerRadius(14).offset(x: 30, y: 10).rotation(-8).body(.dynamic, restitution: 0.3, drag: true).id("card")
                ZStack { Text("Loom").font(.headline).color("#ffffff") }.frame(width: 100, height: 50).background(.purple).cornerRadius(12).offset(x: 220, y: 0).rotation(12).body(.dynamic, restitution: 0.4, drag: true).id("card2")
                for b in balls key b {
                    Circle().fill(hsl(b * 61 % 360, 70, 55)).frame(width: 30, height: 30).offset(x: 40 + (b * 53) % 300, y: 80).body(.dynamic, shape: .circle, restitution: 0.6, drag: true).id("ball\(b)")
                }
                Rect().fill(.secondary, opacity: 0.4).frame(width: 140, height: 10).cornerRadius(5).offset(x: 60, y: 190).rotation(10).body(.static).id("ramp")
                Circle().fill(.orange, opacity: 0.7).frame(width: 40, height: 40).offset(x: 260, y: 170).body(.static).id("bumper")
                Rect().fill(.green).frame(width: 90, height: 14).cornerRadius(7).offset(x: 200, y: 240).body(.dynamic).joint(to: "anchor", kind: .revolute, motor: 120, torque: 4000).id("paddle")
                Circle().fill(.secondary).frame(width: 10, height: 10).offset(x: 240, y: 242).body(.static).id("anchor")
            }.frame(height: 300).fillWidth().background(.surface).cornerRadius(12).clip().id("physics")
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let loom2dNative = LoomGalleryPage(id: "loom2d-native", title: "Loom2D + native views", summary: "Bodies falling on native controls, drawn over or under them", source: #"""
title "Loom2D with native views"
import p2d

state balls = [0, 1, 2, 3, 4]
state next = 5
state hits = 0
state rests = 0
state over = true
state name = ""
state alerts = true
state drops = 0

on collide(a, b, speed) { if speed > 300 { hits += 1 } }
on settle() { rests += 1 }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Loom2D with native views").font(.largeTitle)
            Text("Physics bodies next to native controls (one Physics world per view, so this is its own page)").color(.secondary)
        }

        Demo(title: "2D with native controls", note: "Bodies fall on a native text field and switch row; toggle whether the balls draw over the native views (aboveNatives) or under them") {
            HStack(spacing: 10) {
                Text("Draw balls over native views")
                Spacer()
                Toggle(isOn: $over).id("p2d.over")
            }
            HStack(spacing: 8) {
                Button("Drop balls") { drops += 1; p2d.burst(180, 0, 40, 600) }.id("p2d.drop")
                Button("Wake") { p2d.jump("field", 500, 40) }.id("p2d.jump")
            }
            Physics(gravity: [0, 1200]) {
                VStack(spacing: 10, alignment: .leading) {
                    TextField("A native text field", text: $name).frame(width: 260).id("field.native")
                    HStack { Text("Native switch"); Spacer(); Toggle(isOn: $alerts) }.padding(h: 10, v: 6).frame(width: 260).background(.card).cornerRadius(10)
                }.offset(x: 40, y: 110).body(.static).id("field")
                for b in range(8) key b {
                    Circle().fill(hsl(b * 45, 75, 55)).frame(width: 26, height: 26).offset(x: 50 + b * 34, y: 10 + (b % 3) * 20).body(.dynamic, restitution: 0.5, drag: true).aboveNatives(over).id("drop\(b)_\(drops)")
                }
            }.frame(height: 230).fillWidth().background(.surface).cornerRadius(12).clip().id("physics.native")
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let loom3d = LoomGalleryPage(id: "loom3d", title: "Loom3D", summary: "A Metal scene with terrain, meshes, voxels, lighting and picking", source: #"""
title "Loom3D"
import g3d

voxels sprout(palette: ["g": "#4caf50", "d": "#2e7d32", "b": "#8d6e63", "o": "#ff9f43"], size: [3, 4, 3], data: """
... .b. ...
... .b. ...
.g. gdg .g.
... .o. ...
""", scale: 0.35)

state spin = true
state picked = "Click a shape"
state dark = false
state sounds = true
state volume = 0.6
state saved = 0
state name = ""

on tap3d(id, x, y, z) { picked = id == "" ? "Ground at \(round(x)), \(round(z))" : "Picked \(id)" }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Loom3D").font(.largeTitle)
            Text("Metal 3D scenes: meshes, voxels, lights, shadows, motion, picking, and real views in 3D").color(.secondary)
        }

        Demo(title: "A 3D scene", note: "Scene3D(camera:) with lights, shadows, PBR materials, a voxel model, spin and move; click a shape") {
            HStack(spacing: 10) {
                Text(picked).font(.caption).color(.secondary)
                Spacer()
                Text("Spin")
                Toggle(isOn: $spin).id("g3d.spin")
            }
            Scene3D(camera: .perspective(fov: 45, position: [0, 4, 9], target: [0, 0.8, 0]), background: "#1d2433", fog: [12, 30]) {
                Light(.ambient, intensity: 0.6)
                Light(.directional, intensity: 0.9, direction: [-0.5, -1, -0.4])
                Light(.point, color: "#ff9f43", intensity: 1.2, range: 6).position([2, 2, 1])
                Terrain(size: [40, 40], cell: 0.5, height: .noise(seed: 11, amplitude: 0.8, scale: 3, octaves: 3),
                        colors: [[0, "#304756"], [0.5, "#486b67"], [0.8, "#849475"]])
                    .position([0, -0.48, 0]).id("terrain")
                Mesh(.box).size(1.2).position([-2.2, 0.6, 0]).material(.pbr("#e5484d", roughness: 0.4)).spin(spin ? [0, 40, 0] : [0, 0, 0]).id("box")
                Mesh(.sphere).size(1.3).position([0, 0.65, -0.5]).material(.pbr("#4c8bf5", roughness: 0.2, metalness: 0.6)).id("sphere")
                Mesh(.cylinder).size([0.9, 1.6, 0.9]).position([2.2, 0.8, 0]).material(.lambert("#34c759")).spin(spin ? [30, 0, 0] : [0, 0, 0]).id("cylinder")
                Voxels("sprout").position([0, 0, 2]).spin(spin ? [0, -60, 0] : [0, 0, 0]).id("sprout")
                Mesh(.box).size([0.5, 0.3, 0.8]).position([0, 0.15, 3.5]).color("#ffd166").move([2, 0, 0], wrap: [-5, 5]).id("cart")
            }.frame(height: 300).fillWidth().cornerRadius(12).clip().id("scene3d")
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let loom3dNative = LoomGalleryPage(id: "loom3d-native", title: "Loom3D + native views", summary: "Real controls on a 3D panel and a native field over the scene", source: #"""
title "Loom3D with native views"
import g3d

voxels sprout(palette: ["g": "#4caf50", "d": "#2e7d32", "b": "#8d6e63", "o": "#ff9f43"], size: [3, 4, 3], data: """
... .b. ...
... .b. ...
.g. gdg .g.
... .o. ...
""", scale: 0.35)

state spin = true
state picked = "Click a shape"
state dark = false
state sounds = true
state volume = 0.6
state saved = 0
state name = ""

on tap3d(id, x, y, z) { picked = id == "" ? "Ground at \(round(x)), \(round(z))" : "Picked \(id)" }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Loom3D with native views").font(.largeTitle)
            Text("Real controls in a 3D scene and a native field over it (one Scene3D per view, so this is its own page)").color(.secondary)
        }

        Demo(title: "3D with native views", note: "Panel3D(.layers) puts real controls in the scene (taps, focus, VoiceOver work); a native text field floats over the Metal layer") {
            ZStack(alignment: .topLeading) {
                Scene3D(camera: .perspective(fov: 50, position: [0, 2.6, 6.2], target: [0, 1.9, 0]), background: dark ? "#0f131c" : "#2a3550") {
                    Light(.ambient, intensity: 0.7)
                    Light(.directional, intensity: 0.85, direction: [-0.45, -1, -0.55])
                    Mesh(.plane).size([30, 1, 30]).color("#34405a")
                    Mesh(.sphere).size(0.9).position([2.6, 0.45, -0.6]).material(.pbr("#ff9f43", roughness: 0.35))
                    Mesh(.box).size(0.7).position([-2.7, 0.35, -1.2]).color("#e5484d").spin([0, 30, 0])
                    Panel3D(width: 3.4) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Settings in 3D").font(size: 17, weight: .bold)
                            HStack { Text("Sounds"); Spacer(); Toggle(isOn: $sounds).id("panel.sounds") }
                            HStack { Text("Dark scene"); Spacer(); Toggle(isOn: $dark).id("panel.dark") }
                            Slider(value: $volume).id("panel.volume")
                            Button(saved == 0 ? "Save" : "Saved \(saved)×") { saved += 1 }.padding(h: 14, v: 7).background("#4c8bf5").foreground("#ffffff").cornerRadius(10).id("panel.save")
                        }.padding(16).frame(width: 260).background("#ffffff").cornerRadius(16)
                    }.position([-0.4, 2.2, 0]).rotation([0, 16, 0]).id("panel")
                }.frame(height: 320).fillWidth()
                VStack(spacing: 6, alignment: .leading) {
                    TextField("Native field over the scene", text: $name).frame(width: 220).id("g3d.field")
                    if name != "" { Text("Typed: \(name)").font(.caption).color("#ffffff") }
                }.padding(12)
            }.cornerRadius(12).clip().id("scene3d.native")
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let storage = LoomGalleryPage(id: "storage", title: "Storage", summary: "import store: a counter and notes kept in the document's own namespace, followed with store.watch", source: #"""
title "Storage"
import store

state counter = 0 from store.watch("count", 0)
state notes = [] from store.watch("notes", [])
state usage = ["bytes": 0, "keys": 0, "maxBytes": 0, "maxKeys": 0]
state draft = ""
state error = ""

func nextId(list) = count(list) == 0 ? 1 : list[count(list) - 1].id + 1

on add() {
    let current = store.get("notes") ?? []
    if trim(draft) != "" { store.set("notes", current + [["id": nextId(current), "text": trim(draft)]]) }
    draft = ""
}
on storeError(reason, key) { error = "refused: \(reason)" }

ScrollView {
    VStack(spacing: 18, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Storage").font(.largeTitle)
            Text("Values live in the account database under a namespace the host picks; reopen the page and they are still here").color(.secondary)
        }
        VStack(spacing: 10, alignment: .leading) {
            Text("Counter").font(.headline)
            HStack(spacing: 10) {
                Button("−") { store.set("count", counter - 1) }.id("store.minus")
                Text("\(counter)").font(.title).monospaced("digits").frame(width: 60).textAlign(.center).id("store.count")
                Button("+") { store.set("count", counter + 1) }.id("store.plus")
                Spacer()
                Button("Reset") { store.remove("count") }.id("store.reset")
            }
        }.padding(14).background(.card).cornerRadius(14).fillWidth()
        VStack(spacing: 10, alignment: .leading) {
            Text("Notes").font(.headline)
            for n, i in notes key n.id {
                HStack(spacing: 10) {
                    Text(n.text)
                    Spacer()
                    Text("✕").color(.secondary).onTap { store.set("notes", filter(notes, x => x.id != n.id)) }.id("store.remove.\(n.id)")
                }.transition(.fade)
            }
            HStack(spacing: 8) {
                TextField("New note", text: $draft).id("store.field")
                Button("Add") { let current = store.get("notes") ?? []
                    if trim(draft) != "" { store.set("notes", current + [["id": nextId(current), "text": trim(draft)]]) }
                    draft = "" }.id("store.add")
            }
            HStack(spacing: 8) {
                Button("Usage") { usage = store.usage() }.id("store.usage")
                Text("\(usage.bytes) of \(usage.maxBytes) bytes, \(usage.keys) keys").font(.caption).color(.secondary)
                Spacer()
                Button("Clear all") { store.clear() }.id("store.clear")
            }
            Text(error).font(.caption).color(.red)
        }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }.padding(20)
}
"""#)

    static let state = LoomGalleryPage(id: "state", title: "State and logic", summary: "State, bindings, functions, lambdas, events, l10n, theming and accessibility", source: #"""
title "State and logic"
state count = 0
state name = "Loom"
state todos = [["id": 1, "title": "Write the screen", "done": true], ["id": 2, "title": "Compile it", "done": false], ["id": 3, "title": "Ship it", "done": false]]
state next = 4
state draft = ""
state files = 3
state events = 0

func remaining(list) = count(filter(list, t => !t.done))
func label(n) = n == 0 ? "All done" : plural(n, "# task left", "# tasks left")

on reset() { count = 0; todos = map(todos, t => ["id": t.id, "title": t.title, "done": false]) }

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

component Swatch(token) {
    VStack(spacing: 4) {
        Rect().fill(token).frame(width: 44, height: 30).cornerRadius(8).border(.separator, 1)
        Text(token).font(size: 10).color(.secondary)
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("State and logic").font(.largeTitle)
            Text("State slots, bindings, functions, lambdas, actions, events, l10n, theming and accessibility").color(.secondary)
        }

        Demo(title: "State and bindings", note: "state slots are the screen's contract; $slot binds a control two-way; edit them live in the State tab below") {
            HStack(spacing: 10) {
                Button("−") { count -= 1 }.id("minus")
                Text("\(count)").font(.title).monospaced("digits").frame(width: 60).textAlign(.center)
                Button("+") { withAnimation(0.3) { count += 1 } }.id("plus")
                Spacer()
                Slider(value: $count, min: -10, max: 10, step: 1).frame(width: 160).id("count.slider")
            }
            TextField("Name", text: $name).id("binding.name")
            Text("Hello, \(name == "" ? "stranger" : name)!").color(.secondary)
        }

        Demo(title: "Functions, lambdas and actions", note: "func and x => expr keep logic in the file; actions append, remove and update lists") {
            for t, i in todos key t.id {
                HStack(spacing: 10) {
                    Checkbox(selected: t.done).onTap { todos[i].done = !t.done }
                    Text(t.title).strikethrough(t.done).color(t.done ? .secondary : .text)
                    Spacer()
                    Text("✕").color(.secondary).onTap { withAnimation(0.25) { todos.remove(at: i) } }
                }.transition(.fade)
            }
            HStack(spacing: 8) {
                TextField("New task", text: $draft).onTap { if trim(draft) != "" { withAnimation(0.25) { todos.append(["id": next, "title": trim(draft), "done": false]) }; next += 1; draft = "" } }.id("todo.field")
                Button("Add") { if trim(draft) != "" { withAnimation(0.25) { todos.append(["id": next, "title": trim(draft), "done": false]) }; next += 1; draft = "" } }
            }
            Text(label(remaining(todos))).font(.caption).color(.secondary)
        }

        Demo(title: "Events", note: "emit(\"name\", args…) hands an event to the host; the editor lists them in the Events tab") {
            HStack(spacing: 8) {
                Button("emit(\"open\", 42)") { events += 1; emit("open", 42) }.id("emit.open")
                Button("emit(\"share\", name)") { events += 1; emit("share", name, count) }.id("emit.share")
                Text("\(events) sent").font(.caption).color(.secondary)
            }
        }

        Demo(title: "Localisation", note: "l10n(key, args…) reads the host's strings and shows an unknown key as is; plural picks the form") {
            Text(l10n("LoomDemo.Tools.Localized")).id("l10n.welcome")
            Text(l10n("LoomDemo.Unknown")).id("l10n.unknown")
            HStack(spacing: 10) {
                Text(plural(files, "# file", "# files")).id("plural")
                Button("+") { files += 1 }
                Button("−") { if files > 0 { files -= 1 } }
            }
        }

        Demo(title: "Theming", note: "Colour tokens follow the theme: switch Day and Night in the preview bar; light:dark: pairs pick per theme") {
            Wrap(spacing: 10) {
                for t in ["accent", "text", "secondary", "card", "surface", "background", "separator", "red", "green", "orange"] key t { Swatch(token: t) }
            }
            Text("This text is dark brown by day and amber at night").color(light: "#5a3e1b", dark: "#ffd166").id("theme.pair")
            Rect().frame(height: 8).fillWidth().cornerRadius(4).gradient(colors: [color(.accent, opacity: 0.2), "accent"], angle: 0)
        }

        Demo(title: "Accessibility", note: "accessibility(label, role:, value:, help:) and accessibilityAction; VoiceOver reads tappable views as one element") {
            HStack(spacing: 10) {
                Image("star.fill").frame(width: 20, height: 20).color(.orange)
                Text("Favourite").font(.headline)
                Spacer()
                Text("\(count)").color(.secondary)
            }.padding(10).background(.surface).cornerRadius(10).onTap { count += 1 }
                .accessibility("Favourite", role: "button", value: "\(count) stars", help: "Adds a star")
                .accessibilityAction("Reset") { count = 0 }.id("a11y")
            Text("Tab focuses it; VoiceOver reads \"Favourite, \(count) stars, button\"").font(.caption).color(.secondary)
        }
    }.padding(20)
}.background(.surface)
"""#)

    static let asyncAwait = LoomGalleryPage(id: "async", title: "Async & Await", summary: "await ui.confirm, simulated async fetch with Spinner, try/catch timeouts, exclusive actions and sequential loops", source: #"""
title "Async & Await"
import ui
import time

state confirmStatus = "Tap to ask for confirmation"
state loading = false
state fetchStatus = "Idle"
state fetchedCount = 0
state pipeline = "Ready"
state pipelineRunning = false

async func simulateFetch(delayMs) {
    await time.sleep(delayMs)
    return "Profile #\(fetchedCount + 1) loaded"
}

component Demo(title, note) {
    VStack(spacing: 6, alignment: .leading) {
        Text(title).font(.headline)
        Text(note).font(.caption).color(.secondary)
        VStack(spacing: 10, alignment: .leading) { content }.padding(14).background(.card).cornerRadius(14).fillWidth()
    }
}

ScrollView {
    VStack(spacing: 22, alignment: .leading) {
        VStack(spacing: 4, alignment: .leading) {
            Text("Async & Await").font(.largeTitle)
            Text("Suspend actions across dialogs, timers and async library calls without splitting control flow").color(.secondary)
        }

        Demo(title: "Confirmation with await ui.confirm", note: "exclusive: true ignores repeated taps while the confirmation dialog is open") {
            HStack(spacing: 10) {
                Button("Delete Draft", exclusive: true) {
                    confirmStatus = "Waiting for confirmation…"
                    let ok = await ui.confirm("Delete Draft?", "This removes the unsaved draft permanently.", "Delete", true)
                    confirmStatus = ok ? "Draft deleted" : "Cancelled"
                }.id("async.confirm")
                Text(confirmStatus).font(.caption).color(.secondary).id("async.confirmStatus")
            }
        }

        Demo(title: "Simulated Async Fetch with Spinner", note: "Shows a Spinner while awaiting, and catches timeouts with try / catch") {
            HStack(spacing: 10) {
                Button("Fetch Profile", exclusive: true) {
                    loading = true
                    fetchStatus = "Fetching…"
                    try {
                        let result = await simulateFetch(500)
                        fetchedCount += 1
                        fetchStatus = result
                    } catch err {
                        fetchStatus = "Failed: \(err)"
                    }
                    loading = false
                }.disabled(loading).id("async.fetch")
                Button("Timeout Demo", exclusive: true) {
                    loading = true
                    fetchStatus = "Waiting (0.2s timeout)…"
                    try {
                        let _ = await(timeout: 0.2) time.sleep(2000)
                        fetchStatus = "Unexpectedly finished"
                    } catch err {
                        fetchStatus = "Caught error: \(err)"
                    }
                    loading = false
                }.disabled(loading).id("async.timeout")
                if loading {
                    Spinner().frame(width: 16, height: 16).id("async.spinner")
                }
            }
            Text(fetchStatus).font(.caption).color(.secondary).id("async.fetchStatus")
        }

        Demo(title: "Sequential Awaits in a For Loop", note: "for loops inside actions snapshot the list and await each iteration in order") {
            HStack(spacing: 10) {
                Button("Run Pipeline", exclusive: true) {
                    pipelineRunning = true
                    for step, i in ["Connect", "Verify", "Sync"] {
                        pipeline = "Step \(i + 1)/3: \(step)…"
                        await time.sleep(300)
                    }
                    pipeline = "Pipeline complete"
                    pipelineRunning = false
                }.disabled(pipelineRunning).id("async.pipeline")
                if pipelineRunning {
                    Spinner().frame(width: 16, height: 16)
                }
                Text(pipeline).font(.caption).color(.secondary).id("async.pipelineStatus")
            }
        }
    }.padding(20)
}.background(.surface)
"""#)
}
