import SwiftUI

enum Theme {
    static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let panel = rgb(0x1F2023), tile = rgb(0x2A2B30), line = rgb(0x3A3B41), edge = rgb(0x4A4B52)
    static let text = rgb(0xF2F2F3), soft = rgb(0xD7D8DC), dim = rgb(0xA6A7AD), off = rgb(0x6A6B73)
    static let amber = rgb(0xF5A524), red = rgb(0xFF6B63), green = rgb(0x7BD88F), track = rgb(0x3F4047)
    static let cables = [amber, rgb(0x9CC2FF), rgb(0xC9A2FF), rgb(0x6FD6C9), rgb(0xF08BC0)]
}

/// Positions of the tiles and sockets on the board.
enum Board {
    static let width: CGFloat = 400, row: CGFloat = 64, first: CGFloat = 64
    static func y(_ index: Int) -> CGFloat { first + CGFloat(index) * row }
    static func height(_ rows: Int) -> CGFloat { y(max(rows, 3) - 1) + 48 }
    static func sourcePort(_ index: Int) -> CGPoint { CGPoint(x: 72, y: y(index)) }
    static func targetPort(_ index: Int) -> CGPoint { CGPoint(x: width - 72, y: y(index)) }
    /// Target row under the pointer, if it is in the right-hand column.
    static func targetRow(at point: CGPoint, count: Int) -> Int? {
        guard point.x > width - 110 else { return nil }
        let index = Int(((point.y - first) / row).rounded())
        return (0..<count).contains(index) ? index : nil
    }
}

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

struct PatchbayView: View {
    @ObservedObject var model: PatchModel
    @State private var drag: (source: String, point: CGPoint)?
    @State private var armed: String?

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
            Text("OSX Patchbay").font(.system(size: 14, weight: .bold))
            Text(status).font(.system(size: 12)).foregroundStyle(Theme.dim)
            Spacer()
            Toggle("Routing", isOn: $model.patch.enabled)
                .toggleStyle(PatchSwitchStyle())
                .help(model.patch.enabled ? L("Pause all cables") : L("Activate all cables"))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var status: String {
        guard model.patch.enabled else { return L("paused") }
        return model.cables.isEmpty ? L("no cables") : model.cables.count == 1 ? L("1 cable active") : L("\(model.cables.count) cables active")
    }

    // MARK: Board

