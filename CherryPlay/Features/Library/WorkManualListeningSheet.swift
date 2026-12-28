import SwiftUI
import SwiftData

struct WorkManualListeningSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var editingID = UUID()
    @State private var mode = ManualListeningMode.add
    @State private var hours = ""
    @State private var minutes = ""
    @State private var trackID: UUID?
    @State private var selectedDay: String?
    @State private var showsTracks = false
    @State private var date = Date.now
    @State private var error: String?
    @State private var confirmsSave = false
    @FocusState private var focusedField: DurationField?

    private enum DurationField: Hashable {
        case hours, minutes
    }

    private var entries: [ManualListeningEntry] {
        WorkListeningRecord.read(work.restoredListening)?.manualEntries ?? []
    }

    private struct TrackOption: Identifiable, Equatable {
        let id: UUID
        let title: String
        let format: String
        var label: String { format.isEmpty ? title : title + " · " + format }

        init(_ track: Track, archive: WorkMetadataArchive?) {
            id = track.id
            let display = TrackRecordDisplay(id: track.id, recordedPath: track.relativePath,
                sourcePath: OpenListFile.read(track.openListFile)?.relativePath, archive: archive)
            title = display.title
            format = (display.filename as NSString).pathExtension.uppercased()
        }
    }

    @State private var trackOptions = ObservedPreparation([TrackOption]())

    private static func prepareTracks(for work: Work) -> [TrackOption] {
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        return WorkVisibility.visibleTracks(in: work).sorted { $0.defaultOrder < $1.defaultOrder }
            .map { TrackOption($0, archive: archive) }
    }

    private var confirmedDay: String? {
        selectedDay == ListeningHistory.key(date) ? selectedDay : nil
    }

    private var enteredMinutes: Int? {
        guard !hours.isEmpty || !minutes.isEmpty,
              let hours = Int(hours.isEmpty ? "0" : hours), (0...166_666).contains(hours),
              let minutes = Int(minutes.isEmpty ? "0" : minutes), (0...59).contains(minutes) else { return nil }
        let total = hours * 60 + minutes
        return total > 0 || mode == .replace ? total : nil
    }

    private func draft(day: String, baseline: Double, existing: ManualListeningEntry?) -> ManualListeningEntry? {
        guard let minutes = enteredMinutes else { return nil }
        let allocation = mode == .add && trackID == existing?.trackID && minutes == existing?.minutes
            ? existing?.trackMinutes : nil
        var entry = ManualListeningEntry(id: editingID, minutes: minutes,
            day: day, trackID: trackID, trackMinutes: allocation)
        if mode != .add {
            entry.adjustmentMode = mode
            entry.adjustmentSeconds = mode.change(seconds: Double(minutes) * 60, from: baseline)
        }
        return entry.valid ? entry : nil
    }

    private var rowFill: Color { PlayerSheetBackground.rowFill(for: theme) }

    var body: some View {
        let availableTracks = trackOptions.value
        let selectedTrack = availableTracks.first { $0.id == trackID }
        let day = ListeningHistory.key(date)
        let existing = entries.first { $0.id == editingID }
        let current = WorkListeningStore.daySeconds(day, for: work, trackID: trackID)
        let baseline = existing?.day == day
            ? WorkListeningStore.daySeconds(day, for: work, trackID: trackID, excluding: editingID)
            : current
        let draft = draft(day: day, baseline: baseline, existing: existing)
        let projected = draft.map { entry in
            let seconds = trackID == nil ? (entry.adjustmentSeconds ?? Double(entry.minutes) * 60) : entry.trackSeconds
            return max(0, baseline + seconds)
        }
        let change = projected.map { $0 - current }
        return LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                    trackSection(availableTracks, selectedTrack: selectedTrack, total: projected ?? current, change: change)
                    dateSection
                    durationSection
                    if !entries.isEmpty { historySection }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .frame(maxWidth: 750)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, adaptive.pageInset)
                .padding(.vertical, adaptive.visual(12))
            }
            .font(.subheadline)
            .textCase(nil)
            .scrollDismissesKeyboard(.interactively)
            .modifier(PlayerSheetBackground())
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .prepareObserved(trackOptions, input: work.id) { [work] in
                Self.prepareTracks(for: work)
            }
            .styledNavigationTitle("补录收听时长")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        focusedField = nil
                        confirmsSave = true
                    } label: { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("保存")
                        .disabled(confirmedDay == nil || draft == nil)
                }
            }
            .alert("保存补录？", isPresented: $confirmsSave, presenting: draft) { entry in
                Button("取消", role: .cancel) {}
                Button("确认保存") { save(entry) }
            } message: { _ in
                let date = date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
                let total = ListeningStatistics.time(projected ?? current)
                let allocation = selectedTrack?.label ?? (trackID == nil ? "整部作品" : "原音轨当前不可选")
                Text("归属 · \(allocation)\n\(date) · 当天总时长 \(total) · 变化 \(change.map(changeLabel) ?? "—")")
            }
        }
    }

    private var durationSection: some View {
        fieldGroup("收听时长") {
            Picker("记录方式", selection: $mode) {
                ForEach(ManualListeningMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, adaptive.visual(4))
            numberRow("小时", text: $hours, field: .hours)
            rowDivider
            numberRow("分钟", text: $minutes, field: .minutes)
        }
    }

    private var dateSection: some View {
        fieldGroup("收听日期") {
            HStack(spacing: adaptive.visual(12)) {
                DatePicker("收听日期", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .environment(\.calendar, ListeningHistory.calendar)
                    .labelsHidden()
                Spacer(minLength: 0)
                Button(selectedDay == ListeningHistory.key(date) ? "已确认日期" : "确认日期") {
                    focusedField = nil
                    selectedDay = ListeningHistory.key(date)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(selectedDay == ListeningHistory.key(date))
            }
            .frame(minHeight: 44)
        }
    }

    private func trackSection(_ availableTracks: [TrackOption], selectedTrack: TrackOption?,
                              total: Double, change: Double?) -> some View {
        fieldGroup {
            Button {
                focusedField = nil
                showsTracks.toggle()
            } label: {
                LabeledContent("归属") {
                    HStack(spacing: adaptive.visual(6)) {
                        if let selectedTrack {
                            trackLabel(selectedTrack)
                        } else {
                            Text(trackID == nil ? "整部作品" : "原音轨当前不可选")
                        }
                        Image(systemName: showsTracks ? "chevron.up" : "chevron.down")
                            .font(.caption)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(theme.palette.secondaryText)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(showsTracks ? "收起曲目列表" : "展开曲目列表")
            if showsTracks {
                rowDivider
                trackRow(nil)
                ForEach(availableTracks) { track in
                    rowDivider
                    trackRow(track)
                }
            }
            rowDivider
            LabeledContent("当天收听时长", value: ListeningStatistics.time(total))
                .monospacedDigit()
                .frame(minHeight: 44)
            LabeledContent("变化", value: change.map(changeLabel) ?? "—")
                .monospacedDigit()
                .foregroundStyle(theme.palette.secondaryText)
                .frame(minHeight: 44)
        }
    }

    private func changeLabel(_ seconds: Double) -> String {
        if abs(seconds) < 0.001 { return "无变化" }
        return (seconds > 0 ? "+" : "−") + ListeningStatistics.time(abs(seconds))
    }

    private func trackLabel(_ track: TrackOption) -> some View {
        HStack(spacing: adaptive.visual(8)) {
            Text(track.title)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if !track.format.isEmpty {
                Text(track.format)
                    .font(.caption)
                    .foregroundStyle(theme.palette.secondaryText)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func trackRow(_ track: TrackOption?) -> some View {
        let selected = trackID == track?.id
        return Button {
            trackID = track?.id
            showsTracks = false
        } label: {
            HStack(spacing: adaptive.visual(8)) {
                if let track { trackLabel(track) }
                else { Text("整部作品") }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .accessibilityHidden(true)
            }
            .padding(.vertical, adaptive.visual(8))
            .frame(minHeight: AppLayout.interactionHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rowDivider: some View {
        Rectangle().fill(theme.palette.border).frame(height: 1)
            .padding(.horizontal, adaptive.visual(12) - 16)
            .accessibilityHidden(true)
    }

    private var historySection: some View {
        fieldGroup("已有补录") {
            ForEach(entries.reversed()) { entry in
                Button {
                    edit(entry)
                } label: {
                    LabeledContent {
                        Image(systemName: entry.id == editingID ? "checkmark" : "pencil")
                            .foregroundStyle(theme.palette.secondaryText)
                            .accessibilityHidden(true)
                    } label: {
                        VStack(alignment: .leading, spacing: adaptive.visual(3)) {
                            Text((entry.adjustmentMode?.rawValue ?? ManualListeningMode.add.rawValue)
                                 + " " + ListeningStatistics.time(Double(entry.minutes) * 60))
                            Text(entry.day ?? "待补日期")
                                .font(.caption)
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(entry.id == editingID ? .isSelected : [])
            }
        }
    }

    private func fieldGroup<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: adaptive.visual(4), content: content)
                .padding(.horizontal, 16)
                .padding(.vertical, adaptive.visual(6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(rowFill, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
        }
    }

    private func numberRow(_ label: String, text: Binding<String>, field: DurationField) -> some View {
        LabeledContent(label) {
            TextField("0", text: text)
                .keyboardType(.numberPad)
                .focused($focusedField, equals: field)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minWidth: 60, idealWidth: 80, maxWidth: 96)
                .accessibilityLabel(label)
        }
        .frame(minHeight: 44)
    }

    private func save(_ draft: ManualListeningEntry) {
        do {
            try WorkListeningStore.saveManual(draft, for: work, in: context)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func edit(_ entry: ManualListeningEntry) {
        focusedField = nil
        editingID = entry.id
        mode = entry.adjustmentMode ?? .add
        hours = String(entry.minutes / 60)
        minutes = String(entry.minutes % 60)
        trackID = entry.trackID
        selectedDay = entry.day
        date = entry.day.flatMap { ListeningHistory.date($0) } ?? .now
        showsTracks = false
        error = nil
    }
}
