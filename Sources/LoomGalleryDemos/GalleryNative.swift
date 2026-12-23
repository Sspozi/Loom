import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let native2dControls = LoomGalleryPage(id: "native2d-controls", title: "Native controls drive 2D", summary: "Sliders, switches, a text field and buttons change gravity, wind, colour, a motor and the clock live; drag bodies", source: #"""
title "Native + 2D: live controls"
// Native controls write state; state drives p2d actions (gravity, shake, motor) and the bodies' own looks
import p2d

state grav = 1400.0
state wind = 0.0
state hue = 200.0
state paused = false
state chips = true
state label = "Loom"
state words = ["Loom", "native", "2D"]
state motor = 90.0
state hits = 0

on collide(a, b, speed) { if speed > 250 { hits += 1 } }

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Native controls drive a 2D world").font(.title)
        Text("Drag the sliders and flip the switches: gravity, wind, colour, the motor and the clock change live · type a word and press Add to drop it in as a body · drag any body").font(.caption).color(.secondary)
    }
    HStack(spacing: 16, alignment: .top) {
        VStack(spacing: 10, alignment: .leading) {
            Text("Gravity \(round(grav))").font(.caption).monospaced("digits")
            Slider(value: $grav, min: -1500, max: 3000).frame(width: 200).onChange { p2d.gravity(wind, newValue) }.id("n2d.gravity")
            Text("Wind \(round(wind))").font(.caption).monospaced("digits")
            Slider(value: $wind, min: -1500, max: 1500).frame(width: 200).onChange { p2d.gravity(newValue, grav) }.id("n2d.wind")
            Text("Hue \(round(hue))°").font(.caption).monospaced("digits")
            Slider(value: $hue, min: 0, max: 360).frame(width: 200).id("n2d.hue")
            Text("Paddle motor \(round(motor))°/s").font(.caption).monospaced("digits")
            Slider(value: $motor, min: -360, max: 360).frame(width: 200).onChange { p2d.motor("paddle", newValue) }.id("n2d.motor")
            HStack { Text("Paused"); Spacer(); Toggle(isOn: $paused).id("n2d.paused") }.frame(width: 200)
            HStack { Text("Round chips"); Spacer(); Toggle(isOn: $chips).id("n2d.round") }.frame(width: 200)
            HStack(spacing: 6) {
                TextField("A word", text: $label).frame(width: 120).id("n2d.field")
                Button("Add") { if trim(label) != "" { words = words + [trim(label)] } }.id("n2d.add")
            }
            HStack(spacing: 6) {
                Button("Shake") { p2d.shake(900) }.id("n2d.shake")
                Button("Reset") { grav = 1400.0; wind = 0.0; motor = 90.0; p2d.gravity(0, 1400); p2d.reset() }.id("n2d.reset")
            }
            Text("\(hits) hard hits").font(.caption).color(.secondary).monospaced("digits")
        }
        Physics(gravity: [0, 1400], paused: paused) {
            for i in range(10) key i {
                Rect().fill(hsl((hue + i * 18) % 360, 70, 58)).frame(width: 34, height: 34).cornerRadius(chips ? 17 : 6).offset(x: 20 + (i * 37) % 300, y: 10 + floor(i / 8) * 40).body(.dynamic, shape: chips ? .circle : .rounded, restitution: 0.45, drag: true).id("chip\(i)_\(chips)")
            }
            for w, i in words key i {
                Text(w).font(.headline).color("#ffffff").padding(h: 12, v: 7).background(hsl((hue + 180) % 360, 55, 45)).cornerRadius(10).offset(x: 40 + (i * 71) % 240, y: 60).body(.dynamic, restitution: 0.2, drag: true).id("word\(i)")
            }
            Rect().fill(.secondary, opacity: 0.5).frame(width: 120, height: 12).cornerRadius(6).offset(x: 130, y: 250).body(.dynamic).joint(to: "hub", kind: .revolute, motor: 90, torque: 6000).id("paddle")
            Circle().fill(.secondary).frame(width: 10, height: 10).offset(x: 185, y: 251).body(.static).id("hub")
        }.frame(width: 380, height: 400).background(.surface).cornerRadius(14).clip().id("n2d.physics")
    }
}.padding(20)
"""#)

    static let native2dWalls = LoomGalleryPage(id: "native2d-walls", title: "Native frames as walls", summary: "Balls bounce off a real text field, switch and button; a slider moves the field and its body follows. Click to drop", source: #"""
