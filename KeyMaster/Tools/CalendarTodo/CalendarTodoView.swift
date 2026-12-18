import SwiftUI

struct CalendarTodoView: View {
    @ObservedObject var store: CalendarTodoStore
    @ObservedObject var state: CalendarTodoViewState

    @State private var isViewPickerPresented = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            if let errorMessage = store.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.red.opacity(0.08))
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 720, minHeight: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(CalendarTodoLayout.periodTitle(mode: state.viewMode, day: state.selectedDay))
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                isViewPickerPresented.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: state.viewMode.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                    Text(state.viewMode.title)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 90)
            }
            .buttonStyle(CalendarTodoToolbarControlStyle())
            .help(L10n.string("Calendar View"))
            .popover(isPresented: $isViewPickerPresented, arrowEdge: .top) {
                CalendarTodoViewPicker(selection: state.viewMode) { mode in
                    state.viewMode = mode
                    isViewPickerPresented = false
                }
            }

            HStack(spacing: 0) {
                toolbarButton("chevron.left", help: L10n.string("Previous")) {
                    state.move(-1)
                }

                Divider().frame(height: 20)

                Button {
                    state.goToToday()
                } label: {
                    Text(L10n.string("Today"))
                        .frame(width: 52, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().frame(height: 20)

                toolbarButton("chevron.right", help: L10n.string("Next")) {
                    state.move(1)
                }
            }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))

        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .fixedSize(horizontal: false, vertical: true)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        switch state.viewMode {
        case .day:
            CalendarTodoDayView(
                day: state.selectedDay,
                focusRequest: state.focusRequest,
                store: store
            )
        case .week:
            CalendarTodoWeekView(
                day: state.selectedDay,
                today: state.today,
                store: store,
                openDay: state.openDay
            )
        case .month:
            CalendarTodoMonthView(
                day: state.selectedDay,
                today: state.today,
                store: store,
                openDay: state.openDay
            )
        case .year:
            CalendarTodoYearView(
                day: state.selectedDay,
                today: state.today,
                store: store,
                openDay: state.openDay,
                openMonth: state.openMonth
            )
        }
    }

    private func toolbarButton(
        _ systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

private struct CalendarTodoViewPicker: View {
    let selection: CalendarTodoViewMode
    let select: (CalendarTodoViewMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(CalendarTodoViewMode.allCases) { mode in
                Button {
                    select(mode)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18)

                        Text(mode.title)
                            .font(.system(size: 13, weight: .medium))

                        Spacer(minLength: 20)

                        if mode == selection {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .padding(.horizontal, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(CalendarTodoSelectionRowStyle(isSelected: mode == selection))
            }
        }
        .padding(8)
        .frame(width: 180)
    }
}

private struct CalendarTodoDayView: View {
    let day: CalendarTodoDay
    let focusRequest: UUID
    @ObservedObject var store: CalendarTodoStore

    @State private var newTitle = ""
    @FocusState private var isNewTitleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(L10n.string("New Todo"), text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(CalendarTodoFormStyle.fieldBackground)
                    .overlay(CalendarTodoFormStyle.fieldBorder)
                    .focused($isNewTitleFocused)
                    .onSubmit(addTodo)

                Button(action: addTodo) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(CalendarTodoFormButtonStyle(isPrimary: true))
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(L10n.string("Add Todo"))
            }
            .padding(16)

            Divider()

            if !todos.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(todos) { todo in
                            CalendarTodoRow(
                                todo: todo,
                                store: store,
                                toggle: { store.toggleCompletion(todo) }
                            )
                            Divider()
                        }
                    }
                }
            }
        }
        .onAppear {
            isNewTitleFocused = true
        }
        .onChange(of: focusRequest) { _, _ in
            isNewTitleFocused = true
        }
        .onChange(of: day) { _, _ in
            newTitle = ""
            isNewTitleFocused = true
        }
    }

    private var todos: [CalendarTodo] {
        store.todos(on: day)
    }

    private func addTodo() {
        guard store.add(title: newTitle, on: day) else {
            return
        }
        newTitle = ""
        isNewTitleFocused = true
    }
}

