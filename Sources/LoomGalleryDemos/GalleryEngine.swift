import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let p2dJoints = LoomGalleryPage(id: "p2d-joints", title: "Joints and motors", summary: "Revolute motor, rope chain, revolute bridge, prismatic lift, weld, a rover on wheel joints. Click first; ← → spin, Space kicks, slider lifts", source: #"""
title "Loom2D: joints and motors"
// .joint(kind:) ties bodies together: a motorised revolute rotor, rope links, a prismatic lift, revolute bridge planks, a weld and a rover on two wheel joints
import p2d

state drive = 0
state lift = 60.0
state hits = 0

on key(code, down) {
    if code == "left" || code == "a" { drive = down ? -1 : (drive < 0 ? 0 : drive); p2d.motor("rotor", drive * 360) }
    if code == "right" || code == "d" { drive = down ? 1 : (drive > 0 ? 0 : drive); p2d.motor("rotor", drive * 360) }
    if down && code == "space" { p2d.push("bob", 600, -200) }
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Joints and motors").font(.title)
        Text("Click the scene first · ← → spin the rotor (a revolute joint with a motor) to bat the balls · Space kicks the rope pendulum · the slider runs the prismatic lift motor · the rover drives on sprung wheel joints · drag anything").font(.caption).color(.secondary)
    }
    Wrap(10) {
        Button("↺ Spin") { p2d.motor("rotor", -360) }.id("joints.back")
        Button("Stop") { p2d.motor("rotor", 0) }.id("joints.stop")
        Button("Spin ↻") { p2d.motor("rotor", 360) }.id("joints.fwd")
        Text("Lift \(round(lift)) pt/s").font(.caption).monospaced("digits")
        Slider(value: $lift, min: -120, max: 120).frame(width: 160).onChange { p2d.motor("lift", newValue) }.id("joints.lift")
        Button("◀ Rover") { p2d.motor("rover", -540) }.id("joints.roverBack")
        Button("Rover ▶") { p2d.motor("rover", 540) }.id("joints.roverFwd")
        Button("Reset") { lift = 60.0; p2d.reset() }.id("joints.reset")
    }
    Physics(gravity: [0, 1200]) {
        Rect().fill("#55607a").frame(width: 600, height: 16).offset(x: 0, y: 404).body(.static, friction: 0.9)
        Rect().fill("#e5484d").frame(width: 170, height: 14).cornerRadius(7).offset(x: 40, y: 262).body(.dynamic, density: 2).joint(to: "hub", kind: .revolute, motor: 0, torque: 20000).id("rotor")
        Circle().fill("#55607a").frame(width: 12, height: 12).offset(x: 119, y: 263).body(.static).id("hub")
        for i in range(4) key i {
            Circle().fill(hsl(i * 70 + 20, 70, 55)).frame(width: 22, height: 22).offset(x: 30 + i * 40, y: 370).body(.dynamic, restitution: 0.5, drag: true).id("ball\(i)")
        }
        Rect().fill("#8d6e63").frame(width: 120, height: 12).cornerRadius(3).offset(x: 180, y: 370).rotation(-14).body(.static).id("ramp")
        Circle().fill("#ffd166").frame(width: 34, height: 34).offset(x: 300, y: 170).body(.dynamic, density: 4).joint(to: "pin", kind: .rope, max: 150, links: 10, width: 3, color: "#9aa3b5").id("bob")
        Circle().fill("#9aa3b5").frame(width: 10, height: 10).offset(x: 312, y: 20).body(.static).id("pin")
        for i in range(7) key i {
            Rect().fill(hsl(30 + i * 6, 45, 48)).frame(width: 30, height: 10).cornerRadius(3).offset(x: 352 + i * 32, y: 250).body(.dynamic, density: 0.6).joint(to: i == 0 ? "postL" : "plank\(i - 1)", kind: .revolute, at: [-16, 0], anchor: i == 0 ? [0, -75] : [16, 0]).id("plank\(i)")
        }
        Rect().fill("#55607a").frame(width: 10, height: 160).offset(x: 342, y: 250).body(.static).id("postL")
        Rect().fill("#55607a").frame(width: 10, height: 160).offset(x: 580, y: 250).body(.static).joint(to: "plank6", kind: .revolute, at: [0, -75], anchor: [16, 0]).id("postR")
        ZStack { Text("ROVER").font(size: 9, weight: .bold).color("#ffffff") }.frame(width: 90, height: 18).background("#f5a524").cornerRadius(5).offset(x: 420, y: 352).body(.dynamic, density: 2).joint(to: "wheelL", kind: .wheel, hertz: 5, motor: 0).joint(to: "wheelR", kind: .wheel, hertz: 5, motor: 0).id("rover")
        Circle().fill("#3a3f4b").frame(width: 28, height: 28).offset(x: 418, y: 368).body(.dynamic, friction: 1).id("wheelL")
        Circle().fill("#3a3f4b").frame(width: 28, height: 28).offset(x: 474, y: 368).body(.dynamic, friction: 1).id("wheelR")
        ZStack { Text("LIFT").font(size: 10, weight: .bold).color("#ffffff") }.frame(width: 70, height: 16).background("#4c8bf5").cornerRadius(4).offset(x: 470, y: 120).body(.dynamic, density: 2).joint(kind: .prismatic, axis: [0, 1], lower: -90, upper: 100, motor: 60).id("lift")
        Rect().fill("#34c759").frame(width: 24, height: 24).cornerRadius(5).offset(x: 493, y: 80).body(.dynamic, drag: true).id("crate")
        ZStack { Text("weld").font(size: 10).color("#ffffff") }.frame(width: 60, height: 20).background("#a259ff").cornerRadius(5).offset(x: 200, y: 60).body(.dynamic, drag: true).id("weldA")
        Circle().fill("#a259ff").frame(width: 28, height: 28).offset(x: 246, y: 56).body(.dynamic, drag: true).joint(to: "weldA", kind: .weld, hertz: 3).id("weldB")
    }.frame(width: 600, height: 420).background(.surface).cornerRadius(14).clip().id("joints.physics")
}.padding(20)
"""#)

    static let p2dPicking = LoomGalleryPage(id: "p2d-picking", title: "Picking and hit tests", summary: "p2d.pointQuery on click, p2d.raycast laser and p2d.shapeCast ball on drag with hit point and normal, hover on rotated bodies", source: #"""