title "Native + 2D: native frames as walls"
// Native views are ordinary elements, so .body(.static) turns their frames into walls; static bodies follow layout moves
import p2d

state balls = []
state n = 0
state shift = 0.4
state name = ""
state alerts = true
state saved = 0
state bounces = 0

on collide(a, b, speed) {
    if speed > 200 && (a == "wall.field" || b == "wall.field" || a == "wall.switch" || b == "wall.switch" || a == "wall.button" || b == "wall.button") { bounces += 1 }
}

on tap(x, y) { n += 1; let all = balls + [["id": "ball\(n)", "x": x - 9, "y": y - 9]]; balls = slice(all, max(0, count(all) - 60), count(all)) }

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Native frames as walls").font(.title)
        Text("Click empty space to drop a ball, or Rain for twenty · balls bounce off a real text field, switch and button · the slider moves the field and its body follows · drag balls").font(.caption).color(.secondary)
    }
    HStack(spacing: 10) {
        Button("Rain") { let more = map(range(20), i => ["id": "ball\(n + i + 1)", "x": 20 + ((n + i) * 47) % 360, "y": 4 + (i % 3) * 22]); n += 20; let all = balls + more; balls = slice(all, max(0, count(all) - 60), count(all)) }.id("walls.rain")
        Button("Clear") { balls = [] }.id("walls.clear")
        Text("Field position").font(.caption)
        Slider(value: $shift).frame(width: 160).id("walls.shift")
        Spacer()
        Text("\(bounces) bounces off native views · \(count(balls)) balls").font(.caption).color(.secondary).monospaced("digits")
    }
    Physics(gravity: [0, 1300]) {
        TextField("A real NSTextField", text: $name).frame(width: 180).offset(x: 20 + shift * 180, y: 120).body(.static, restitution: 0.4).id("wall.field")
        HStack { Text("Native switch"); Spacer(); Toggle(isOn: $alerts) }.padding(h: 10, v: 6).frame(width: 190).background(.card).cornerRadius(10).offset(x: 30, y: 230).body(.static, restitution: 0.4).id("wall.switch")
        Button(saved == 0 ? "A native button" : "Pressed \(saved)×") { saved += 1 }.padding(h: 14, v: 8).background(.accent).foreground("#ffffff").cornerRadius(10).offset(x: 230, y: 300).body(.static, restitution: 0.6).id("wall.button")
        for b in balls key b.id {
            Circle().fill(hsl((b.x * 3) % 360, 70, 55)).frame(width: 18, height: 18).offset(x: b.x, y: b.y).body(.dynamic, restitution: 0.55, drag: true).aboveNatives(true).id(b.id)
        }
    }.frame(width: 420, height: 400).background(.surface).cornerRadius(14).clip().id("walls.physics")
}.padding(20)
"""#)

    static let native3dViewer = LoomGalleryPage(id: "native3d-viewer", title: "3D object viewer", summary: "A native form next to a 3D viewer: shape, PBR material, orbit and zoom camera, lights and shadows", source: #"""
title "Native + 3D: object viewer"
// The scene reads every value from state, so native controls change the camera, material and lights with no glue code
import g3d

