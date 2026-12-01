import SwiftUI
import AppKit

struct Todo: Identifiable, Decodable {
    let id: String
    let title: String
    let date: String?
    let datetime: String?
    let duration: Int?
    var done: Bool
    var description: String? = nil
    var tags: [TaskTag]? = nil
    var tags_ids: [String]? = nil

    func has(_ tag: QuickTag) -> Bool {
        tags?.contains { tag.matches($0.name) } == true
    }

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
    @Published private(set) var focused = Set<String>()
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
        focused = Set(defaults.dictionary(forKey: "focusTasks")?[today] as? [String] ?? [])
    }

    func setFocus(_ task: Todo, _ enabled: Bool) {
        guard day == Todo.today(), tasks.contains(where: { $0.id == task.id && !$0.done }) else { return }
        if enabled { focused.insert(task.id) } else { focused.remove(task.id) }
        UserDefaults.standard.set([day: Array(focused)], forKey: "focusTasks")
    }

    func draggedTask(_ payload: String) -> Todo? {
        let prefix = "\(dragSession)/\(day)/"
        guard day == Todo.today(), payload.hasPrefix(prefix) else { return nil }
        let id = String(payload.dropFirst(prefix.count))
        return tasks.first { $0.id == id }
    }

    func ordered(_ incoming: [Todo]) -> [Todo] {
        guard !savedOrder.isEmpty else { return incoming }
        let ranks = Dictionary(uniqueKeysWithValues: savedOrder.enumerated().map { ($0.element, $0.offset) })
        return incoming.sorted { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
    }

    func move(_ payload: String, to target: Todo) -> Bool {
        guard let source = draggedTask(payload),
              let from = tasks.firstIndex(where: { $0.id == source.id }),
              let to = tasks.firstIndex(where: { $0.id == target.id }),
              from != to, tasks[from].done == tasks[to].done else { return false }
        var reordered = tasks
        if !source.done && focused.contains(source.id) != focused.contains(target.id) {
            setFocus(source, focused.contains(target.id))
        }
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

    func refreshNote(_ id: String) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let updated = try await TaskEdits(call: api.tool).readTask(id)
        if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].description = updated.description }
    }

    func saveNote(_ id: String, original: String, draft: String) async throws {
        guard !busy else { throw AppError("A sync is in progress. Try saving again in a moment.") }
        busy = true
        defer { busy = false }
        let updated = try await TaskEdits(call: api.tool).saveNote(id: id, original: original, draft: draft)
        if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].description = updated.description }
    }

    func setTag(_ tag: QuickTag, on task: Todo, enabled: Bool) async {
        guard !busy else { problem = "A sync is in progress. Try the tag again in a moment."; return }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            let updated = try await TaskEdits(call: api.tool).setTag(tag, on: task.id, enabled: enabled)
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index].tags = updated.tags
                tasks[index].tags_ids = updated.tags_ids
            }
        } catch { problem = error.localizedDescription }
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
            let activeFocus = focused.intersection(tasks.filter { !$0.done }.map(\.id))
            if activeFocus != focused {
                focused = activeFocus
                UserDefaults.standard.set([day: Array(focused)], forKey: "focusTasks")
            }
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
    var resizeForFocus: (CGFloat?) -> Void = { _ in }
    @State private var focusOnly = false
    @State private var expanded = true
    @State private var contentBounds = CGRect.zero
    @State private var dropTarget: String?
    @State private var hoveredTask: String?
    @State private var noteTask: Todo?
    @State private var focusDrop = false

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
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary)
                    let tags = QuickTag.allCases.filter(task.has)
                    if !tags.isEmpty {
                        Text(tags.map(\.rawValue).joined(separator: " · "))
                            .font(.caption2).foregroundStyle(Color.accentColor)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let time = task.schedule {
                    Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize()
                }
            }.contentShape(Rectangle())
            .help(task.title)
            .accessibilityRepresentation {
                Button("Open notes for \(task.title)") { noteTask = task }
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
        .onTapGesture { noteTask = task }
        .contextMenu {
            if !task.done {
                Button(model.focused.contains(task.id) ? "Remove from Focus" : "Add to Focus") {
                    model.setFocus(task, !model.focused.contains(task.id))
                }
                Divider()
            }
            ForEach(QuickTag.allCases, id: \.self) { tag in
                Button {
                    let enabled = !task.has(tag)
                    Task { await model.setTag(tag, on: task, enabled: enabled) }
                } label: {
                    Label(tag.rawValue, systemImage: task.has(tag) ? "checkmark" : "tag")
                }.disabled(model.busy)
            }
        }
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
                if manage {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
                Text(manage ? "Task Visibility" : "Today")
                    .font(.headline)
                Spacer()
                if !manage && model.api.credential != nil {
                    Button {
                        focusOnly.toggle()
                        resizeForFocus(focusOnly ? contentBounds.height : nil)
                    } label: {
                        Image(systemName: focusOnly ? "plus.circle" : "minus.circle")
                            .frame(width: 20, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(focusOnly ? "Show all tasks" : "Show Focus only")
                    .accessibilityLabel(focusOnly ? "Show all tasks" : "Show Focus only")
                }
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
            // The native hover-close button occupies the leading end of this row.
            .padding(.leading, manage ? 0 : 18)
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
                        let focus = items.filter { !$0.done && model.focused.contains($0.id) }
                        let remaining = items.filter { !$0.done && !model.focused.contains($0.id) }
                        Label("Focus", systemImage: "scope").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        if focus.isEmpty {
                            Text(focusOnly ? "No tasks in Focus" : "Drop a task here to focus").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                .overlay { if focusDrop { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor) } }
                                .dropDestination(for: String.self) { items, _ in
                                    guard let payload = items.first, let task = model.draggedTask(payload), !task.done else { return false }
                                    model.setFocus(task, true)
                                    return true
                                } isTargeted: { focusDrop = $0 }
                        }
                        ForEach(focus) { row($0) }
                        if !focusOnly && !remaining.isEmpty {
                            Text("Tasks").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.top, 4)
                            ForEach(remaining) { row($0) }
                        }
                        let completed = items.filter(\.done)
                        if !focusOnly && !completed.isEmpty {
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
                        if !focusOnly && model.loaded && items.isEmpty {
                            Text("No tasks to show.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("taskViewport"))
                    } action: { bounds in
                        let heightChanged = bounds.height != contentBounds.height
                        contentBounds = bounds
                        if focusOnly && heightChanged { resizeForFocus(bounds.height) }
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
        .padding([.horizontal, .bottom], 12)
        .padding(.top, manage ? 12 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(.container, edges: manage ? [] : .top)
        .background { PanelMaterial().ignoresSafeArea() }
        .sheet(item: $noteTask) { task in
            TaskNotesView(model: model, task: task)
        }
    }
}

private final class TaskPanel: NSPanel {
    private var expandedHeight: CGFloat?

    func resizeForFocus(_ listHeight: CGFloat?) {
        var next = frame
        let top = next.maxY
        if let listHeight {
            if expandedHeight == nil {
                expandedHeight = frame.height
                setFrameAutosaveName("")
            }
            // Allow room for the header and panel insets. Longer lists can still scroll.
            next.size.height = min(expandedHeight ?? frame.height, max(minSize.height, ceil(listHeight) + 60))
        } else if let expandedHeight {
            next.size.height = expandedHeight
            self.expandedHeight = nil
            setFrameAutosaveName("Today Panel")
        } else {
            return
        }
        next.origin.y = top - next.height
        if frame != next { setFrame(next, display: true) }
    }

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
        panel.contentView = NSHostingView(rootView: Dashboard(model: model, manage: false, resizeForFocus: { [weak panel] height in
            panel?.resizeForFocus(height)
        }))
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