title "Loom2D: picking and hit tests"
// p2d.pointQuery finds the body under a point, p2d.raycast the first body along a segment
import p2d

state picked = ""
state px = 300
state py = 120
state hit = nil
state probe = nil

func laserEnd(h, x, y) = h == nil ? [x, y] : [h.x, h.y]

on tap(x, y) { picked = p2d.pointQuery(x, y) ?? "" }
on drag(id, x, y) {
    px = x
    py = y
    let dx = x - 24
    let dy = y - 200
    let l = max(1, sqrt(dx * dx + dy * dy))
    hit = p2d.raycast(24, 200, 24 + dx / l * 900, 200 + dy / l * 900)
    probe = p2d.shapeCast(16, 24, 200, 24 + dx / l * 900, 200 + dy / l * 900)
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Picking and hit tests").font(.title)
        Text("Click a shape to pick it with p2d.pointQuery · drag anywhere to aim the laser: p2d.raycast returns the first body, the hit point and the normal · the picked body grows by its own .scale, composed with the physics transform").font(.caption).color(.secondary)
    }
    HStack(spacing: 12) {
        Text(picked == "" ? "Nothing picked" : "Picked \(picked)").font(.headline).id("pick.label")
        Text(hit == nil ? "laser: no hit" : "laser: \(hit.id == "" ? "wall" : hit.id) at \(round(hit.x)), \(round(hit.y)) normal \(fixed(hit.nx, 2)), \(fixed(hit.ny, 2))").font(.caption).color(.secondary).monospaced("digits")
        Text(probe == nil ? "ball: no hit" : "16 pt ball (p2d.shapeCast): \(probe.id == "" ? "wall" : probe.id) at \(round(probe.x)), \(round(probe.y))").font(.caption).color(.secondary).monospaced("digits")
        Spacer()
        Button("Shake") { p2d.shake(700) }.id("pick.shake")
    }
    Physics(gravity: [0, 900]) {
        for i in range(9) key i {
            let id = ["ruby", "jade", "amber", "cobalt", "pearl", "onyx", "coral", "lime", "plum"][i]
            Rect().fill(hsl(i * 40, 65, picked == id ? 45 : 60)).frame(width: 46 + (i % 3) * 14, height: 46 - (i % 3) * 8).cornerRadius(i % 2 == 0 ? 8 : 23).offset(x: 110 + (i % 5) * 96, y: 40 + floor(i / 5) * 120).rotation(i * 17).scale(picked == id ? 1.15 : 1).animation(0.2).body(.dynamic, restitution: 0.3).id(id)
        }
        Rect().fill("#55607a").frame(width: 200, height: 14).cornerRadius(7).offset(x: 200, y: 300).rotation(-8).body(.static).id("ledge")
        Circle().fill("#ff3b30").frame(width: 14, height: 14).offset(x: 17, y: 193)
        let end = laserEnd(hit, px, py)
        let lx = end[0] - 24
        let ly = end[1] - 200
        let len = sqrt(lx * lx + ly * ly)
        Rect().fill("#ff3b30", opacity: 0.8).frame(width: max(1, len), height: 2).offset(x: 24 + lx / 2 - max(1, len) / 2, y: 199 + ly / 2).rotation(atan2(ly, lx) * 57.2958)
        if hit != nil {
            Circle().fill("#ffffff").stroke("#ff3b30", width: 2).frame(width: 10, height: 10).offset(x: hit.x - 5, y: hit.y - 5)
            Rect().fill("#ff9f0a").frame(width: 24, height: 2).offset(x: hit.x + hit.nx * 12 - 12, y: hit.y + hit.ny * 12 - 1).rotation(atan2(hit.ny, hit.nx) * 57.2958)
        }
    }.frame(width: 600, height: 400).background(.surface).cornerRadius(14).clip().id("pick.physics")
}.padding(20)
"""#)

    static let p2dStress = LoomGalleryPage(id: "p2d-stress", title: "Stress: many bodies", summary: "Up to 2400 bodies with an fps readout; Drop, Shake", source: #"""
title "Loom2D: stress"
// Thousands of bodies on a multithreaded wide solver; time.frame() counts display frames for the fps readout
import p2d
import time

state target = 800
state wave = 0
state now = 0 from time.frame()
state frames = 0
state since = 0
state fps = 0
state circles = true

on change(name) {
    if name == "now" {
        frames += 1
        if now - since >= 500 { fps = round(frames * 1000 / max(1, now - since)); frames = 0; since = now }
    }
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Stress: many bodies").font(.title)
        Text("Pick a count and Drop · Shake wakes the whole pile · the readout is display frames per second while the pile moves").font(.caption).color(.secondary)
    }
    HStack(spacing: 12) {
        Text("\(target) bodies").font(.headline).monospaced("digits").frame(width: 120)
        Slider(value: $target, min: 100, max: 2400, step: 100).frame(width: 200).id("stress.count")
        Button("Drop") { wave += 1 }.id("stress.drop")
        Button("Shake") { p2d.shake(1200) }.id("stress.shake")
        HStack(spacing: 6) { Text("Circles").frame(width: 56); Toggle(isOn: $circles).id("stress.circles") }
        Spacer()
        Text("\(fps) fps").font(size: 20, weight: "bold").color(fps >= 110 ? .green : (fps >= 55 ? .orange : .red)).monospaced("digits").frame(width: 100).id("stress.fps")
    }
    Physics(gravity: [0, 1500]) {
        for i in range(target) key "\(wave)_\(i)" {
            Rect().fill(hsl((i * 7 + wave * 40) % 360, 70, 58)).frame(width: 9, height: 9).cornerRadius(circles && i % 2 == 0 ? 4.5 : 2).offset(x: 6 + (i % 60) * 9.8, y: 6 + floor(i / 60) * 9.8).body(.dynamic, shape: circles && i % 2 == 0 ? .circle : .box, restitution: 0.1)
        }
    }.frame(width: 600, height: 390).background(.surface).cornerRadius(14).clip().id("stress.physics")
}.padding(20)
"""#)

    static let g3dLighting = LoomGalleryPage(id: "g3d-lighting", title: "Lighting and shadows", summary: "Sun azimuth and elevation, shadows, orbiting point lights, ambient and fog, all live", source: #"""
