import SwiftUI

extension ScheduleFrequency {
  var title: LocalizedStringKey {
    switch self {
    case .interval: "At Intervals"
    case .daily: "Daily"
    case .weekly: "Weekly"
    case .monthly: "Monthly"
    case .customDate: "Once"
    }
  }
}

extension NativeSchedule {
  var resultMessage: String.LocalizationValue {
    switch lastResult {
    case "success": "Sync Complete"
    case "skipped_viewing_snapshot": "Skipped While Viewing History"
    case "skipped_no_account": "Account Unavailable"
    case "skipped_no_cookie": "Sign In Again"
    case "expired": "Background Time Expired"
    case "interrupted": "Interrupted"
    case "stopped": "Sync Stopped"
    default: "Sync Failed"
    }
  }

  func validationMessage(accounts: [NativePerson], now: Date) -> LocalizedStringKey? {
    guard enabled else { return nil }
    if let accountId, !accounts.contains(where: { $0.id == accountId }) {
      return "Select an available account."
    }
    if accounts.isEmpty { return "Sign in before scheduling a sync." }
    switch frequency {
    case .customDate where (customDateMs.map(Self.date) ?? .distantPast) <= now:
      return "Choose a date and time in the future."
    case .weekly where weekdays.isEmpty:
      return "Select at least one day."
    case .interval where !(15...10080).contains(intervalMinutes):
      return "Choose an interval between 15 minutes and 7 days."
    default: return nil
    }
  }
}

@available(iOS 26.0, *)
struct ScheduleLink: View {
  @ObservedObject var controller: ScheduleCoordinator

  var body: some View {
    NavigationLink {
      SchedulePreferences(controller: controller)
    } label: {
      LabeledContent {
        if let schedule = controller.current {
          Text(schedule.enabled ? schedule.frequency.title : "Off")
        }
      } label: {
        Label("Scheduled Sync", systemImage: "clock")
      }
    }
  }
}

@available(iOS 26.0, *)
struct SchedulePreferences: View {
  @ObservedObject var controller: ScheduleCoordinator

  var body: some View {
    Group {
      if let current = controller.current {
        ScheduleEditor(controller: controller, draft: current, notify: controller.notifyOnFinish)
      } else if controller.loadFailed {
        AppFailure(title: "Couldn’t Load Settings") { Task { await controller.load() } }
      } else {
        ProgressView()
      }
    }
    .appPage(Text("Scheduled Sync"))
  }
}

@available(iOS 26.0, *)
private struct ScheduleEditor: View {
  @ObservedObject var controller: ScheduleCoordinator
  @State var draft: NativeSchedule
  @State var notify: Bool
  @State private var requesting = false
  @State private var denied = false
  @State private var failure: String?
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss

  private var accounts: [NativePerson] { store.snapshot?.accounts ?? [] }
  private var disabled: Bool { store.isBusy || store.isSyncing || requesting || controller.saving || controller.running }

