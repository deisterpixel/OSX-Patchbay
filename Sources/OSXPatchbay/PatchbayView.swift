import SwiftUI

enum Theme {
    static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let panel = rgb(0x1F2023), tile = rgb(0x2A2B30), line = rgb(0x3A3B41), edge = rgb(0x4A4B52)
    static let text = rgb(0xF2F2F3), soft = rgb(0xD7D8DC), dim = rgb(0xA6A7AD), off = rgb(0x6A6B73)
    static let amber = rgb(0xF5A524), red = rgb(0xFF6B63), green = rgb(0x7BD88F), track = rgb(0x3F4047)
    static let cables = [amber, rgb(0x9CC2FF), rgb(0xC9A2FF), rgb(0x6FD6C9), rgb(0xF08BC0)]
    static let cableOff = rgb(0x5C5D65), paper = rgb(0xECE9DF), ink = rgb(0x232323), hole = rgb(0x0B0C0E), grid = rgb(0x2D2E34)
    static let recording = rgb(0x3A2422), recordInk = rgb(0x2A1210)
    static let metal = LinearGradient(stops: [.init(color: rgb(0xE3E5EA), location: 0), .init(color: rgb(0xA9ADB6), location: 0.38),
                                              .init(color: rgb(0x5D6068), location: 1)], startPoint: .top, endPoint: .bottom)
}

extension Color {
    /// Lighter and darker shades for plugs and cable edges.
    func mixed(_ other: NSColor, _ amount: CGFloat) -> Color {
        guard let own = NSColor(self).usingColorSpace(.sRGB), let mix = own.blended(withFraction: amount, of: other) else { return self }
        return Color(nsColor: mix)
    }
}

/// Positions of the tiles, jacks and plugs on the board.
enum Board {
    static let width: CGFloat = 400, row: CGFloat = 72, first: CGFloat = 66
    /// Centre of a tile, centre of its jack, centre of a plugged plug, and where the cable leaves the plug.
    static let tileX: CGFloat = 46, portX: CGFloat = 76, plugX: CGFloat = 100, cableX: CGFloat = 120
    static let sag: CGFloat = 26
    static func y(_ index: Int) -> CGFloat { first + CGFloat(index) * row }
    static func height(_ rows: Int) -> CGFloat { y(max(rows, 3) - 1) + 44 }
    static func sourcePort(_ index: Int) -> CGPoint { CGPoint(x: portX, y: y(index)) }
    static func targetPort(_ index: Int) -> CGPoint { CGPoint(x: width - portX, y: y(index)) }
    /// Vertical offset of plug `k` of `count` at one app. Every cable has its own plug.
    static func slot(_ k: Int, of count: Int) -> CGFloat {
        let pitch: CGFloat = count == 2 ? 18 : min(16, 52 / CGFloat(max(1, count - 1)))
        return (CGFloat(k) - CGFloat(count - 1) / 2) * pitch
    }
    /// Offset of the free jack that appears below the plugs while a cable is being plugged in.
    static func spare(after count: Int) -> CGFloat { count == 0 ? 0 : slot(count - 1, of: count) + (count == 1 ? 18 : 16) }
    /// Row under the pointer, if it is in the right-hand column (targets) or the left-hand one (sources).
    static func targetRow(at point: CGPoint, count: Int) -> Int? {
        point.x > width - 110 ? row(at: point, count: count) : nil
    }
    static func sourceRow(at point: CGPoint, count: Int) -> Int? {
        point.x < 110 ? row(at: point, count: count) : nil
    }
    private static func row(at point: CGPoint, count: Int) -> Int? {
        let index = Int(((point.y - first) / row).rounded())
        return (0..<count).contains(index) ? index : nil
    }
}

/// Smooth curve without slack; the README picture uses it for its large background cables.
struct CableShape: Shape {
    var from: CGPoint, to: CGPoint
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        let bend = max(30, abs(to.x - from.x) * 0.5)
        path.addCurve(to: to, control1: CGPoint(x: from.x + bend, y: from.y), control2: CGPoint(x: to.x - bend, y: to.y))
        return path
    }
}