title "Loom3D: lighting and shadows"
// One directional sun casts the shadow map; up to four point lights; hemisphere ambient; linear fog. Every value is live state
import g3d

state azimuth = 40.0
state elevation = 55.0
state sun = 0.9
state ambient = 0.35
state shadows = true
state points = true
state orbiting = true
state fog = 26.0

func dir(a, e) = [0 - cos(e * 0.01745) * sin(a * 0.01745), 0 - sin(e * 0.01745), 0 - cos(e * 0.01745) * cos(a * 0.01745)]

component Knob(title, value) {
    HStack { Text(title).font(.caption); Spacer(); Text(value).font(.caption).color(.secondary).monospaced("digits") }.frame(width: 200)
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Lighting and shadows").font(.title)
        Text("Move the sun with azimuth and elevation and watch the shadows swing · toggle the orbiting coloured point lights · fog and ambient are live too").font(.caption).color(.secondary)
    }
    HStack(spacing: 16, alignment: .top) {
        VStack(spacing: 6, alignment: .leading) {
            Knob(title: "Sun azimuth", value: "\(round(azimuth))°")
            Slider(value: $azimuth, min: -180, max: 180).frame(width: 200).id("light.azimuth")
            Knob(title: "Sun elevation", value: "\(round(elevation))°")
            Slider(value: $elevation, min: 8, max: 89).frame(width: 200).id("light.elevation")
            Knob(title: "Sun intensity", value: fixed(sun, 2))
            Slider(value: $sun, min: 0, max: 1.6).frame(width: 200).id("light.sun")
            Knob(title: "Ambient", value: fixed(ambient, 2))
            Slider(value: $ambient, min: 0, max: 1).frame(width: 200).id("light.ambient")
            Knob(title: "Fog end", value: "\(round(fog))")
            Slider(value: $fog, min: 8, max: 60).frame(width: 200).id("light.fog")
            HStack { Text("Shadows"); Spacer(); Toggle(isOn: $shadows).id("light.shadows") }.frame(width: 200)
            HStack { Text("Point lights"); Spacer(); Toggle(isOn: $points).id("light.points") }.frame(width: 200)
            HStack { Text("Orbit them"); Spacer(); Toggle(isOn: $orbiting).id("light.orbit") }.frame(width: 200)
        }
        Scene3D(camera: .perspective(fov: 45, position: [0, 6, 10], target: [0, 0.8, 0]), background: "#0f1420", fog: [6, fog], fogColor: "#0f1420", shadows: shadows) {
            Light(.ambient, intensity: ambient)
            Light(.directional, color: "#fff2dc", intensity: sun, direction: dir(azimuth, elevation))
            if points {
                Group {
                    Light(.point, color: "#ff4d6d", intensity: 2.2, range: 5).position([2.6, 1.2, 0])
                    Light(.point, color: "#4dd2ff", intensity: 2.2, range: 5).position([-2.6, 1.2, 0])
                    Light(.point, color: "#9dff4d", intensity: 2.2, range: 5).position([0, 1.2, 2.6])
                    Mesh(.sphere).size(0.18).position([2.6, 1.2, 0]).material(.unlit("#ff4d6d")).castShadow(false)
                    Mesh(.sphere).size(0.18).position([-2.6, 1.2, 0]).material(.unlit("#4dd2ff")).castShadow(false)
                    Mesh(.sphere).size(0.18).position([0, 1.2, 2.6]).material(.unlit("#9dff4d")).castShadow(false)
                }.spin(orbiting ? [0, 50, 0] : [0, 0, 0])
            }
            Mesh(.plane).size([30, 1, 30]).material(.lambert("#c9ccd6"))
            Mesh(.box).size([1, 2.4, 1]).position([-1.6, 1.2, -1]).material(.lambert("#e8e8ee"))
            Mesh(.sphere).size(1.3).position([0.6, 0.65, 0.4]).material(.pbr("#f2f2f7", roughness: 0.4))
            Mesh(.cylinder).size([0.8, 1.6, 0.8]).position([1.9, 0.8, -1.4]).material(.lambert("#e8e8ee"))
            for i in range(6) key i {
                Mesh(.box).size([0.3, 0.9 + i * 0.25, 0.3]).position([-3 + i * 1.2, (0.9 + i * 0.25) / 2, 2.4]).material(.lambert("#d6d8e0"))
            }
        }.frame(width: 400, height: 400).cornerRadius(14).clip().id("light.scene")
    }
}.padding(20)
"""#)

    static let g3dMaterials = LoomGalleryPage(id: "g3d-materials", title: "Materials", summary: "A PBR roughness × metalness grid, unlit vs lambert vs PBR, live hue; click a sphere", source: #"""
title "Loom3D: materials"
// .material(.unlit | .lambert | .pbr(roughness:, metalness:)): a grid sweeps roughness left to right and metalness bottom to top
import g3d

state hue = 25.0
state spin = true
state picked = "Click a sphere"

