import SwiftUI
import UserNotifications
import LeoUI

struct ReminderSettings: View {
    @EnvironmentObject private var store: MemoStore
    @AppStorage("memo.reminder.enabled") private var enabled = false
    @AppStorage("memo.reminder.minutes") private var minutes = 1200
    @State private var busy = false
    private let requestID = "memo.review.daily"

    var body: some View {
        MacSettingsCard(T("提醒时间"), surface: MemoTheme.surface) {
            MacSettingRow(T("复习推送")) {
                DatePicker("", selection: Binding(get: {
                    Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
                }, set: { date in
                    let cal = Calendar.current
                    let value = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
                    if enabled { schedule(value) } else { minutes = value }
                }), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Toggle(T("复习推送"), isOn: Binding(get: { enabled }, set: { on in
                    if on { schedule(minutes) }
                    else {
                        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID])
                        enabled = false
                    }
                })).toggleStyle(.switch).labelsHidden()
            }.disabled(busy)
        }.onAppear { if enabled { schedule(minutes) } }
    }

    private func schedule(_ value: Int) {
        guard !busy else { return }
        busy = true
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                guard granted else {
                    center.removePendingNotificationRequests(withIdentifiers: [self.requestID])
                    self.enabled = false
                    self.store.message = T("请在系统设置中允许 LeoMemo 发送通知。")
                    self.busy = false
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "LeoMemo"
                content.body = T("该复习今天的卡片了")
                content.sound = .default
                let components = DateComponents(hour: value / 60, minute: value % 60)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                let request = UNNotificationRequest(identifier: self.requestID, content: content, trigger: trigger)
                center.add(request) { addError in
                    DispatchQueue.main.async {
                        if let addError = addError {
                            print("LeoMemo reminder schedule failed: \(addError)")
                            self.store.message = T("无法设置提醒")
                        } else {
                            self.enabled = true
                            self.minutes = value
                        }
                        self.busy = false
                    }
                }
            }
        }
    }
}