voxels lantern(palette: ["k": "#3b2f2f", "y": "#ffcf5a", "o": "#ff9f43", "r": "#c4452c"], size: [5, 7, 5], data: """
..... ..... ..k.. ..... .....
..... .kkk. .kkk. .kkk. .....
.kkk. kyyyk kyoyk kyyyk .kkk.
.kyk. yyoyy yorry yyoyy .kyk.
.kkk. kyyyk kyoyk kyyyk .kkk.
..... .kkk. .kkk. .kkk. .....
..... ..... ..k.. ..... .....
""", scale: 0.3)

state shape = 0
state hue = 210.0
state rough = 0.35
state metal = 0.5
state orbit = 30.0
state height = 2.5
state zoom = 6.0
state spin = true
state shadows = true
state warm = true
state name = "Specimen"
state picked = ""

on tap3d(id, x, y, z) { picked = id == "" ? "floor at \(fixed(x, 1)), \(fixed(z, 1))" : id }

component Field(title, value) {
    HStack { Text(title).font(.caption); Spacer(); Text(value).font(.caption).color(.secondary).monospaced("digits") }.frame(width: 250)
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("3D object viewer with a native form").font(.title)
        Text("Pick a shape, tune the PBR material, orbit and zoom the camera with sliders, flip lights and shadows · click the object to pick it").font(.caption).color(.secondary)
    }
    HStack(spacing: 16, alignment: .top) {
        VStack(spacing: 6, alignment: .leading) {
            Segments(titles: ["Box", "Sphere", "Can", "Voxel"], selected: shape, compact: true).frame(width: 250, height: 28).onChange { shape = newValue }.id("viewer.shape")
            TextField("Name", text: $name).frame(width: 250).id("viewer.name")
            Field(title: "Hue", value: "\(round(hue))°")
            Slider(value: $hue, min: 0, max: 360).frame(width: 250).id("viewer.hue")
            Field(title: "Roughness", value: fixed(rough, 2))
            Slider(value: $rough).frame(width: 250).id("viewer.rough")
            Field(title: "Metalness", value: fixed(metal, 2))
            Slider(value: $metal).frame(width: 250).id("viewer.metal")
            Field(title: "Orbit", value: "\(round(orbit))°")
            Slider(value: $orbit, min: -180, max: 180).frame(width: 250).id("viewer.orbit")
            Field(title: "Distance", value: fixed(zoom, 1))
            Slider(value: $zoom, min: 3, max: 12).frame(width: 250).id("viewer.zoom")
            HStack { Text("Turntable"); Spacer(); Toggle(isOn: $spin).id("viewer.spin") }.frame(width: 250)
            HStack { Text("Shadows"); Spacer(); Toggle(isOn: $shadows).id("viewer.shadows") }.frame(width: 250)
            HStack { Text("Warm key light"); Spacer(); Toggle(isOn: $warm).id("viewer.warm") }.frame(width: 250)
            Text(picked == "" ? " " : "Picked: \(picked)").font(.caption).color(.secondary)
        }
        ZStack(alignment: .bottomLeading) {
            Scene3D(camera: .perspective(fov: 40, position: [sin(orbit * 0.01745) * zoom, height, cos(orbit * 0.01745) * zoom], target: [0, 0.9, 0]), background: "#20242e", shadows: shadows) {
                Light(.ambient, intensity: 0.4)
                Light(.directional, color: warm ? "#ffe4c2" : "#d6e6ff", intensity: 1, direction: [-0.5, -1, -0.35])
                Light(.point, color: hsl((hue + 180) % 360, 80, 60), intensity: 1.2, range: 5).position([2, 2.5, 1.5])
                Mesh(.cylinder).size([5, 0.12, 5]).position([0, -0.06, 0]).material(.pbr("#3a4150", roughness: 0.9))
                Group {
                    if shape == 0 { Mesh(.box).size(1.4).position([0, 0.7, 0]).material(.pbr(hsl(hue, 65, 55), roughness: rough, metalness: metal)) }
                    if shape == 1 { Mesh(.sphere).size(1.6).position([0, 0.8, 0]).material(.pbr(hsl(hue, 65, 55), roughness: rough, metalness: metal)) }
                    if shape == 2 { Mesh(.cylinder).size([1.2, 1.8, 1.2]).position([0, 0.9, 0]).material(.pbr(hsl(hue, 65, 55), roughness: rough, metalness: metal)) }
                    if shape == 3 { Voxels("lantern") }
                }.spin(spin ? [0, 35, 0] : [0, 0, 0]).id(name == "" ? "object" : name)
            }.frame(width: 400, height: 430).cornerRadius(14).clip().id("viewer.scene")
            Text(name).font(.headline).color("#ffffff").padding(h: 12, v: 6).backdrop(blur: 16, saturation: 1.6).cornerRadius(10).padding(12)
        }
    }
}.padding(20)
"""#)

    static let native3dGlass = LoomGalleryPage(id: "native3d-glass", title: "Glass over live 3D", summary: "Liquid glass cards, a backdrop-blurred HUD and native controls over a moving Metal scene", source: #"""