on tap3d(id, x, y, z) { if id != "" { picked = id } }

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Materials").font(.title)
        Text("PBR spheres: roughness grows to the right, metalness to the top · the front row compares unlit, lambert and PBR · drag the hue · click a sphere to read its values").font(.caption).color(.secondary)
    }
    HStack(spacing: 12) {
        Text("Hue \(round(hue))°").font(.caption).monospaced("digits")
        Slider(value: $hue, min: 0, max: 360).frame(width: 220).id("mat.hue")
        Text("Spin lights")
        Toggle(isOn: $spin).id("mat.spin")
        Spacer()
        Text(picked).font(.headline).id("mat.picked")
    }
    Scene3D(camera: .perspective(fov: 38, position: [0, 3.2, 11], target: [0, 2.1, 0]), background: "#1a1d24") {
        Light(.ambient, intensity: 0.35)
        Light(.directional, intensity: 0.9, direction: [-0.4, -0.8, -0.6])
        Group {
            Light(.point, color: "#ffffff", intensity: 1.6, range: 9).position([4, 4, 3])
            Light(.point, color: "#7fb2ff", intensity: 1.2, range: 9).position([-4, 2, 3])
        }.spin(spin ? [0, 30, 0] : [0, 0, 0])
        Mesh(.plane).size([30, 1, 30]).color("#2a2e38")
        for r in range(5) key r {
            for m in range(4) key m {
                Mesh(.sphere).size(0.85).position([-3 + r * 1.5, 1.2 + m * 1.05, -1]).material(.pbr(hsl(hue, 70, 55), roughness: 0.05 + r * 0.22, metalness: m / 3)).id("roughness \(fixed(0.05 + r * 0.22, 2)) · metalness \(fixed(m / 3, 2))")
            }
        }
        Mesh(.sphere).size(0.8).position([-1.5, 0.4, 1.2]).material(.unlit(hsl(hue, 70, 55))).id("unlit")
        Mesh(.sphere).size(0.8).position([0, 0.4, 1.2]).material(.lambert(hsl(hue, 70, 55))).id("lambert")
        Mesh(.sphere).size(0.8).position([1.5, 0.4, 1.2]).material(.pbr(hsl(hue, 70, 55), roughness: 0.25, metalness: 0.9)).id("pbr metal")
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("mat.scene")
}.padding(20)
"""#)

    static let g3dJoints = LoomGalleryPage(id: "g3d-joints", title: "Joints and motors in 3D", summary: "Hinge motor, slider lift, ball-joint chain, spring, fixed. Click first; ← → ↑ ↓, Space, R", source: #"""
title "Loom3D: joints and motors"
// .joint3d(kind:) in 3D: a motorised hinge turnstile, a slider lift, a chain of ball joints, a spring and a fixed pair
import g3d

state speed = 60.0
state lift = 0.8
state kicks = 0

on key(code, down) {
    if down && (code == "left" || code == "a") { speed = max(-240, speed - 30); g3d.motor("turnstile", speed) }
    if down && (code == "right" || code == "d") { speed = min(240, speed + 30); g3d.motor("turnstile", speed) }
    if down && (code == "up" || code == "w") { lift = 1.2; g3d.motor("lift", lift) }
    if down && (code == "down" || code == "s") { lift = -1.2; g3d.motor("lift", lift) }
    if down && code == "space" { kicks += 1; g3d.push("link5", 4, 0, -3) }
    if down && code == "r" { speed = 60.0; lift = 0.8; g3d.reset() }
}

on tap3d(id, x, y, z) { if id != "" { g3d.push(id, 0, 5, 0) } }

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Joints and motors in 3D").font(.title)
        Text("Click the scene first · ← → change the turnstile hinge motor · ↑ ↓ drive the slider lift · Space kicks the ball-joint chain · click a body to pop it up · R resets").font(.caption).color(.secondary)
    }
    Wrap(10) {
        Text("Hinge motor \(round(speed))°/s").font(.caption).monospaced("digits")
        Slider(value: $speed, min: -240, max: 240).frame(width: 180).onChange { g3d.motor("turnstile", newValue) }.id("j3d.speed")
        Button("Lift ↑") { g3d.motor("lift", 1.2) }.id("j3d.up")
        Button("Lift ↓") { g3d.motor("lift", -1.2) }.id("j3d.down")
        Button("Kick chain") { g3d.push("link5", 4, 0, -3) }.id("j3d.kick")
        Button("Reset") { speed = 60.0; lift = 0.8; g3d.reset() }.id("j3d.reset")
    }
    Scene3D(camera: .perspective(fov: 45, position: [0, 6, 11], target: [0, 1.5, 0]), background: "#e9eef6") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, intensity: 0.85, direction: [-0.4, -1, -0.5])
        Mesh(.plane).size([30, 1, 30]).color("#cdd5e2").body3d(.static, friction: 0.8)
        Mesh(.cylinder).size([0.3, 1.2, 0.3]).position([-3, 0.6, 0]).color("#6b7280").body3d(.static).id("post")
        Group {
            Mesh(.box).size([3, 0.25, 0.25]).color("#e5484d")
            Mesh(.box).size([0.25, 0.25, 3]).color("#e5484d")
        }.position([-3, 1.35, 0]).body3d(.dynamic, density: 1).joint3d(to: "post", kind: .hinge, axis: [0, 1, 0], at: [0, 0, 0], anchor: [0, 0.75, 0], motor: 60, force: 3000).id("turnstile")
        for i in range(5) key i {
            Mesh(.sphere).size(0.45).position([-3.9 + (i % 3) * 0.9, 0.25, 1.5 + floor(i / 3) * 0.9 - 2.7]).material(.pbr(hsl(i * 60, 70, 55), roughness: 0.3)).body3d(.dynamic, density: 0.5, restitution: 0.4).id("ball\(i)")
        }
        Mesh(.box).size([0.2, 4, 0.2]).position([3.4, 2, -1]).color("#6b7280").body3d(.static).id("rail")
        Mesh(.box).size([1.2, 0.2, 1.2]).position([3.4, 0.8, -0.3]).color("#4c8bf5").body3d(.dynamic, density: 3).joint3d(to: "rail", kind: .slider, axis: [0, 1, 0], lower: -0.7, upper: 1.8, motor: 0.8, force: 2000).id("lift")
        Mesh(.box).size(0.5).position([3.4, 1.2, -0.3]).color("#34c759").body3d(.dynamic).id("rider")
        Mesh(.box).size([0.4, 0.2, 0.4]).position([0.6, 4.6, -1]).color("#6b7280").body3d(.static).id("hook")
        for i in range(6) key i {
            Mesh(.sphere).size(0.32).position([0.6, 4.2 - i * 0.42, -1]).material(.pbr("#c0c4cc", roughness: 0.3, metalness: 0.8)).body3d(.dynamic, density: 2).joint3d(to: i == 0 ? "hook" : "link\(i - 1)", kind: .ball, at: [0, 0.21, 0], anchor: i == 0 ? [0, -0.1, 0] : [0, -0.21, 0]).id("link\(i)")
        }
        Mesh(.box).size(0.6).position([0.6, 2.2, 1.4]).color("#ff9f43").body3d(.dynamic).joint3d(kind: .spring, anchor: [0.6, 3.4, 1.4], hertz: 3, damping: 0.05).id("spring")
        Mesh(.box).size([0.8, 0.4, 0.4]).position([-1, 0.2, 2.2]).color("#a259ff").body3d(.dynamic).id("fixedA")
        Mesh(.sphere).size(0.5).position([-0.4, 0.25, 2.2]).color("#a259ff").body3d(.dynamic).joint3d(to: "fixedA", kind: .fixed).id("fixedB")
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("j3d.scene")
}.padding(20)
"""#)

    static let g3dPicking = LoomGalleryPage(id: "g3d-picking", title: "Picking and hit tests in 3D", summary: "on tap3d pins, g3d.raycast normals, g3d.hit overlap of a sweeping bar", source: #"""