/// A patch cable that hangs down a little between its two plugs.
struct PatchCable: Shape {
    var from: CGPoint, to: CGPoint
    var sag = Board.sag
    private var controls: (CGPoint, CGPoint) {
        let reach = (to.x - from.x) * 0.45
        return (CGPoint(x: from.x + reach, y: from.y + sag), CGPoint(x: to.x - reach, y: to.y + sag))
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: controls.0, control2: controls.1)
        return path
    }
    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t, (a, b) = controls
        func mix(_ p0: CGFloat, _ p1: CGFloat, _ p2: CGFloat, _ p3: CGFloat) -> CGFloat {
            u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3
        }
        return CGPoint(x: mix(from.x, a.x, b.x, to.x), y: mix(from.y, a.y, b.y, to.y))
    }
}

/// Woven jacket with a dark edge, a highlight and a soft shadow.
struct CableStroke: View {
    let shape: PatchCable
    let color: Color
    var selected = false
    var body: some View {
        ZStack {
            if selected { shape.stroke(color.opacity(0.24), style: StrokeStyle(lineWidth: 16, lineCap: .round)) }
            ZStack {
                shape.stroke(color.mixed(.black, 0.5), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                shape.stroke(color, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                shape.stroke(Color.black.opacity(0.16), style: StrokeStyle(lineWidth: 4.5, dash: [1.5, 3.5]))
                shape.stroke(color.mixed(.white, 0.5).opacity(0.85), style: StrokeStyle(lineWidth: 1.2, lineCap: .round)).offset(y: -1.3)
            }
            .shadow(color: .black.opacity(0.5), radius: 3, y: 4)
        }
    }
}

/// Jack plug seen from the side. The metal end points to the left; mirror it for the other side.
struct PlugView: View {
    let color: Color
    var selected = false, lifted = false, tip = false
    static let length: CGFloat = 40, tipLength: CGFloat = 20

    var body: some View {
        HStack(spacing: 0) {
            if tip {
                UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4, bottomTrailingRadius: 2, topTrailingRadius: 2)
                    .fill(Theme.metal).frame(width: 8, height: 7)
                Rectangle().fill(Theme.metal).frame(width: 14, height: 5)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.tile).frame(width: 1.5).padding(.leading, 3.5) }
                    .padding(.leading, -1)
            }
            Rectangle().fill(Theme.metal).frame(width: 3, height: 8)
            RoundedRectangle(cornerRadius: 1).fill(Theme.metal).frame(width: 2, height: 12)
            RoundedRectangle(cornerRadius: 3.5)
                .fill(LinearGradient(stops: [.init(color: color.mixed(.white, 0.4), location: 0), .init(color: color, location: 0.36),
                                             .init(color: color.mixed(.black, 0.4), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .leading) { Ribs().fill(Color.black.opacity(0.26)).frame(width: 13).padding(.leading, 6) }
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.45)).frame(height: 1).padding(.horizontal, 3) }
                .clipShape(RoundedRectangle(cornerRadius: 3.5))
                .overlay { if selected { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5).padding(-3) } }
                .frame(width: 25, height: 14)
            Taper().fill(LinearGradient(colors: [color.mixed(.black, 0.4), color.mixed(.black, 0.62)], startPoint: .top, endPoint: .bottom))
                .overlay(Ribs().fill(Color.black.opacity(0.3)).clipShape(Taper()))
                .frame(width: 10, height: 10)
        }
        .shadow(color: .black.opacity(0.5), radius: lifted ? 5 : 1.5, y: lifted ? 7 : 2)
        .accessibilityHidden(true)
    }

    private struct Ribs: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            for x in stride(from: rect.minX + 2, to: rect.maxX, by: 3) { path.addRect(CGRect(x: x, y: rect.minY, width: 1, height: rect.height)) }
            return path
        }
    }
    private struct Taper: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: rect.origin)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.24))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.76))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}