  var body: some View {
    AppForm {
      Section {
        Toggle("Scheduled Sync", isOn: $draft.enabled)
      } footer: {
        Text("iOS may delay background sync. When you reopen Autonitor, it checks for a missed sync and runs it once.")
      }

      if draft.enabled {
        Section {
          Picker("Account", selection: $draft.accountId) {
            Text("Current Account").tag(String?.none)
            ForEach(accounts) { account in
              Text(verbatim: account.accountLabel).tag(Optional(account.id))
            }
            if let id = draft.accountId, !accounts.contains(where: { $0.id == id }) {
              Text("Account Unavailable").tag(Optional(id))
            }
          }
          Picker("Repeat", selection: $draft.frequency) {
            ForEach(ScheduleFrequency.allCases, id: \.self) { option in
              Text(option.title).tag(option)
            }
          }
          .onChange(of: draft.frequency) { prepareDate() }
          timing
        } footer: {
          if draft.frequency == .monthly && draft.dayOfMonth > 28 {
            Text("Shorter months use their last day.")
          } else if draft.frequency == .interval {
            Text("Choose an interval between 15 minutes and 7 days.")
          }
        }

        if draft.frequency == .weekly { weekdays }
        Section {
          Toggle("Notify When Finished", isOn: Binding(
            get: { notify },
            set: { enabled in
              guard enabled else { notify = false; return }
              requesting = true
              Task {
                notify = await controller.requestNotifications()
                denied = !notify
                requesting = false
              }
            }
          ))
          if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
            Link("Allow Notifications in Settings", destination: settings)
          }
        } footer: {
          Text("Get the result on this device when a scheduled sync finishes in the background.")
        }
        if let message = draft.validationMessage(accounts: accounts, now: Date()) {
          Section { Text(message).foregroundStyle(AppStyle.failure) }
        }
      }

      if let saved = controller.current {
        if saved.nextDate != nil || saved.lastRunMs != nil || controller.running {
          Section("Saved Schedule") {
            if let date = saved.nextDate {
              LabeledContent("Next Sync") {
                Text(date, format: .dateTime.month().day().hour().minute())
              }
            }
            if let stamp = saved.lastRunMs {
              LabeledContent("Last Attempt") {
                Text(NativeSchedule.date(stamp), format: .dateTime.month().day().hour().minute())
              }
            }
            if controller.running {
              ProgressView("Syncing…")
            } else if saved.lastResult != nil {
              LabeledContent("Last Result") { Text(verbatim: store.language.localized(saved.resultMessage)) }
            }
          }
        }
        if saved.enabled && controller.unavailable {
          Section {
            Text("Background scheduling is unavailable. Autonitor will check again in the foreground.")
            Button("Retry") { Task { await controller.load() } }
          }
        }
      }
    }
    .onChange(of: draft.enabled) { prepareDate() }
    .onChange(of: controller.current) { old, new in
      if let new, draft == old { draft = new }
    }
    .disabled(disabled)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          Task {
            do {
              try await controller.save(draft, notify: notify)
              if controller.unavailable, let saved = controller.current { draft = saved }
              else { dismiss() }
            } catch {
              failure = store.language.localized("Couldn’t save this schedule. Check the account and time.")
            }
          }
        }
        .disabled(disabled || (draft == controller.current && notify == controller.notifyOnFinish) ||
                  draft.validationMessage(accounts: accounts, now: Date()) != nil)
      }
    }
    .appRequestAlert($failure)
  }

  @ViewBuilder private var timing: some View {
    switch draft.frequency {
    case .interval:
      Picker("Hours", selection: Binding(
        get: { draft.intervalMinutes / 60 },
        set: { draft.intervalMinutes = min(10080, $0 * 60 + draft.intervalMinutes % 60) }
      )) {
        ForEach(0...168, id: \.self) { Text($0, format: .number).tag(Int64($0)) }
      }
      .pickerStyle(.navigationLink)
      Picker("Minutes", selection: Binding(
        get: { draft.intervalMinutes % 60 },
        set: { draft.intervalMinutes = draft.intervalMinutes / 60 * 60 + $0 }
      )) {
        ForEach(0..<60, id: \.self) { Text($0, format: .number).tag(Int64($0)) }
      }
      .pickerStyle(.navigationLink)
      .disabled(draft.intervalMinutes == 10080)
    case .customDate:
      DatePicker("Date and Time", selection: Binding(
        get: { draft.customDateMs.map(NativeSchedule.date) ?? Date() },
        set: { draft.customDateMs = Int64($0.timeIntervalSince1970 * 1000) }
      ), displayedComponents: [.date, .hourAndMinute])
    default:
      if draft.frequency == .monthly {
        Picker("Day of Month", selection: $draft.dayOfMonth) {
          ForEach(1...31, id: \.self) { Text($0, format: .number).tag(Int64($0)) }
        }
      }
      DatePicker("Time", selection: Binding(
        get: {
          Calendar.current.date(from: DateComponents(hour: Int(draft.hour), minute: Int(draft.minute))) ?? Date()
        },
        set: {
          let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
          draft.hour = Int64(parts.hour ?? 0)
          draft.minute = Int64(parts.minute ?? 0)
        }
      ), displayedComponents: .hourAndMinute)
    }
  }

  private var weekdays: some View {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = store.language.locale
    let labels = calendar.standaloneWeekdaySymbols
    return Section("Days of the Week") {
      ForEach(1...7, id: \.self) { index in
        let day = Int64(index)
        let selected = draft.weekdays.contains(day)
        Button {
          if selected { draft.weekdays.removeAll { $0 == day } }
          else { draft.weekdays.append(day); draft.weekdays.sort() }
        } label: {
          HStack {
            Text(verbatim: labels[index % 7]).foregroundStyle(.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }

  private func prepareDate() {
    guard draft.enabled, draft.frequency == .customDate,
          (draft.customDateMs.map(NativeSchedule.date) ?? .distantPast) <= Date() else { return }
    draft.customDateMs = (Int64(Date().timeIntervalSince1970 / 60) + 60) * 60000
  }
}