title "Loom3D: picking and hit tests"
// on tap3d(id, x, y, z) is a ray through the click; g3d.raycast hits .body3d shapes; g3d.hit checks tagged boxes every tick
import g3d

state picked = "Click anything"
state marks = []
state n = 0
state ray = nil
state overlap = ""
state sweepX = 0.0

on tap3d(id, x, y, z) {
    picked = id == "" ? "ground at \(fixed(x, 1)), \(fixed(z, 1))" : "\(id) at \(fixed(x, 1)), \(fixed(y, 1)), \(fixed(z, 1))"
    n += 1
    let all = marks + [["id": "m\(n)", "p": [x, y, z]]]
    marks = slice(all, max(0, count(all) - 12), count(all))
    ray = g3d.raycast(x, 6, z, x, -1, z)
}

on tick(dt) {
    let p = g3d.position("sweeper")
    if p != nil {
        sweepX = p[0]
        overlap = g3d.hit("sweeper", "crate", 0.05) ?? ""
    }
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Picking and hit tests in 3D").font(.title)
        Text("Click a shape or the ground: on tap3d names the node and the world point, a pin marks it · g3d.raycast drops a ray from above the click and reports the surface normal · the sweeping bar lights up crates it overlaps (g3d.hit)").font(.caption).color(.secondary)
    }
    HStack(spacing: 14) {
        Text(picked).font(.headline).id("p3d.picked")
        Text(ray == nil ? "ray: no body" : "ray hit \(ray.id == "" ? "?" : ray.id) normal \(fixed(ray.nx, 2)), \(fixed(ray.ny, 2)), \(fixed(ray.nz, 2))").font(.caption).color(.secondary).monospaced("digits")
        Spacer()
        Text(overlap == "" ? "bar: clear" : "bar overlaps \(overlap)").font(.caption).color(overlap == "" ? .secondary : .orange)
        Button("Clear pins") { marks = []; ray = nil }.id("p3d.clear")
    }
    Scene3D(camera: .perspective(fov: 45, position: [0, 7, 9], target: [0, 0.5, 0]), background: "#f4efe6") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, intensity: 0.85, direction: [-0.5, -1, -0.3])
        Mesh(.plane).size([30, 1, 30]).color("#e2d6c2").body3d(.static).id("ground")
        Mesh(.box).size([1.4, 1.4, 1.4]).position([-2.5, 0.7, -1]).rotation([0, 30, 0]).color("#e5484d").body3d(.static).tag("crate").id("red crate")
        Mesh(.box).size([1, 2, 1]).position([0, 1, -1.8]).color(overlap == "blue tower" ? "#ffb020" : "#4c8bf5").body3d(.static).tag("crate").id("blue tower")
        Mesh(.sphere).size(1.4).position([2.4, 0.7, -0.6]).material(.pbr("#34c759", roughness: 0.3)).body3d(.static).id("green ball")
        Mesh(.cylinder).size([1, 0.8, 1]).position([1, 0.4, 1.6]).rotation([0, 0, 0]).color("#a259ff").body3d(.static).id("purple drum")
        Mesh(.box).size([1.2, 0.6, 1.2]).position([-1.4, 0.3, 1.8]).rotation([0, -20, 0]).color(overlap == "low crate" ? "#ffb020" : "#ff9f43").body3d(.static).tag("crate").id("low crate")
        Mesh(.box).size([0.2, 0.3, 6]).position([0, 0.15, 0]).color("#2b2f3a").move([1.4, 0, 0], wrap: [-4, 4]).castShadow(false).id("sweeper")
        for m in marks key m.id {
            Group {
                Mesh(.cylinder).size([0.05, 0.6, 0.05]).position([0, 0.3, 0]).color("#2b2f3a")
                Mesh(.sphere).size(0.18).position([0, 0.62, 0]).material(.unlit("#ff2d55"))
            }.position(m.p)
        }
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("p3d.scene")
}.padding(20)
"""#)

    static let g3dCamera = LoomGalleryPage(id: "g3d-camera", title: "Camera controls", summary: "Perspective, ortho and follow cameras from state. Click first; ← → orbit, ↑ ↓ tilt, Space cycles", source: #"""
title "Loom3D: camera controls"
// Cameras are values: .perspective, .ortho and .follow. Orbit, zoom and fov come from state, so keys and sliders move them
import g3d

state mode = 0
state yaw = 35.0
state pitch = 30.0
state dist = 12.0
state fov = 45.0
state smooth = 0.25
state target = 0

func cam(m, y, p, d, f, s, t) = m == 0 ? .perspective(fov: f, position: [sin(y * 0.01745) * cos(p * 0.01745) * d, sin(p * 0.01745) * d, cos(y * 0.01745) * cos(p * 0.01745) * d], target: [0, 0.5, 0]) : (m == 1 ? .ortho(size: d * 0.8, position: [sin(y * 0.01745) * 20, sin(p * 0.01745) * 20 + 2, cos(y * 0.01745) * 20], target: [0, 0.5, 0]) : .follow(t == 0 ? "cart" : "drone", offset: [sin(y * 0.01745) * d * 0.5, 2 + p * 0.06, cos(y * 0.01745) * d * 0.5], smoothing: s, fov: f))

on key(code, down) {
    if down && (code == "left" || code == "a") { yaw -= 10 }
    if down && (code == "right" || code == "d") { yaw += 10 }
    if down && (code == "up" || code == "w") { pitch = min(85, pitch + 6) }
    if down && (code == "down" || code == "s") { pitch = max(5, pitch - 6) }
    if down && code == "space" { mode = (mode + 1) % 3 }
}