title "Native + 3D: glass over a live scene"
// Core Animation views sit over the Metal layer, so glass() and backdrop() blur the live 3D frames underneath
import g3d

state speed = 1.0
state blur = 24.0
state hud = true
state night = false
state laps = 0

func ring(i) = [cos(i * 0.5236) * 3.2, 0.6 + (i % 3) * 0.5, sin(i * 0.5236) * 3.2]

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Glass and blur over live 3D").font(.title)
        Text("The scene keeps moving under glass cards, a backdrop-blurred HUD and native controls · drag the sliders, flip the switches").font(.caption).color(.secondary)
    }
    ZStack(alignment: .topLeading) {
        Scene3D(camera: .perspective(fov: 50, position: [0, 4.2, 8], target: [0, 1, 0]), background: night ? "#0a0d16" : "#8fb8e8", fog: [10, 26], fogColor: night ? "#0a0d16" : "#8fb8e8") {
            Light(.ambient, intensity: night ? 0.25 : 0.55)
            Light(.directional, intensity: night ? 0.3 : 0.9, direction: [-0.4, -1, -0.5])
            Light(.point, color: "#ff6bd6", intensity: night ? 2 : 0.6, range: 6).position([0, 2, 0])
            Mesh(.plane).size([40, 1, 40]).color(night ? "#1b2233" : "#cfe3c8")
            for i in range(6) key i {
                Mesh(.box).size(0.7).position(ring(i * 2)).material(.pbr(hsl(i * 60, 70, 58), roughness: 0.3, metalness: 0.3)).spin([0, 60 * speed, 40 * speed])
                Mesh(.sphere).size(0.7).position(ring(i * 2 + 1)).material(.pbr(hsl(i * 60 + 30, 70, 58), roughness: 0.3, metalness: 0.3))
            }
            Group {
                Mesh(.cylinder).size([0.5, 3, 0.5]).position([0, 1.5, 0]).material(.pbr("#e8edf5", roughness: 0.2, metalness: 0.9))
                Mesh(.box).size([4.5, 0.12, 0.3]).position([0, 2.6, 0]).material(.pbr("#ffd36e", roughness: 0.3, metalness: 0.6))
            }.spin([0, 45 * speed, 0])
        }.frame(height: 440).fillWidth()
        VStack(spacing: 10, alignment: .leading) {
            HStack(spacing: 10) {
                VStack(spacing: 2, alignment: .leading) {
                    Text("Liquid glass").font(.headline)
                    Text("glass(radius:) over Metal").font(.caption).color(.secondary)
                }.padding(h: 14, v: 10).glass(radius: 16, interactive: true).id("glass.card")
                HStack(spacing: 8) {
                    Text("Night")
                    Toggle(isOn: $night).id("glass.night")
                }.padding(h: 12, v: 8).glass(radius: 16)
            }
            if hud {
                VStack(spacing: 8, alignment: .leading) {
                    Text("Backdrop HUD").font(.headline).color("#ffffff")
                    Text("Spin speed \(fixed(speed, 1))×").font(.caption).color("#ffffff")
                    Slider(value: $speed, min: 0, max: 4).frame(width: 200).id("glass.speed")
                    Text("Blur radius \(round(blur))").font(.caption).color("#ffffff")
                    Slider(value: $blur, min: 0, max: 60).frame(width: 200).id("glass.blur")
                }.padding(14).backdrop(blur: blur, saturation: 1.8).background("#000000", opacity: 0.18).cornerRadius(16).transition(.fade).id("glass.hud")
            }
        }.padding(14)
        HStack(spacing: 8) {
            Text("HUD")
            Toggle(isOn: $hud).id("glass.hudToggle")
        }.padding(h: 12, v: 8).glass(radius: 16).offset(x: 14, y: 380)
    }.cornerRadius(14).clip().fillWidth().id("glass.stage")
}.padding(20)
"""#)

    static let native3dPanels = LoomGalleryPage(id: "native3d-panels", title: "Text and emoji on 3D panels", summary: "Panel3D layers and texture panels with live native text and tappable emoji; type in the field", source: #"""
