import SwiftUI

struct TaskTag: Decodable {
    let id: String
    let name: String?
}

enum QuickTag: String, CaseIterable {
    case io = "I/O bound"
    case ai = "Waiting for AI"

    func matches(_ name: String?) -> Bool {
        name?.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rawValue) == .orderedSame
    }
}

struct NoteConflict: Error {
    let latest: String
}

struct TaskEdits {
    let call: @MainActor (String, JSON) async throws -> JSON

    @MainActor
    private func payload(_ tool: String, _ arguments: JSON) async throws -> JSON {
        let result = try await call(tool, arguments)
        guard let content = result["structuredContent"] as? JSON else {
            throw AppError("Could not read the response from Akiflow.")
        }
        return content
    }

    @MainActor
    private func task(_ tool: String, _ arguments: JSON) async throws -> Todo {
        let content = try await payload(tool, arguments)
        guard let value = content["task"] as? JSON, value["id"] as? String == arguments["task_id"] as? String else {
            throw AppError("Akiflow returned an unexpected task.")
        }
        return try JSONDecoder().decode(Todo.self, from: JSONSerialization.data(withJSONObject: value))
    }

    @MainActor
    func readTask(_ id: String) async throws -> Todo {
        try await task("get_task", ["task_id": id])
    }

    @MainActor
    func saveNote(id: String, original: String, draft: String) async throws -> Todo {
        let current = try await readTask(id)
        let latest = current.description ?? ""
        if latest == draft { return current }
        guard latest == original else { throw NoteConflict(latest: latest) }
        return try await task("edit_task", ["task_id": id, "description": draft])
    }

    @MainActor
    func setTag(_ tag: QuickTag, on id: String, enabled: Bool) async throws -> Todo {
        let catalog = try await payload("list_tags", [:])
        guard let tags = catalog["tags"] as? [JSON] else { throw AppError("Could not read Akiflow tags.") }
        let matches = tags.filter { tag.matches($0["title"] as? String) }.compactMap { $0["id"] as? String }
        var tagID = matches.first
        if enabled && tagID == nil {
            let created = try await payload("create_tag", ["name": tag.rawValue])
            guard let tag = created["tag"] as? JSON, let id = tag["id"] as? String else {
                throw AppError("Could not read the new tag from Akiflow.")
            }
            tagID = id
        }
        let current = try await readTask(id)
        guard var ids = current.tags_ids else { throw AppError("Could not read this task’s existing tags.") }
        let matchingIDs = Set(matches + (current.tags ?? []).filter { tag.matches($0.name) }.map(\.id))
        if enabled, let tagID {
            if !matchingIDs.isDisjoint(with: ids) || ids.contains(tagID) { return current }
            ids.append(tagID)
        } else {
            ids.removeAll(where: matchingIDs.contains)
        }
        if ids == current.tags_ids { return current }
        return try await task("edit_task", ["task_id": id, "tags_ids": ids])
    }
}

struct TaskNotesView: View {
    @ObservedObject var model: Model
    let task: Todo
    @Environment(\.dismiss) private var dismiss
    @State private var original: String
    @State private var draft: String
    @State private var conflict: String?
    @State private var error: String?
    @State private var saving = false
    @State private var discard = false
    @FocusState private var editing: Bool

    init(model: Model, task: Todo) {
        self.model = model
        self.task = task
        _original = State(initialValue: task.description ?? "")
        _draft = State(initialValue: task.description ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Task Notes").font(.caption).foregroundStyle(.secondary)
            Text(task.title).font(.headline).lineLimit(1).truncationMode(.tail).help(task.title)
            TextEditor(text: $draft)
                .font(.body)
                .focused($editing)
                .disabled(saving)
                .accessibilityLabel("Task notes")
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            if let latest = conflict {
                Text("The note changed in Akiflow. Review the latest version before saving your draft.").font(.caption)
                ScrollView { Text(latest.isEmpty ? "(Empty note)" : latest).textSelection(.enabled) }
                    .frame(maxHeight: 65)
                HStack {
                    Button("Use Akiflow Note") { draft = latest; original = latest; conflict = nil }
                    Button("Keep My Draft") { original = latest; conflict = nil }
                }.controlSize(.small)
            }
            HStack {
                Button("Close") {
                    if draft == original { dismiss() } else { discard = true }
                }.disabled(saving)
                Spacer()
                Button(saving ? "Saving…" : "Save") {
                    Task {
                        saving = true
                        defer { saving = false }
                        do {
                            try await model.saveNote(task.id, original: original, draft: draft)
                            dismiss()
                        } catch let changed as NoteConflict {
                            conflict = changed.latest
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || saving || draft == original || conflict != nil)
            }
        }
        .padding(16)
        .frame(minWidth: 300, idealWidth: 340, minHeight: 235, idealHeight: 300)
        .interactiveDismissDisabled(saving || draft != original)
        .onAppear { editing = true }
        .task {
            do { try await model.refreshNote(task.id) }
            catch { self.error = error.localizedDescription }
        }
        .onChange(of: model.tasks.first(where: { $0.id == task.id })?.description) { latest in
            if draft == original && !saving {
                original = latest ?? ""
                draft = original
            }
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }
}