on tap3d(id, x, y, z) { if id == "cart" || id == "drone" { mode = 2; target = id == "cart" ? 0 : 1 } }

component Knob(title, value) {
    HStack { Text(title).font(.caption); Spacer(); Text(value).font(.caption).color(.secondary).monospaced("digits") }.frame(width: 240)
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Camera controls").font(.title)
        Text("Click the scene first · ← → orbit, ↑ ↓ tilt, Space cycles perspective / ortho / follow · click the cart or the drone to follow it · sliders set distance, fov and follow smoothing").font(.caption).color(.secondary)
    }
    HStack(spacing: 16, alignment: .top) {
        VStack(spacing: 6, alignment: .leading) {
            Segments(titles: ["Perspective", "Ortho", "Follow"], selected: mode, compact: true).frame(width: 240, height: 28).onChange { mode = newValue }.id("cam.mode")
            if mode == 2 {
                Segments(titles: ["Cart", "Drone"], selected: target, compact: true).frame(width: 240, height: 28).onChange { target = newValue }.id("cam.target")
            }
            Knob(title: "Orbit", value: "\(round(yaw))°")
            Slider(value: $yaw, min: -180, max: 180).frame(width: 240).id("cam.yaw")
            Knob(title: "Tilt", value: "\(round(pitch))°")
            Slider(value: $pitch, min: 5, max: 85).frame(width: 240).id("cam.pitch")
            Knob(title: mode == 1 ? "Ortho size" : "Distance", value: fixed(dist, 1))
            Slider(value: $dist, min: 4, max: 24).frame(width: 240).id("cam.dist")
            Knob(title: "Field of view", value: "\(round(fov))°")
            Slider(value: $fov, min: 20, max: 90).frame(width: 240).id("cam.fov")
            Knob(title: "Follow smoothing", value: "\(fixed(smooth, 2)) s")
            Slider(value: $smooth, min: 0, max: 1).frame(width: 240).id("cam.smooth")
        }
        Scene3D(camera: cam(mode, yaw, pitch, dist, fov, smooth, target), background: "#bfe3ff", fog: [24, 60]) {
            Light(.ambient, intensity: 0.5)
            Light(.directional, intensity: 0.85, direction: [-0.4, -1, -0.5])
            Mesh(.plane).size([60, 1, 60]).color("#9ccf7a")
            for i in range(16) key i {
                Mesh(.box).size([0.8, 1 + random(i * 5, 4), 0.8]).position([cos(i * 0.3927) * 7, (1 + random(i * 5, 4)) / 2, sin(i * 0.3927) * 7]).color(hsl(i * 22, 45, 60))
            }
            Mesh(.cylinder).size([12.6, 0.04, 12.6]).position([0, 0.02, 0]).color("#7a9c6a").castShadow(false)
            Group {
                Mesh(.box).size([1, 0.4, 0.6]).position([0, 0.35, 0]).color("#e5484d")
                Mesh(.box).size([0.5, 0.3, 0.5]).position([-0.1, 0.7, 0]).color("#ffd6d6")
            }.position([0, 0, 4.5]).move([2.4, 0, 0], wrap: [-6, 6]).id("cart")
            Group {
                Mesh(.box).size([0.6, 0.15, 0.6]).color("#2b2f3a")
                Mesh(.box).size([1.4, 0.04, 0.12]).position([0, 0.1, 0]).color("#4c8bf5").spin([0, 720, 0])
            }.position([0, 3, 0]).move([0, 0, 1.6], wrap: [-5, 5]).id("drone")
        }.frame(width: 380, height: 400).cornerRadius(14).clip().id("cam.scene")
    }
}.padding(20)
"""#)

    static let g3dStress = LoomGalleryPage(id: "g3d-stress", title: "Stress: bodies and nodes", summary: "Up to 2000 rigid bodies or 10000 instanced spinning nodes, with an fps readout", source: #"""
title "Loom3D: stress"
// Rigid-body boxes or thousands of instanced spinning nodes; nodes that share a mesh and material are one instanced draw
import g3d
import time

state mode = 0
state target = 600
state wave = 0
state now = 0 from time.frame()
state frames = 0
state since = 0
state fps = 0

on change(name) {
    if name == "now" {
        frames += 1
        if now - since >= 500 { fps = round(frames * 1000 / max(1, now - since)); frames = 0; since = now }
    }
}

on key(code, down) { if down && code == "space" { wave += 1 } }

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Stress: many bodies and nodes").font(.title)
        Text("Physics drops boxes into a bowl (Space or Drop for another wave) · Nodes spins thousands of instanced meshes · the readout is display frames per second").font(.caption).color(.secondary)
    }
    HStack(spacing: 12) {
        Segments(titles: ["Physics", "Nodes"], selected: mode, compact: true).frame(width: 160, height: 28).onChange { mode = newValue }.id("s3d.mode")
        Text("\(mode == 0 ? target : target * 5) \(mode == 0 ? "bodies" : "nodes")").font(.headline).monospaced("digits").frame(width: 110)
        Slider(value: $target, min: 100, max: 2000, step: 100).frame(width: 130).id("s3d.count")
        Button("Drop") { wave += 1 }.id("s3d.drop")
        Spacer()
        Text("\(fps) fps").font(size: 20, weight: "bold").color(fps >= 110 ? .green : (fps >= 55 ? .orange : .red)).monospaced("digits").frame(width: 100).id("s3d.fps")
    }
    Scene3D(camera: .perspective(fov: 50, position: [0, 16, 20], target: [0, 1, 0]), background: "#10141c", fog: [24, 60], fogColor: "#10141c") {
        Light(.ambient, intensity: 0.45)
        Light(.directional, intensity: 0.85, direction: [-0.4, -1, -0.5])
        Mesh(.plane).size([60, 1, 60]).color("#2a3142").body3d(.static)
        if mode == 0 {
            Mesh(.box).size([16, 2, 0.5]).position([0, 1, -8]).color("#3a4356").body3d(.static)
            Mesh(.box).size([16, 2, 0.5]).position([0, 1, 8]).color("#3a4356").body3d(.static)
            Mesh(.box).size([0.5, 2, 16]).position([-8, 1, 0]).color("#3a4356").body3d(.static)
            Mesh(.box).size([0.5, 2, 16]).position([8, 1, 0]).color("#3a4356").body3d(.static)
            for i in range(target) key "\(wave)_\(i)" {
                let p = [(i % 20) * 0.75 - 7.1, 3 + floor(i / 400) * 0.8 + random(i * 3, 10) * 0.12, (floor(i / 20) % 20) * 0.75 - 7.1]
                if i % 3 == 0 {
                    Mesh(.sphere).size(0.6).position(p).color(hsl((i * 7 + wave * 50) % 360, 65, 58)).body3d(.dynamic, restitution: 0.1)
                } else {
                    Mesh(.box).size(0.6).position(p).color(hsl((i * 7 + wave * 50) % 360, 65, 58)).body3d(.dynamic, restitution: 0.1)
                }
            }
        } else {
            for i in range(target * 5) key i {
                Mesh(.box).size(0.3).position([(i % 70) * 0.5 - 17, 0.4 + floor(i / 4900) * 0.6, (floor(i / 70) % 70) * 0.5 - 17]).color(hsl((i * 3) % 360, 60, 60)).spin([0, 40 + i % 90, 30])
            }
        }
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("s3d.scene")
}.padding(20)
"""#)

    static let g3dGLTF = LoomGalleryPage(id: "g3d-gltf", title: "glTF characters", summary: "A glTF 2.0 binary robot: skin, node hierarchy, PBR materials, texture, morph target, LINEAR/STEP/CUBICSPLINE clips, cross-fades and layered .mix blending", source: #"""