private struct CalendarTodoRow: View {
    let todo: CalendarTodo
    @ObservedObject var store: CalendarTodoStore
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: todo.isCompleted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isCompleted ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(todo.isCompleted ? L10n.string("Reopen Todo") : L10n.string("Complete Todo"))

            CalendarTodoTaskButton(todo: todo, store: store) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(todo.title)
                        .strikethrough(todo.isCompleted)
                    if !todo.notes.isEmpty {
                        Text(todo.notes)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color.accentColor.opacity(todo.isCompleted ? 0.04 : 0.08))
    }
}

private struct CalendarTodoWeekView: View {
    let day: CalendarTodoDay
    let today: CalendarTodoDay
    @ObservedObject var store: CalendarTodoStore
    let openDay: (CalendarTodoDay) -> Void

    var body: some View {
        let weekDays = CalendarTodoLayout.week(containing: day)
        let lastDay = weekDays.last

        HStack(spacing: 0) {
            ForEach(weekDays, id: \.self) { weekDay in
                let isToday = weekDay == today
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        openDay(weekDay)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(weekdayName(weekDay))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(weekDay.day)")
                                .font(.title3.weight(isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? Color.accentColor : .primary)
                        }
                    }
                    .buttonStyle(.plain)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(store.todos(on: weekDay)) { todo in
                                CalendarTodoTaskButton(todo: todo, store: store) {
                                    Text(todo.title)
                                        .font(.callout)
                                        .strikethrough(todo.isCompleted)
                                        .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(6)
                                }
                                .background(
                                    Color.accentColor.opacity(todo.isCompleted ? 0.06 : 0.12),
                                    in: RoundedRectangle(cornerRadius: 4)
                                )
                                .help(todo.notes.isEmpty ? todo.title : "\(todo.title)\n\(todo.notes)")
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if weekDay != lastDay {
                    Divider()
                }
            }
        }
    }

    private func weekdayName(_ day: CalendarTodoDay) -> String {
        guard let date = day.date() else {
            return ""
        }
        return date.formatted(.dateTime.weekday(.wide).locale(LanguageSettings.shared.language.locale))
    }
}

private struct CalendarTodoMonthView: View {
    let day: CalendarTodoDay
    let today: CalendarTodoDay
    @ObservedObject var store: CalendarTodoStore
    let openDay: (CalendarTodoDay) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        GeometryReader { proxy in
            let days = CalendarTodoLayout.month(containing: day)
            let rowCount = max(1, days.count / 7)
            let weekdayHeight: CGFloat = 40
            let rowHeight = max(72, (proxy.size.height - weekdayHeight) / CGFloat(rowCount))

            VStack(spacing: 0) {
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(CalendarTodoLayout.weekdaySymbols(), id: \.self) { symbol in
                        Text(symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: weekdayHeight)

                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element) { index, cellDay in
                        CalendarTodoMonthCell(
                            day: cellDay,
                            isToday: cellDay == today,
                            isInMonth: cellDay.year == day.year && cellDay.month == day.month,
                            weekNumber: index.isMultiple(of: 7)
                                ? CalendarTodoLayout.weekNumber(containing: cellDay)
                                : nil,
                            todos: store.todos(on: cellDay),
                            store: store,
                            add: { store.add(title: $0, notes: $1, on: cellDay) },
                            openDay: { openDay(cellDay) }
                        )
                        .frame(height: rowHeight)
                    }
                }
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                }
            }
        }
    }
}