/// The metal jack beside a tile.
struct JackView: View {
    enum State { case free, plugged, hot }
    let state: State
    var body: some View {
        RoundedRectangle(cornerRadius: 2.5).fill(Theme.metal)
            .overlay(RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.white.opacity(0.28)))
            .overlay { if state != .plugged { Capsule().fill(Theme.hole).frame(width: 4, height: 8) } }
            .frame(width: 8, height: 20)
            .background { if state == .hot { RoundedRectangle(cornerRadius: 6).fill(Theme.amber.opacity(0.28)).padding(-4) } }
            .overlay { if state == .hot { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.amber, lineWidth: 1.5).padding(-1.5) } }
            .shadow(color: .black.opacity(0.55), radius: 1, y: 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Small paper flag on a cable that is turned down.
struct VolumeTag: View {
    let text: String
    let color: Color
    var body: some View {
        VStack(spacing: -1) {
            Rectangle().fill(color.mixed(.black, 0.35)).frame(width: 2, height: 8)
            Text(text).font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundColor(Theme.ink)
                .frame(width: 44, height: 18)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 3))
                .shadow(color: .black.opacity(0.45), radius: 2, y: 2)
                .rotationEffect(.degrees(-3))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The end of a cable that is being plugged in. It can start at a source or at a target.
enum CableEnd: Equatable { case source(String), target(String) }

struct PatchbayView: View {
    @ObservedObject var model: PatchModel
    @State private var drag: (from: CableEnd, point: CGPoint)?
    @State private var armed: CableEnd?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.line)
            board
            Divider().overlay(Theme.line)
            detail
            if model.hasRecorderCable || model.lastRecording != nil {
                Divider().overlay(Theme.line)
                recorder
            }
            Divider().overlay(Theme.line)
            footer
        }
        .frame(width: Board.width)
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("OSX Patchbay").font(.system(size: 15, weight: .bold))
            StatusDot(color: statusColor, pulsing: model.recordingSince != nil)
            Text(status).font(.system(size: 12)).foregroundStyle(Theme.dim)
            Spacer()
            Toggle("Routing", isOn: $model.patch.enabled)
                .toggleStyle(PatchSwitchStyle())
                .help(model.patch.enabled ? L("Pause all cables") : L("Activate all cables"))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var statusColor: Color {
        if model.recordingSince != nil { return Theme.red }
        return model.patch.enabled && !model.cables.isEmpty ? Theme.green : Theme.off
    }

    private var status: String {
        guard model.patch.enabled else { return L("paused") }
        if model.recordingSince != nil { return L("recording") }
        return model.cables.isEmpty ? L("no cables") : model.cables.count == 1 ? L("1 cable active") : L("\(model.cables.count) cables active")
    }

    // MARK: Board

    /// A cable with the heights of its two plugs.
    private struct Run: Identifiable {
        let cable: Cable, left: CGFloat, right: CGFloat
        var id: Cable { cable }
        var shape: PatchCable {
            PatchCable(from: CGPoint(x: Board.cableX, y: left), to: CGPoint(x: Board.width - Board.cableX, y: right))
        }
    }

    /// Every cable gets its own plug; plugs at one app are ordered so that cables cross as little as possible.
    private var runs: [Run] {
        let sources = model.sources.map(\.id), targets = model.targetIDs
        var left: [Cable: CGFloat] = [:], right: [Cable: CGFloat] = [:]
        for (row, id) in sources.enumerated() {
            let own = model.cables.filter { $0.source == id }.sorted { (targets.firstIndex(of: $0.target) ?? 0) < (targets.firstIndex(of: $1.target) ?? 0) }
            for (k, cable) in own.enumerated() { left[cable] = Board.y(row) + Board.slot(k, of: own.count) }
        }
        for (row, id) in targets.enumerated() {
            let own = model.cables.filter { $0.target == id }.sorted { (sources.firstIndex(of: $0.source) ?? 0) < (sources.firstIndex(of: $1.source) ?? 0) }
            for (k, cable) in own.enumerated() { right[cable] = Board.y(row) + Board.slot(k, of: own.count) }
        }
        return model.cables.compactMap { cable in
            guard let l = left[cable], let r = right[cable] else { return nil }
            return Run(cable: cable, left: l, right: r)
        }
    }

    private var board: some View {
        let sources = model.sources, targets = model.targetIDs
        let rows = max(sources.count, targets.count) + 1
        let hovered = drag.flatMap { drop(from: $0.from, at: $0.point) }
        let runs = runs
        return ZStack(alignment: .topLeading) {
            DotGrid().fill(Theme.grid).allowsHitTesting(false)
            Text(L("SOURCES")).caption().position(x: 44, y: 20)
            Text(L("TARGETS")).caption().position(x: Board.width - 36, y: 20)

            ForEach(Array(sources.enumerated()), id: \.element.id) { index, app in
                sourceTile(app, index: index, highlighted: hovered == .source(app.id))
            }
            ForEach(Array(targets.enumerated()), id: \.element) { index, id in
                targetTile(id, index: index, highlighted: hovered == .target(id))
            }
            addMenu(title: L("Add source"), taken: model.patch.sources) { model.patch.sources.append($0) }
                .position(x: Board.tileX, y: Board.y(sources.count))
            addMenu(title: L("Add target"), taken: model.patch.targets) { model.patch.targets.append($0) }
                .position(x: Board.width - Board.tileX, y: Board.y(targets.count))

            // The selected cable lies on top.
            ForEach(runs.filter { $0.cable != model.selected }) { cableView($0).opacity(drag == nil ? 1 : 0.45) }
            ForEach(runs.filter { $0.cable == model.selected }) { cableView($0).opacity(drag == nil ? 1 : 0.45) }
            ForEach(runs) { plugs($0) }
            ForEach(runs) { run in
                let volume = model.patch.volume(run.cable)
                if volume < 1, model.patch.enabled {
                    // Past the middle, where crossing cables have separated again.
                    let point = run.shape.point(at: 0.72)
                    VolumeTag(text: "\(Int((volume * 100).rounded())) %", color: color(run.cable)).position(x: point.x, y: point.y + 11)
                }
            }
            if let drag { loose(drag.from, drag.point, hovered) }
        }
        .frame(width: Board.width, height: Board.height(rows))
        .coordinateSpace(name: "board")
    }

    private func cableView(_ run: Run) -> some View {
        let cable = run.cable, shape = run.shape
        return CableStroke(shape: shape, color: model.patch.enabled ? color(cable) : Theme.cableOff, selected: model.selected == cable)
            .contentShape(shape.stroke(style: StrokeStyle(lineWidth: 16)))
            .onTapGesture { model.selected = cable; armed = nil }
            .contextMenu { Button(L("Unplug cable")) { model.disconnect(cable) } }
            .accessibilityElement()
            .accessibilityLabel(L("Cable from \(model.name(cable.source)) to \(model.name(cable.target))"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.selected = cable }
    }

    /// The two plugs of a cable. A click selects the cable, dragging starts another one from the same app.
    @ViewBuilder
    private func plugs(_ run: Run) -> some View {
        let cable = run.cable, selected = model.selected == cable
        JackView(state: .plugged).position(x: Board.portX, y: run.left)
        JackView(state: .plugged).position(x: Board.width - Board.portX, y: run.right)
        dragging(.source(cable.source), PlugView(color: color(cable), selected: selected).contentShape(Rectangle()))
            .onTapGesture { model.selected = cable; armed = nil }
            .contextMenu { Button(L("Unplug cable")) { model.disconnect(cable) } }
            .position(x: Board.plugX, y: run.left)
        dragging(.target(cable.target), PlugView(color: color(cable), selected: selected).scaleEffect(x: -1).contentShape(Rectangle()))
            .onTapGesture { model.selected = cable; armed = nil }
            .contextMenu { Button(L("Unplug cable")) { model.disconnect(cable) } }
            .position(x: Board.width - Board.plugX, y: run.right)
    }

    /// Where a new plug would sit at this end: in the free jack, or in a spare one below the plugs that are there.
    private func spare(_ end: CableEnd) -> CGPoint? {
        switch end {
        case let .source(id):
            guard let row = model.sources.firstIndex(where: { $0.id == id }) else { return nil }
            return CGPoint(x: Board.portX, y: Board.y(row) + Board.spare(after: model.cables.filter { $0.source == id }.count))
        case let .target(id):
            guard let row = model.targetIDs.firstIndex(of: id) else { return nil }
            return CGPoint(x: Board.width - Board.portX, y: Board.y(row) + Board.spare(after: model.cables.filter { $0.target == id }.count))
        }
    }

    /// The cable that is being plugged in: one plug sits in its jack, the other follows the pointer.
    @ViewBuilder
    private func loose(_ from: CableEnd, _ point: CGPoint, _ hovered: CableEnd?) -> some View {
        if let start = spare(from) {
            let color = dragColor(from, hovered)
            let fromSource: Bool = { if case .source = from { return true }; return false }()
            let side: CGFloat = fromSource ? 1 : -1
            let goal = hovered.flatMap(spare)
            // Outer end of the cable at the fixed plug, and at the plug in the hand.
            let fixed = CGPoint(x: start.x + side * (Board.cableX - Board.portX), y: start.y)
            let reach = PlugView.length + (goal == nil ? PlugView.tipLength : Board.plugX - Board.portX - PlugView.length / 2)
            let tipX = goal?.x ?? point.x, y = goal?.y ?? point.y
            let hand = CGPoint(x: tipX - side * reach, y: y)
            Group {
                CableStroke(shape: PatchCable(from: fromSource ? fixed : hand, to: fromSource ? hand : fixed, sag: goal == nil ? 30 : Board.sag), color: color)
                JackView(state: .plugged).position(start)
                PlugView(color: color).scaleEffect(x: side).position(x: start.x + side * (Board.plugX - Board.portX), y: start.y)
                if let goal {
                    JackView(state: .plugged).position(goal)
                    PlugView(color: color).scaleEffect(x: -side).position(x: goal.x - side * (Board.plugX - Board.portX), y: goal.y)
                } else {
                    PlugView(color: color, lifted: true, tip: true).scaleEffect(x: -side)
                        .position(x: point.x - side * (PlugView.length + PlugView.tipLength) / 2, y: point.y)
                }
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: Plugging in cables

    /// The opposite end under the pointer.
    private func drop(from: CableEnd, at point: CGPoint) -> CableEnd? {
        switch from {
        case .source: return Board.targetRow(at: point, count: model.targetIDs.count).map { .target(model.targetIDs[$0]) }
        case .target: return Board.sourceRow(at: point, count: model.sources.count).map { .source(model.sources[$0].id) }
        }
    }
    private func plug(_ a: CableEnd, _ b: CableEnd) {
        switch (a, b) {
        case let (.source(source), .target(target)), let (.target(target), .source(source)): model.connect(source, target)
        default: break
        }
    }
    private func click(_ end: CableEnd) {
        switch (armed, end) {
        case (.source?, .target), (.target?, .source): plug(armed!, end); armed = nil
        default: armed = armed == end ? nil : end
        }
    }
    private func dragColor(_ from: CableEnd, _ hovered: CableEnd?) -> Color {
        for case let .source(id)? in [from, hovered] { return sourceColor(id) }
        return Theme.soft
    }
    /// Lets a tile, jack or plug start a cable by dragging.
    private func dragging<V: View>(_ end: CableEnd, _ view: V) -> some View {
        view.gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
            .onChanged { drag = (end, $0.location); armed = nil }
            .onEnded { value in
                if let other = drop(from: end, at: value.location) { plug(end, other) }
                drag = nil
            })
    }
    /// Dragging, or clicking both ends one after the other.
    private func plugging<V: View>(_ end: CableEnd, _ view: V) -> some View {
        dragging(end, view).onTapGesture { click(end) }
    }

    private func sourceColor(_ id: String) -> Color {
        Theme.cables[(model.patch.sources.firstIndex(of: id) ?? 0) % Theme.cables.count]
    }
    private func color(_ cable: Cable) -> Color {
        guard model.patch.enabled else { return Theme.off }
        return cable.target == Patch.recorder ? Theme.red : sourceColor(cable.source)
    }

    /// The jack of an app without cables, the spare jack while plugging, and the area that takes clicks and drags.
    @ViewBuilder
    private func jack(_ end: CableEnd, active: Bool, count: Int, at point: CGPoint) -> some View {
        if count == 0 {
            JackView(state: active && drag?.from != end ? .hot : .free).position(point)
        } else if active, drag?.from != end {
            JackView(state: .hot).position(x: point.x, y: point.y + Board.spare(after: count))
        }
        plugging(end, Color.clear.frame(width: 16, height: 44).contentShape(Rectangle()))
            .help(L("Drag to the other side, or click both ends one after the other"))
            .accessibilityHidden(true)
            .position(point)
    }

    @ViewBuilder
    private func sourceTile(_ app: OpenApp, index: Int, highlighted: Bool) -> some View {
        let count = model.cables.filter { $0.source == app.id }.count, connected = count > 0
        let end = CableEnd.source(app.id), active = highlighted || armed == end || drag?.from == end
        plugging(end, tile(highlighted: active) { Image(nsImage: app.icon).resizable().padding(4) })
            .contextMenu { Button(L("Remove source")) { model.patch.removeSource(app.id) } }
            .accessibilityElement()
            .accessibilityLabel(L("Source \(app.name)"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { click(end) }
            .help(L("Drag onto a target, or click here and then click the target"))
            .position(x: Board.tileX, y: Board.y(index))
        jack(end, active: active, count: count, at: Board.sourcePort(index))
        Text(app.name).tileLabel(connected).position(x: Board.tileX, y: Board.y(index) + 34)
        MeterView(levels: model.levels, key: app.id).position(x: 13, y: Board.y(index))
    }

    @ViewBuilder
    private func targetTile(_ id: String, index: Int, highlighted: Bool) -> some View {
        let count = model.cables.filter { $0.target == id }.count, connected = count > 0
        let end = CableEnd.target(id), active = highlighted || armed == end || drag?.from == end
        plugging(end, tile(highlighted: active) {
            switch id {
            case Patch.speakers: Image(systemName: "speaker.wave.2").font(.system(size: 17)).foregroundStyle(Theme.soft)
            case Patch.recorder: StatusDot(color: Theme.red, pulsing: model.recordingSince != nil, size: 16)
            default: if let app = model.app(id) { Image(nsImage: app.icon).resizable().padding(4) }
            }
        })
        .contextMenu {
            if id != Patch.speakers && id != Patch.recorder {
                Button(L("Remove target")) { model.patch.removeTarget(id) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L("Target \(model.name(id))"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { click(end) }
        .position(x: Board.width - Board.tileX, y: Board.y(index))
        jack(end, active: active, count: count, at: Board.targetPort(index))
        Text(model.name(id)).tileLabel(connected).position(x: Board.width - Board.tileX, y: Board.y(index) + 34)
        MeterView(levels: model.levels, key: "→" + id).position(x: Board.width - 13, y: Board.y(index))
    }

    private func tile<Content: View>(highlighted: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: 44, height: 44)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: 11))
            .overlay(alignment: .top) { Capsule().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 9).padding(.top, 1) }
            .overlay(RoundedRectangle(cornerRadius: 11)
                .strokeBorder(highlighted ? Theme.amber : Theme.edge, lineWidth: highlighted ? 2 : 1))
            .background { if highlighted { RoundedRectangle(cornerRadius: 14).fill(Theme.amber.opacity(0.18)).padding(-4) } }
            .contentShape(Rectangle())
    }

    private func addMenu(title: String, taken: [String], add: @escaping (String) -> Void) -> some View {
        let free = model.apps.filter { !taken.contains($0.id) }
        return Menu {
            Section(L("Open apps")) {
                ForEach(free) { app in
                    Button { add(app.id) } label: {
                        Image(nsImage: app.menuIcon)
                        Text(app.playing ? L("\(app.name) – playing") : app.name)
                    }
                }
            }
            if free.isEmpty { Text(L("All open apps are already here")) }
        } label: {
            Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim)
                .frame(width: 44, height: 44)
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.off, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(title).accessibilityLabel(title)
    }

    // MARK: Selected cable

    private var detail: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if let cable = model.selected {
                    RoundedRectangle(cornerRadius: 2).fill(color(cable)).frame(width: 4, height: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(model.name(cable.source)) → \(model.name(cable.target))").font(.system(size: 13, weight: .semibold))
                        Text(explain(cable)).hint()
                    }
                    Spacer(minLength: 0)
                    let heard = model.isMonitored(cable.source)
                    if cable.target != Patch.speakers {
                        iconButton(heard ? "speaker.wave.2" : "speaker.slash",
                                   heard ? L("Stop monitoring") : L("Monitor through speakers")) { model.toggleMonitor(cable.source) }
                    }
                    iconButton("xmark", L("Unplug cable")) { model.disconnect(cable) }
                } else {
                    Text(prompt).hint()
                    Spacer(minLength: 0)
                }
            }
            if let cable = model.selected, model.cables.contains(cable) { volume(cable) }
        }
        // Fixed height, so the panel does not jump when a cable is selected.
        .padding(.horizontal, 16).frame(height: 100)
    }

    @ViewBuilder
    private func volume(_ cable: Cable) -> some View {
        if cable.target == Patch.speakers && model.systemOutput == nil {
            Text(L("Volume is not available for multi-output devices.")).hint().frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let value = Binding(get: { model.patch.volume(cable) }, set: { model.patch.setVolume($0, of: cable) })
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").font(.system(size: 11)).foregroundStyle(Theme.dim)
                VolumeSlider(value: value, color: color(cable))
                Text("\(Int((value.wrappedValue * 100).rounded())) %").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundColor(Theme.soft).frame(width: 42, alignment: .trailing)
            }
        }
    }

    private var prompt: String {
        switch armed {
        case let .source(id)?: return L("\(model.name(id)) selected. Now click a target.")
        case let .target(id)?: return L("\(model.name(id)) selected. Now click a source.")
        case nil: break
        }
        if !model.patch.enabled { return L("All apps play through the speakers as usual. Your cables stay plugged in.") }
        if model.sources.isEmpty { return L("Add an open app with + on the left.") }
        return model.cables.isEmpty ? L("Drag an app onto a target to plug in a cable.") : L("Click a cable or a plug to change its volume or unplug it.")
    }

    private func explain(_ cable: Cable) -> String {
        switch cable.target {
        case Patch.speakers: return L("Plays through the system output")
        case Patch.recorder: return L("Recorded as WAV")
        default:
            guard let device = model.deviceName(cable.target) else { return L("More than two additional target apps are not supported yet") }
            return model.lacksDevice(cable) ? L("Waiting for the audio driver") : L("Choose “\(device)” as the input device there")
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.soft)
                .frame(width: 30, height: 30)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.edge))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    // MARK: Recorder and footer

    private var recorder: some View {
        HStack(spacing: 10) {
            if model.hasRecorderCable {
                Button(action: model.toggleRecording) {
                    Group {
                        if let start = model.recordingSince {
                            HStack(spacing: 8) {
                                StatusDot(color: Theme.red, pulsing: true, size: 10)
                                Text(start, style: .timer).monospacedDigit().font(.system(size: 14, weight: .bold))
                                Spacer(minLength: 4)
                                WaveView(levels: model.levels)
                                Spacer(minLength: 4)
                                Text(L("Stop and save")).font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 14)
                        } else {
                            HStack(spacing: 8) {
                                Circle().frame(width: 10, height: 10)
                                Text(L("Start recording")).font(.system(size: 14, weight: .bold))
                            }
                            .foregroundStyle(model.patch.enabled ? Theme.recordInk : Theme.soft)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .background(model.recordingSince != nil ? Theme.recording : model.patch.enabled ? Theme.red : Theme.edge,
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay { if model.recordingSince != nil { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.red) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!model.patch.enabled)
            }
            if let file = model.lastRecording {
                Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    .controlSize(.large)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var footer: some View {
        HStack {
            if let error = model.error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.red)
            } else if model.installing {
                Text(L("Installing driver …")).hint()
            } else if model.needsDriver {
                Text(L("Cables to apps need the audio driver.")).hint()
                Button(L("Install …")) { model.installDriver() }.controlSize(.small)
            } else if let silent = model.silentSource {
                Text(L("Only silence from \(model.name(silent)).")).hint()
                Button(L("Check audio permission")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                }.buttonStyle(.link).font(.system(size: 11))
            } else {
                Text(L("Open apps only. Cables return when an app reopens.")).hint()
            }
            Spacer()
            Menu {
                Toggle(L("Launch at login"), isOn: Binding(get: { LoginItem.isOn }, set: { model.setAutostart($0) }))
                Button(L("Show recordings")) { model.showRecordings() }
                Divider()
                Button(L("Quit OSX Patchbay")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 13)).foregroundStyle(Theme.dim)
                    .frame(width: 28, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help(L("Settings")).accessibilityLabel(L("Settings"))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// Amber switch. The system switch turns grey in inactive windows and then looks switched off.
struct PatchSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? Theme.amber : Theme.edge).frame(width: 38, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? Theme.panel : Theme.soft).padding(3)
                }
                .contentShape(Capsule())
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Volume of one cable. Double-click resets it to 100 %.
struct VolumeSlider: View {
    @Binding var value: Double
    let color: Color
    private let knob: CGFloat = 16

    var body: some View {
        GeometryReader { area in
            let travel = area.size.width - knob
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track).frame(height: 4)
                Capsule().fill(Theme.off).frame(width: 2, height: 12).offset(x: area.size.width - 2)
                Capsule().fill(color).frame(width: knob / 2 + travel * value, height: 4)
                Circle().fill(Theme.text).frame(width: knob, height: knob).shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
                    .offset(x: travel * value)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                value = min(1, max(0, ($0.location.x - knob / 2) / travel))
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 1 })
        }
        .frame(height: 20)
        .help(L("Volume of this cable. Double-click for 100 %."))
        .accessibilityRepresentation { Slider(value: $value, in: 0...1) { Text(L("Volume")) } }
    }
}

/// Stereo level meter with eleven segments per channel: green, amber at the top, the peak red.
struct MeterView: View {
    @ObservedObject var levels: Levels
    let key: String
    var body: some View {
        let value = levels.values[key] ?? (0, 0)
        Canvas { context, _ in
            for (channel, level) in [value.0, value.1].enumerated() {
                let lit = Int((CGFloat(max(0, min(1, level))) * 11).rounded())
                for segment in 0..<11 {
                    let color = segment >= lit ? Theme.track : segment < 8 ? Theme.green : segment < 10 ? Theme.amber : Theme.red
                    context.fill(Path(CGRect(x: CGFloat(channel) * 6, y: CGFloat(10 - segment) * 4, width: 4, height: 3)), with: .color(color))
                }
            }
        }
        .frame(width: 10, height: 43)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Small waveform in the record button; it follows the level at the recorder.
struct WaveView: View {
    @ObservedObject var levels: Levels
    private static let pattern: [CGFloat] = [0.3, 0.6, 0.9, 0.45, 0.7, 1, 0.55, 0.3, 0.75, 0.95, 0.4, 0.65, 0.85, 0.35, 0.5]
    var body: some View {
        let value = levels.values["→" + Patch.recorder] ?? (0, 0)
        let level = CGFloat(max(value.0, value.1))
        HStack(spacing: 2) {
            ForEach(Array(Self.pattern.enumerated()), id: \.offset) { _, part in
                Capsule().fill(Theme.red).frame(width: 2, height: max(3, 20 * part * level))
            }
        }
        .frame(height: 20).accessibilityHidden(true)
    }
}

/// Status light. It pulses while recording, unless the user has asked for reduced motion.
struct StatusDot: View {
    let color: Color
    var pulsing = false
    var size: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false
    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .opacity(pulsing && dimmed ? 0.35 : 1)
            .animation(pulsing && !reduceMotion ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default, value: dimmed)
            .onAppear { dimmed = pulsing && !reduceMotion }
            .onChange(of: pulsing) { _, now in dimmed = now && !reduceMotion }
            .accessibilityHidden(true)
    }
}

/// Fine dots behind the board, like the face of a patch panel.
struct DotGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: CGFloat(8), to: rect.width, by: 16) {
            for y in stride(from: CGFloat(8), to: rect.height, by: 16) { path.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)) }
        }
        return path
    }
}

private extension Text {
    func caption() -> some View { font(.system(size: 11, weight: .semibold)).kerning(0.6).foregroundColor(Theme.dim) }
    func hint() -> some View {
        font(.system(size: 11)).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
    func tileLabel(_ active: Bool) -> some View {
        font(.system(size: 11, weight: .medium)).foregroundColor(active ? Theme.soft : Theme.dim)
            .lineLimit(1).truncationMode(.tail).frame(width: 84)
    }
}

extension OpenApp {
    var menuIcon: NSImage {
        let copy = icon.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}