title "Loom3D: glTF characters"
import g3d

state clip = "walk"
state run = 0.0
state wave = false
state speed = 1.0
state blend = 0.3
state yaw = 25.0
state lantern = true
state crowd = true
state info = "Tap Inspect after the model loads"

on key(code, down) {
    if down && code == "1" { clip = "idle" }
    if down && code == "2" { clip = "walk" }
    if down && code == "3" { clip = "dance" }
    if down && (code == "space" || code == "4") { clip = "jump" }
    if down && code == "w" { wave = !wave }
    if down && (code == "left" || code == "a") { yaw -= 20 }
    if down && (code == "right" || code == "d") { yaw += 20 }
}

on inspect() {
    let clips = g3d.clips("robot")
    let joints = g3d.joints("robot")
    let hand = g3d.jointPosition("robot", "rightHand")
    info = "\(count(joints)) joints · clips \(join(clips, ", ")) · right hand y \(hand == nil ? "—" : fixed(hand[1], 2))"
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("glTF characters").font(.title)
        Text("robot.glb is parsed by LoomGLTF inside the sandboxed model service, then shares the USDZ payload, GPU skinning and instancing · run mix follows the walk phase, the wave layer only moves the chest subtree").font(.caption).color(.secondary)
    }
    HStack(spacing: 10) {
        Button("Idle") { clip = "idle" }.id("gltf.idle")
        Button("Walk") { clip = "walk" }.id("gltf.walk")
        Button("Dance (STEP)") { clip = "dance" }.id("gltf.dance")
        Button("Jump") { clip = "jump" }.id("gltf.jump")
        Button("Inspect") { emit("inspect") }.id("gltf.inspect")
        Spacer()
        Text(info).font(.caption).color(.secondary).monospaced("digits").lineLimit(1).id("gltf.info")
    }
    HStack(spacing: 16) {
        HStack(spacing: 6) {
            Text("Run mix \(fixed(run, 2))").font(.caption).monospaced("digits").frame(width: 82, alignment: .leading)
            Slider(value: $run, min: 0.0, max: 1.0, step: 0.05).frame(width: 110).id("gltf.run")
        }
        HStack(spacing: 6) {
            Text("Speed \(fixed(speed, 1))x").font(.caption).monospaced("digits").frame(width: 70, alignment: .leading)
            Slider(value: $speed, min: 0.2, max: 2.0, step: 0.1).frame(width: 100).id("gltf.speed")
        }
        HStack(spacing: 6) {
            Text("Fade \(fixed(blend, 2))s").font(.caption).monospaced("digits").frame(width: 70, alignment: .leading)
            Slider(value: $blend, min: 0.0, max: 0.6, step: 0.05).frame(width: 100).id("gltf.blend")
        }
        HStack(spacing: 6) { Text("Wave layer").font(.caption); Toggle(isOn: $wave).id("gltf.wave") }
        HStack(spacing: 6) { Text("Lantern").font(.caption); Toggle(isOn: $lantern).id("gltf.lantern") }
        HStack(spacing: 6) { Text("Crowd").font(.caption); Toggle(isOn: $crowd).id("gltf.crowd") }
    }
    Scene3D(
        camera: .perspective(fov: 40, position: [0, 1.9, 5.2], target: [0, 1.0, 0]),
        background: "#10151f",
        fog: [9, 26],
        fogColor: "#10151f"
    ) {
        Light(.ambient, color: "#c9d6ff", intensity: 0.45)
        Light(.directional, color: "#fff2df", intensity: 0.95, direction: [-0.5, -1, -0.6])
        Mesh(.plane).size([40, 1, 40]).material(.pbr("#222b3a", roughness: 0.85, metalness: 0.05))
        Mesh(.cylinder).size([2.2, 0.06, 2.2]).position([0, 0.03, 0]).material(.pbr("#33415a", roughness: 0.4, metalness: 0.5))
        Model("robot.glb") {
            if lantern {
                Group {
                    Mesh(.sphere).size(0.12).position([0, -0.12, 0.04]).material(.unlit("#ffd27a"))
                    Light(.point, color: "#ffcf73", intensity: 0.9, range: 2.5).position([0, -0.12, 0.1])
                }.attach("leftHand")
            }
        }
        .rotation([0, yaw, 0])
        .play(clip, loop: clip != "jump", blend: blend)
        .mix("run", weight: clip == "walk" ? run : 0)
        .mix("wave", weight: wave ? 1 : 0, joint: "chest")
        .speed(speed)
        .id("robot")
        if crowd {
            for i in range(6) key i {
                let side = i % 2 == 0 ? -1 : 1
                let row = floor(i / 2)
                Model("robot.glb")
                    .position([side * (2.0 + row * 1.1), 0, -1.6 - row * 1.8])
                    .rotation([0, -side * 30, 0])
                    .play(i % 3 == 0 ? "dance" : (i % 3 == 1 ? "idle" : "walk"), loop: true, time: i * 0.21)
                    .mix("wave", weight: i % 2, joint: "chest")
                    .speed(0.8 + (i % 4) * 0.12)
                    .id("crowd_\(i)")
            }
        }
    }.frame(height: 400).fillWidth().cornerRadius(14).clip().id("gltf.scene")
}.padding(20)
"""#)

    static let g3dModels = LoomGalleryPage(id: "g3d-models", title: "Animated 3D models", summary: "GPU-skinned USDZ character with clip cross-fades, animation events, joint attachments, and instanced crowds", source: #"""