title "Native + 3D: text and emoji on panels"
// Panel3D(.layers) keeps real text layers (sharp, selectable, tappable); Panel3D(.texture) draws them into a lit, depth-tested quad
import g3d

state message = "Hello from 3D 👋"
state emoji = ["🪐", "🌋", "🧊", "🍄", "🛰️", "🐙"]
state taps = 0
state turn = true
state textured = true

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Native text and emoji on 3D panels").font(.title)
        Text("Type in the native field: the text updates on both panels · tap an emoji on the front panel · the right panel is a texture, lit and shadowed like a mesh").font(.caption).color(.secondary)
    }
    HStack(spacing: 10) {
        TextField("Message", text: $message).frame(width: 260).id("panels.field")
        Text("Turn")
        Toggle(isOn: $turn).id("panels.turn")
        Text("Texture panel")
        Toggle(isOn: $textured).id("panels.textured")
        Spacer()
        Text("\(taps) emoji taps").font(.caption).color(.secondary).monospaced("digits")
    }
    Scene3D(camera: .perspective(fov: 48, position: [0, 2.4, 7], target: [0, 1.6, 0]), background: "#151a26") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, intensity: 0.9, direction: [-0.3, -1, -0.6])
        Mesh(.plane).size([30, 1, 30]).color("#283044")
        Mesh(.sphere).size(0.8).position([0, 0.4, 1.2]).material(.pbr("#ff9f43", roughness: 0.3)).move([0.8, 0, 0], wrap: [-3, 3])
        Panel3D(width: 3.2) {
            VStack(spacing: 10) {
                Text(message).font(size: 20, weight: .bold)
                HStack(spacing: 6) {
                    for e, i in emoji key i {
                        Text(e).font(size: 26).padding(4).background("#ffffff14").cornerRadius(8).onTap { taps += 1 }.id("emoji\(i)")
                    }
                }
                Text("Real layers: crisp at any angle").font(.caption).color(.secondary)
            }.padding(16).frame(width: 300).background(.card).cornerRadius(18)
        }.position([-1.6, 1.9, 0]).rotation([0, turn ? 18 : 0, 0]).animation(0.4).id("panel.layers")
        if textured {
            Panel3D(.texture, width: 2.6) {
                VStack(spacing: 8) {
                    Text("🧭").font(size: 44)
                    Text(message).font(size: 18, weight: .semibold).color("#ffffff")
                    Text("Texture mode: lit and depth-tested").font(.caption).color("#ffffffaa")
                }.padding(14).frame(width: 240).background("#3a5bd9").cornerRadius(18)
            }.position([1.9, 1.7, -0.4]).spin(turn ? [0, 25, 0] : [0, 0, 0]).id("panel.texture")
        }
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("panels.scene")
}.padding(20)
"""#)
}