private struct CalendarTodoMonthCell: View {
    let day: CalendarTodoDay
    let isToday: Bool
    let isInMonth: Bool
    let weekNumber: Int?
    let todos: [CalendarTodo]
    let store: CalendarTodoStore
    let add: (String, String) -> Bool
    let openDay: () -> Void

    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: openDay) {
                HStack {
                    Text(CalendarTodoLayout.dayTitle(day))
                        .font(.system(size: 13, weight: isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? Color.white : Color.primary)
                        .padding(.horizontal, isToday ? 6 : 0)
                        .frame(height: 24)
                        .background {
                            if isToday {
                                Capsule().fill(Color.accentColor)
                            }
                        }
                    Spacer(minLength: 0)

                    if let weekNumber {
                        Text("\(weekNumber)")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ForEach(Array(todos.prefix(3))) { todo in
                CalendarTodoTaskButton(todo: todo, store: store) {
                    Text(todo.title)
                        .font(.system(size: 11))
                        .strikethrough(todo.isCompleted)
                        .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                }
                .background(
                    Color.accentColor.opacity(todo.isCompleted ? 0.07 : 0.14),
                    in: RoundedRectangle(cornerRadius: 4)
                )
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.accentColor.opacity(todo.isCompleted ? 0.35 : 0.75))
                        .frame(width: 3)
                }
                .help(todo.notes.isEmpty ? todo.title : "\(todo.title)\n\(todo.notes)")
            }

            if todos.count > 3 {
                Button(action: openDay) {
                    Text("+\(todos.count - 3)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button {
                isAdding = true
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
        }
        .opacity(isInMonth ? 1 : 0.42)
        .popover(
            isPresented: $isAdding,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .trailing
        ) {
            CalendarTodoQuickAddView(day: day, add: add) {
                isAdding = false
            }
        }
    }
}

private struct CalendarTodoYearView: View {
    let day: CalendarTodoDay
    let today: CalendarTodoDay
    @ObservedObject var store: CalendarTodoStore
    let openDay: (CalendarTodoDay) -> Void
    let openMonth: (CalendarTodoDay) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 24), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(CalendarTodoLayout.months(inYearContaining: day), id: \.self) { month in
                    CalendarTodoMiniMonth(
                        month: month,
                        today: today,
                        countsByDayOfMonth: store.counts(inYear: month.year, month: month.month),
                        openDay: openDay,
                        openMonth: { openMonth(month) }
                    )
                    .equatable()
                }
            }
            .padding(20)
        }
    }
}

private struct CalendarTodoMiniMonth: View, Equatable {
    let month: CalendarTodoDay
    let today: CalendarTodoDay
    let countsByDayOfMonth: [Int: Int]
    let openDay: (CalendarTodoDay) -> Void
    let openMonth: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.month == rhs.month
            && lhs.today == rhs.today
            && lhs.countsByDayOfMonth == rhs.countsByDayOfMonth
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 1), count: 7)

    var body: some View {
        VStack(spacing: 5) {
            Button(action: openMonth) {
                Text(CalendarTodoLayout.monthTitle(month))
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(
                    Array(CalendarTodoLayout.weekdaySymbols(compact: true).enumerated()),
                    id: \.offset
                ) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                ForEach(CalendarTodoLayout.month(containing: month), id: \.self) { cellDay in
                    if cellDay.year == month.year && cellDay.month == month.month {
                        let isToday = cellDay == today
                        let todoCount = countsByDayOfMonth[cellDay.day] ?? 0
                        Button {
                            openDay(cellDay)
                        } label: {
                            VStack(spacing: 1) {
                                Text("\(cellDay.day)")
                                    .font(.system(size: 10, weight: isToday ? .bold : .regular))
                                    .foregroundStyle(isToday ? Color.accentColor : .primary)
                                Circle()
                                    .fill(todoCount > 0 ? Color.accentColor : .clear)
                                    .frame(width: 3, height: 3)
                            }
                            .frame(maxWidth: .infinity, minHeight: 22)
                        }
                        .buttonStyle(.plain)
                        .help(todoCount == 1 ? L10n.string("1 Todo") : L10n.string("\(todoCount) Todos"))
                    } else {
                        Color.clear.frame(minHeight: 22)
                    }
                }
            }
        }
        .padding(4)
    }
}