title "Loom3D: animated models"
import g3d

state clip = "walk"
state looping = true
state speed = 1.0
state blend = 0.25
state crowd = 0
state sword = true
state badge = true
state steps = 0
state lastEvent = "—"
state yaw = 0.0

on key(code, down) {
    if down && code == "1" { clip = "idle"; looping = true }
    if down && code == "2" { clip = "walk"; looping = true }
    if down && code == "3" { clip = "run"; looping = true }
    if down && (code == "4" || code == "space") { clip = "jump"; looping = false }
    if down && (code == "left" || code == "a") { yaw -= 20 }
    if down && (code == "right" || code == "d") { yaw += 20 }
}

on animationEvent(name) {
    lastEvent = name
    if name == "footstep_left" || name == "footstep_right" { steps += 1 }
}

VStack(spacing: 12, alignment: .leading) {
    VStack(spacing: 2, alignment: .leading) {
        Text("Animated 3D models").font(.title)
        Text("GPU linear blend skinning from bounded XPC payloads · clip cross-fades, keyframe events, joint attachments and instanced crowds").font(.caption).color(.secondary)
    }
    HStack(spacing: 10) {
        Button("Idle") { clip = "idle"; looping = true }.id("m3d.idle")
        Button("Walk") { clip = "walk"; looping = true }.id("m3d.walk")
        Button("Run") { clip = "run"; looping = true }.id("m3d.run")
        Button("Jump") { clip = "jump"; looping = false }.id("m3d.jump")
        Segments(titles: ["Solo", "12", "50"], selected: crowd, compact: true).frame(width: 180, height: 28).onChange { crowd = newValue }.id("m3d.crowd")
        Spacer()
        Text("Event: \(lastEvent) · \(steps) steps").font(.caption).color(.secondary).monospaced("digits").id("m3d.event")
    }
    HStack(spacing: 16) {
        HStack(spacing: 6) {
            Text("Speed \(fixed(speed, 1))x").font(.caption).monospaced("digits").frame(width: 74, alignment: .leading)
            Slider(value: $speed, min: 0.2, max: 2.5, step: 0.1).frame(width: 120).id("m3d.speed")
        }
        HStack(spacing: 6) {
            Text("Blend \(fixed(blend, 2))s").font(.caption).monospaced("digits").frame(width: 78, alignment: .leading)
            Slider(value: $blend, min: 0.0, max: 0.6, step: 0.05).frame(width: 120).id("m3d.blend")
        }
        HStack(spacing: 6) { Text("Sword").font(.caption); Toggle(isOn: $sword).id("m3d.sword") }
        HStack(spacing: 6) { Text("Head badge").font(.caption); Toggle(isOn: $badge).id("m3d.badge") }
    }
    Scene3D(
        camera: crowd == 0
            ? .perspective(fov: 42, position: [0, 2.2, 4.6], target: [0, 1.0, 0])
            : (crowd == 1
                ? .perspective(fov: 46, position: [0, 5.2, 8.8], target: [0, 0.9, 0])
                : .perspective(fov: 48, position: [0, 10.5, 16.5], target: [0, 0.8, 0])),
        background: "#141925",
        fog: [18, 46],
        fogColor: "#141925"
    ) {
        Light(.ambient, color: "#cfd8ff", intensity: 0.52)
        Light(.directional, color: "#fff4e0", intensity: 0.92, direction: [-0.4, -1, -0.5])
        Mesh(.plane).size([44, 1, 44]).color("#273244")
        if crowd == 0 {
            Model("hero.usdz") {
                if sword {
                    Group {
                        Mesh(.box).size([0.07, 0.72, 0.04]).position([0, 0.36, 0.08]).material(.pbr("#d8e6ff", roughness: 0.25, metalness: 0.75))
                        Mesh(.box).size([0.24, 0.05, 0.08]).position([0, 0.04, 0.08]).material(.pbr("#f5b841", roughness: 0.3, metalness: 0.6))
                    }.rotation([65, 0, 0]).attach("rightHand")
                }
                if badge {
                    Panel3D(.texture, width: 1.4, depth: .front) {
                        HStack(spacing: 6) {
                            Text(clip).font(size: 13, weight: "bold").color("#ffffff")
                            Text("· \(steps)").font(size: 12).color("#9ecbff")
                        }.padding(h: 8, v: 3).background("#0f1522cc").cornerRadius(7)
                    }.position([0, 0.5, 0]).attach("head")
                }
            }
            .rotation([0, yaw, 0])
            .play(clip, loop: looping, blend: blend)
            .speed(speed)
            .id("hero")
        } else {
            let countN = crowd == 1 ? 12 : 50
            let cols = crowd == 1 ? 4 : 10
            let rows = crowd == 1 ? 3 : 5
            for i in range(countN) key i {
                let col = i % cols
                let row = floor(i / cols)
                let px = (col - (cols - 1) * 0.5) * 1.9
                let pz = (row - (rows - 1) * 0.5) * 2.1
                let c = i % 4 == 0 ? "run" : (i % 4 == 1 ? "walk" : (i % 4 == 2 ? "jump" : "idle"))
                Model("hero.usdz")
                    .position([px, 0, pz])
                    .rotation([0, yaw + (i % 5) * 12 - 24, 0])
                    .play(clip == "idle" ? c : clip, loop: true, blend: blend)
                    .speed(speed * (0.85 + (i % 5) * 0.08))
                    .id("char_\(i)")
            }
        }
    }.frame(height: 390).fillWidth().cornerRadius(14).clip().id("m3d.scene")
}.padding(20)
"""#)
}