    private var board: some View {
        let sources = model.sources, targets = model.targetIDs
        let rows = max(sources.count, targets.count) + 1
        let hovered = drag.flatMap { Board.targetRow(at: $0.point, count: targets.count) }
        return ZStack(alignment: .topLeading) {
            Text(L("SOURCES")).caption().position(x: 44, y: 20)
            Text(L("TARGETS")).caption().position(x: Board.width - 36, y: 20)

            ForEach(model.cables, id: \.self) { cable in
                if let s = sources.firstIndex(where: { $0.id == cable.source }), let t = targets.firstIndex(of: cable.target) {
                    let shape = CableShape(from: Board.sourcePort(s), to: Board.targetPort(t))
                    shape.stroke(color(cable), style: StrokeStyle(
                            lineWidth: model.selected == cable ? 5 : 3, lineCap: .round,
                            dash: model.patch.enabled ? [] : [2, 8]))
                        .contentShape(shape.stroke(style: StrokeStyle(lineWidth: 16)))
                        .onTapGesture { model.selected = cable; armed = nil }
                        .contextMenu { Button(L("Unplug cable")) { model.disconnect(cable) } }
                        .accessibilityElement()
                        .accessibilityLabel(L("Cable from \(model.name(cable.source)) to \(model.name(cable.target))"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { model.selected = cable }
                }
            }
            if let drag, let s = sources.firstIndex(where: { $0.id == drag.source }) {
                CableShape(from: Board.sourcePort(s), to: hovered.map(Board.targetPort) ?? drag.point)
                    .stroke(sourceColor(drag.source), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .allowsHitTesting(false)
            }

            ForEach(Array(sources.enumerated()), id: \.element.id) { index, app in
                sourceTile(app, index: index, targets: targets)
            }
            ForEach(Array(targets.enumerated()), id: \.element) { index, id in
                targetTile(id, index: index, highlighted: hovered == index)
            }
            addMenu(title: L("Add source"), taken: model.patch.sources) { model.patch.sources.append($0) }
                .position(x: 40, y: Board.y(sources.count))
            addMenu(title: L("Add target"), taken: model.patch.targets) { model.patch.targets.append($0) }
                .position(x: Board.width - 40, y: Board.y(targets.count))
        }
        .frame(width: Board.width, height: Board.height(rows))
        .coordinateSpace(name: "board")
    }

    private func sourceColor(_ id: String) -> Color {
        Theme.cables[(model.patch.sources.firstIndex(of: id) ?? 0) % Theme.cables.count]
    }
    private func color(_ cable: Cable) -> Color {
        guard model.patch.enabled else { return Theme.off }
        return cable.target == Patch.recorder ? Theme.red : sourceColor(cable.source)
    }

    @ViewBuilder
    private func sourceTile(_ app: OpenApp, index: Int, targets: [String]) -> some View {
        let connected = model.cables.contains { $0.source == app.id }
        tile(highlighted: armed == app.id || drag?.source == app.id) { Image(nsImage: app.icon).resizable().padding(4) }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
                .onChanged { drag = (app.id, $0.location); armed = nil }
                .onEnded { value in
                    if let row = Board.targetRow(at: value.location, count: targets.count) { model.connect(app.id, targets[row]) }
                    drag = nil
                })
            .onTapGesture { armed = armed == app.id ? nil : app.id }
            .contextMenu { Button(L("Remove source")) { model.patch.removeSource(app.id) } }
            .accessibilityElement()
            .accessibilityLabel(L("Source \(app.name)"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { armed = app.id }
            .help(L("Drag onto a target, or click here and then click the target"))
            .position(x: 40, y: Board.y(index))
        port(filled: connected, color: sourceColor(app.id)).position(Board.sourcePort(index))
        Text(app.name).tileLabel(connected).position(x: 40, y: Board.y(index) + 30)
        MeterView(levels: model.levels, key: app.id).position(x: 11, y: Board.y(index))
    }

    @ViewBuilder
    private func targetTile(_ id: String, index: Int, highlighted: Bool) -> some View {
        let connected = model.cables.contains { $0.target == id }
        tile(highlighted: highlighted) {
            switch id {
            case Patch.speakers: Image(systemName: "speaker.wave.2").font(.system(size: 16))
            case Patch.recorder: Circle().fill(Theme.red).frame(width: 14, height: 14)
            default: if let app = model.app(id) { Image(nsImage: app.icon).resizable().padding(4) }
            }
        }
        .onTapGesture { if let source = armed { model.connect(source, id); armed = nil } }
        .contextMenu {
            if id != Patch.speakers && id != Patch.recorder {
                Button(L("Remove target")) { model.patch.removeTarget(id) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L("Target \(model.name(id))"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let source = armed { model.connect(source, id); armed = nil } }
        .position(x: Board.width - 40, y: Board.y(index))
        port(filled: connected, color: portColor(id)).position(Board.targetPort(index))
        Text(model.name(id)).tileLabel(connected).position(x: Board.width - 40, y: Board.y(index) + 30)
        MeterView(levels: model.levels, key: "→" + id).position(x: Board.width - 11, y: Board.y(index))
    }

    private func portColor(_ target: String) -> Color {
        model.cables.last { $0.target == target }.map(color) ?? Theme.off
    }

    private func tile<Content: View>(highlighted: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: 40, height: 40)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(highlighted ? Theme.amber : Theme.edge, lineWidth: highlighted ? 2 : 1))
            .contentShape(Rectangle())
    }

    private func port(filled: Bool, color: Color) -> some View {
        let active = filled && model.patch.enabled
        return Circle().fill(active ? color : Theme.panel)
            .overlay(Circle().strokeBorder(active ? color : Theme.off, lineWidth: 2))
            .frame(width: 10, height: 10)
            .allowsHitTesting(false)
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
                .frame(width: 40, height: 40)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.off, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(title).accessibilityLabel(title)
    }

    // MARK: Selected cable

    private var detail: some View {
        HStack(spacing: 12) {
            if let cable = model.selected {
                RoundedRectangle(cornerRadius: 2).fill(color(cable)).frame(width: 4, height: 36)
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
        .padding(.horizontal, 16).frame(minHeight: 60)
    }

    private var prompt: String {
        if let armed { return L("\(model.name(armed)) selected. Now click a target.") }
        if !model.patch.enabled { return L("All apps play through the speakers as usual. Your cables stay plugged in.") }
        if model.sources.isEmpty { return L("Add an open app with + on the left.") }
        return L("Drag an app onto a target to plug in a cable.")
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
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: model.recordingSince == nil ? 5 : 2).frame(width: 10, height: 10)
                        if let start = model.recordingSince {
                            Text(L("Stop and save"))
                            Text(start, style: .timer).monospacedDigit()
                        } else { Text(L("Start recording")) }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(model.patch.enabled ? Theme.panel : Theme.soft)
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background(model.patch.enabled ? Theme.red : Theme.edge, in: RoundedRectangle(cornerRadius: 9))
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
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Theme.dim)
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

struct MeterView: View {
    @ObservedObject var levels: Levels
    let key: String
    var body: some View {
        let value = levels.values[key] ?? (0, 0)
        HStack(spacing: 2) { bar(value.0); bar(value.1) }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func bar(_ level: Float) -> some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(Theme.track)
            Capsule().fill(level > 0.95 ? Theme.red : Theme.green).frame(height: 40 * CGFloat(max(0, level)))
        }.frame(width: 3, height: 40)
    }
}

private extension Text {
    func caption() -> some View { font(.system(size: 11, weight: .semibold)).kerning(0.6).foregroundColor(Theme.dim) }
    func hint() -> some View {
        font(.system(size: 11)).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
    func tileLabel(_ active: Bool) -> some View {
        font(.system(size: 11)).foregroundColor(active ? Theme.soft : Theme.dim)
            .lineLimit(1).truncationMode(.tail).frame(width: 76)
    }
}

extension OpenApp {
    var menuIcon: NSImage {
        let copy = icon.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}
