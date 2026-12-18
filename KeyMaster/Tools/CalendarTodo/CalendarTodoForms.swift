import SwiftUI

struct CalendarTodoQuickAddView: View {
    let day: CalendarTodoDay
    let add: (String, String) -> Bool
    let dismiss: () -> Void

    @State private var title = ""
    @State private var notes = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string("New task"))
                    .font(.system(size: 16, weight: .semibold))

                Text(CalendarTodoLayout.periodTitle(mode: .day, day: day))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                CalendarTodoFieldLabel(title: L10n.string("Title"), systemImage: "text.cursor")

                TextField(L10n.string("What needs to be done?"), text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(CalendarTodoFormStyle.fieldBackground)
                    .overlay(CalendarTodoFormStyle.fieldBorder)
                    .focused($isFocused)
                    .onSubmit(addTodo)

                CalendarTodoFieldLabel(title: L10n.string("Content"), systemImage: "text.alignleft")

                CalendarTodoNotesEditor(text: $notes, placeholder: L10n.string("Add details"))
                    .frame(height: 96)
            }
            .padding(18)

            HStack(spacing: 8) {
                Spacer()

                Button(action: addTodo) {
                    Label(L10n.string("Add task"), systemImage: "plus")
                }
                .buttonStyle(CalendarTodoFormButtonStyle(isPrimary: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
        .onExitCommand(perform: dismiss)
    }

    private func addTodo() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        guard add(title, notes) else {
            return
        }
        dismiss()
    }
}

struct CalendarTodoTaskButton<Label: View>: View {
    let todo: CalendarTodo
    @ObservedObject var store: CalendarTodoStore
    private let label: Label

    @State private var isEditing = false

    init(
        todo: CalendarTodo,
        store: CalendarTodoStore,
        @ViewBuilder label: () -> Label
    ) {
        self.todo = todo
        self.store = store
        self.label = label()
    }

    var body: some View {
        Button {
            isEditing = true
        } label: {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(
            isPresented: $isEditing,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .trailing
        ) {
            CalendarTodoEditView(
                todo: todo,
                save: { title, notes, day in
                    store.update(todo, title: title, notes: notes, day: day)
                },
                delete: { store.delete(todo) }
            )
        }
    }
}

struct CalendarTodoEditView: View {
    let todo: CalendarTodo
    let save: (String, String, CalendarTodoDay) -> Bool
    let delete: () -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String
    @State private var date: Date
    @State private var isConfirmingDelete = false
    @FocusState private var isTitleFocused: Bool

    init(
        todo: CalendarTodo,
        save: @escaping (String, String, CalendarTodoDay) -> Bool,
        delete: @escaping () -> Bool
    ) {
        self.todo = todo
        self.save = save
        self.delete = delete
        _title = State(initialValue: todo.title)
        _notes = State(initialValue: todo.notes)
        _date = State(initialValue: todo.day.date() ?? Date())
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.string("Edit task"))
                    .font(.system(size: 17, weight: .semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                CalendarTodoFieldLabel(title: L10n.string("Title"), systemImage: "text.cursor")

                TextField(L10n.string("Task title"), text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(CalendarTodoFormStyle.fieldBackground)
                    .overlay(CalendarTodoFormStyle.fieldBorder)
                    .focused($isTitleFocused)

                CalendarTodoFieldLabel(title: L10n.string("Content"), systemImage: "text.alignleft")

                CalendarTodoNotesEditor(text: $notes, placeholder: L10n.string("Add details"))
                    .frame(height: 112)

                CalendarTodoFieldLabel(title: L10n.string("Date"), systemImage: "calendar")

                HStack {
                    DatePicker(L10n.string("Date"), selection: $date, displayedComponents: .date)
                        .labelsHidden()
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(CalendarTodoFormStyle.fieldBackground)
                .overlay(CalendarTodoFormStyle.fieldBorder)
            }
            .padding(20)

            HStack(spacing: 8) {
                Button {
                    isConfirmingDelete = true
                } label: {
                    Label(L10n.string("Delete task"), systemImage: "trash")
                }
                .buttonStyle(CalendarTodoFormButtonStyle(isDestructive: true))

                Spacer()

                Button {
                    if save(title, notes, CalendarTodoDay(date)) {
                        dismiss()
                    }
                } label: {
                    Label(L10n.string("Save changes"), systemImage: "checkmark")
                }
                .buttonStyle(CalendarTodoFormButtonStyle(isPrimary: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DispatchQueue.main.async {
                isTitleFocused = true
            }
        }
        .onExitCommand {
            dismiss()
        }
        .alert(L10n.string("Delete Todo?"), isPresented: $isConfirmingDelete) {
            Button(L10n.string("Delete"), role: .destructive) {
                if delete() {
                    dismiss()
                }
            }
            Button(L10n.string("Keep Task"), role: .cancel) {}
        } message: {
            Text(L10n.string("\"\(todo.title)\" will be permanently deleted."))
        }
    }
}

struct CalendarTodoFieldLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

struct CalendarTodoNotesEditor: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .allowsHitTesting(false)
            }

            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(5)
        }
        .background(CalendarTodoFormStyle.fieldBackground)
        .overlay(CalendarTodoFormStyle.fieldBorder)
    }
}

enum CalendarTodoFormStyle {
    static var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.045))
    }

    static var fieldBorder: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

struct CalendarTodoToolbarControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.05))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

struct CalendarTodoSelectionRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.12)
                            : Color.primary.opacity(configuration.isPressed ? 0.06 : 0)
                    )
            }
    }
}

struct CalendarTodoFormButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isPrimary = false
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(
                isPrimary ? Color.white : (isDestructive ? Color.red : Color.primary)
            )
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isPrimary
                            ? Color.accentColor.opacity(configuration.isPressed ? 0.78 : 1)
                            : isDestructive
                                ? Color.red.opacity(configuration.isPressed ? 0.13 : 0.07)
                                : Color.primary.opacity(configuration.isPressed ? 0.09 : 0.05)
                    )
            }
            .overlay {
                if !isPrimary {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isDestructive ? Color.red.opacity(0.16) : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.38)
    }
}
