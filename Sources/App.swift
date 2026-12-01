import SwiftUI
import AppKit

struct Todo: Identifiable, Decodable {
    let id: String
    let title: String
    let date: String?
    let datetime: String?
    let duration: Int?
    var done: Bool

    var schedule: String? {
        guard let datetime else { return nil }
        let start = String(datetime.dropFirst(11).prefix(5))
        return start + (duration.map { " · \($0) min" } ?? "")
    }

    static func today() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func decode(_ result: JSON, on day: String) throws -> [Todo] {
        guard let payload = result["structuredContent"] as? JSON, let rows = payload["tasks"] as? [JSON] else {
            throw AppError("Could not read the task list from Akiflow.")
        }
        let tasks = try JSONDecoder().decode([Todo].self, from: JSONSerialization.data(withJSONObject: rows))
        return tasks.filter { ($0.datetime.map { String($0.prefix(10)) } ?? $0.date) == day }
            .sorted { ($0.datetime ?? "~") < ($1.datetime ?? "~") }
    }
}

@MainActor final class Model: ObservableObject {
    let api = Connection()
    @Published var tasks: [Todo] = []
    @Published var busy = false
    @Published var problem: String?
    @Published var loaded = false
    @Published var hidden = Set<String>()
    @Published var day = ""
    private var savedOrder: [String] = []
    let dragSession = UUID().uuidString
    var visible: [Todo] { tasks.filter { !hidden.contains($0.id) } }

    func alignDay() {
        let today = Todo.today()
        guard day != today else { return }
        tasks = []
        loaded = false
        day = today
        let defaults = UserDefaults.standard
        hidden = defaults.string(forKey: "hiddenDay") == today ? Set(defaults.stringArray(forKey: "hiddenTasks") ?? []) : []
        savedOrder = defaults.dictionary(forKey: "taskOrder")?[today] as? [String] ?? []
    }

    func ordered(_ incoming: [Todo]) -> [Todo] {
        guard !savedOrder.isEmpty else { return incoming }
        let ranks = Dictionary(uniqueKeysWithValues: savedOrder.enumerated().map { ($0.element, $0.offset) })
        return incoming.sorted { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
    }

    func move(_ payload: String, to target: Todo) -> Bool {
        let prefix = "\(dragSession)/\(day)/"
        guard day == Todo.today(), payload.hasPrefix(prefix),
              let from = tasks.firstIndex(where: { $0.id == String(payload.dropFirst(prefix.count)) }),
              let to = tasks.firstIndex(where: { $0.id == target.id }),
              from != to, tasks[from].done == tasks[to].done else { return false }
        var reordered = tasks
        let moved = reordered.remove(at: from)
        reordered.insert(moved, at: to)
        tasks = reordered
        savedOrder = reordered.map(\.id)
        UserDefaults.standard.set([day: savedOrder], forKey: "taskOrder")
        return true
    }

    func show(_ task: Todo, _ value: Bool) {
        guard day == Todo.today() else { alignDay(); return }
        if value { hidden.remove(task.id) } else { hidden.insert(task.id) }
        UserDefaults.standard.set(Array(hidden), forKey: "hiddenTasks")
        UserDefaults.standard.set(day, forKey: "hiddenDay")
    }

    func sync(login: Bool = false, complete: Todo? = nil) async {
        alignDay()
        guard !busy, login || api.credential != nil else { return }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            if login { try await api.login(); tasks = []; loaded = false }
            if let complete, tasks.contains(where: { $0.id == complete.id && !$0.done }) {
                _ = try await api.tool("complete_task", ["task_id":complete.id])
                if let index = tasks.firstIndex(where: { $0.id == complete.id }) { tasks[index].done = true }
            }
            alignDay()
            let target = day
            let result = try await api.tool("get_schedule", ["start_date":target,"end_date":target,"entities":"tasks","completed_mode":"with_completed","overdue_mode":"with_overdue","sort":"startTime"])
            alignDay()
            guard day == target else { return }
            tasks = ordered(try Todo.decode(result, on: target))
            loaded = true
        } catch let error as AppError {
            problem = error.message
        } catch let error as URLError {
            problem = "Network request failed (code \(error.errorCode)). Check your connection and try again."
        } catch {
            let detail = error as NSError
            problem = "Could not finish the request (\(detail.domain) \(detail.code)). Try again."
        }
    }
}

private struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct Dashboard: View {
    @ObservedObject var model: Model
    let manage: Bool
    @State private var expanded = true
    @State private var contentBounds = CGRect.zero
    @State private var dropTarget: String?
    @State private var hoveredTask: String?

    func row(_ task: Todo) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 8) {
            if !manage {
                Button { Task { await model.sync(complete: task) } } label: {
                    Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(hoveredTask == task.id && !task.done ? Color.accentColor : Color.secondary)
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(task.done || model.busy)
                .accessibilityLabel(task.done ? "Completed" : "Mark \(task.title) as complete")
            }
            Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let time = task.schedule {
                Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize()
            }
            if manage {
                Toggle("Show \(task.title)", isOn: Binding(get: { !model.hidden.contains(task.id) }, set: { model.show(task, $0) }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(task.done ? 0.48 : 0.85), in: shape)
        .overlay {
            shape.fill(hoveredTask == task.id ? Color.accentColor.opacity(0.06) : Color.clear)
                .allowsHitTesting(false)
            shape.strokeBorder(dropTarget == task.id ? Color.accentColor : Color(nsColor: .separatorColor).opacity(0.55),
                               lineWidth: dropTarget == task.id ? 2 : 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredTask = task.id }
            else if hoveredTask == task.id { hoveredTask = nil }
        }
        .draggable("\(model.dragSession)/\(model.day)/\(task.id)")
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first else { return false }
            return model.move(payload, to: task)
        } isTargeted: { over in
            if over { dropTarget = task.id }
            else if dropTarget == task.id { dropTarget = nil }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: manage ? "slider.horizontal.3" : "calendar")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(manage ? "Task Visibility" : "Today")
                    .font(.headline)
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small).frame(width: 24, height: 22)
                } else if model.api.credential != nil {
                    Button { Task { await model.sync() } } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh")
                    .accessibilityLabel("Refresh")
                }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 3)
            Divider()
            if let problem = model.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
            if model.api.credential == nil {
                Button("Connect to Akiflow") { Task { await model.sync(login: true) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        let items = manage ? model.tasks : model.visible
                        ForEach(items.filter { !$0.done }) { row($0) }
                        let completed = items.filter(\.done)
                        if !completed.isEmpty {
                            DisclosureGroup(isExpanded: $expanded) {
                                VStack(spacing: 5) {
                                    ForEach(completed) { row($0) }
                                }
                            } label: {
                                Text("Completed (\(completed.count))").font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 6)
                        }
                        if model.loaded && items.isEmpty {
                            Text("No tasks to show.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("taskViewport"))
                    } action: { bounds in
                        contentBounds = bounds
                    }
                }
                .scrollIndicators(.never)
                .coordinateSpace(name: "taskViewport")
                .mask {
                    GeometryReader { viewport in
                        let height = viewport.size.height
                        let maxFade = min(16, height / 2)
                        let top = min(maxFade, max(0, -contentBounds.minY))
                        let bottom = min(maxFade, max(0, contentBounds.maxY - height))
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: top)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: bottom)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { PanelMaterial().ignoresSafeArea() }
    }
}

private final class TaskPanel: NSPanel {
    func configureWindowControls() {
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        standardWindowButton(.closeButton)?.isHidden = true
        isReleasedWhenClosed = false

        contentView?.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        standardWindowButton(.closeButton)?.isHidden = false
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        standardWindowButton(.closeButton)?.isHidden = true
        super.mouseExited(with: event)
    }

    override func orderFrontRegardless() {
        standardWindowButton(.closeButton)?.isHidden = !frame.contains(NSEvent.mouseLocation)
        super.orderFrontRegardless()
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = Model()
    private var panel: TaskPanel!
    var manager: NSWindow!
    var status: NSStatusItem!
    var toggle: NSMenuItem!
    var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.alignDay()
        let frame = NSRect(x: 0, y: 0, width: 324, height: 370)
        panel = TaskPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Akiflow Floating"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 230, height: 140)
        panel.contentView = NSHostingView(rootView: Dashboard(model: model, manage: false))
        panel.configureWindowControls()
        if let visible = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: visible.maxX - 342, y: visible.maxY - 16))
        }
        panel.setFrameAutosaveName("Today Panel")
        panel.orderFrontRegardless()

        manager = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        manager.title = "Akiflow · Manage Visibility"
        manager.isReleasedWhenClosed = false
        manager.minSize = panel.minSize
        manager.level = .floating
        manager.contentView = NSHostingView(rootView: Dashboard(model: model, manage: true))
        manager.center()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Akiflow Floating")
        let menu = NSMenu()
        menu.delegate = self
        func item(_ title: String, _ selector: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            return item
        }
        toggle = item("Hide Task List", #selector(togglePanel))
        _ = item("Manage Visibility…", #selector(openManager))
        _ = item("Sign In to Akiflow…", #selector(login))
        menu.addItem(.separator())
        _ = item("Quit Akiflow Floating", #selector(quit))
        status.menu = menu
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.model.sync() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .NSCalendarDayChanged, object: nil)
        refresh()
    }
    func menuWillOpen(_ menu: NSMenu) { toggle.title = panel.isVisible ? "Hide Task List" : "Show Task List" }
    @objc func togglePanel() { if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless(); refresh() } }
    @objc func openManager() { NSApp.activate(ignoringOtherApps: true); manager.makeKeyAndOrderFront(nil); refresh() }
    @objc func login() { panel.orderFrontRegardless(); Task { await model.sync(login: true) } }
    @objc func refresh() { Task { await model.sync() } }
    @objc func quit() { NSApp.terminate(nil) }
}

@main struct Launcher {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
