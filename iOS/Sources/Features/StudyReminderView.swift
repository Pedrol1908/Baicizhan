import SwiftUI
import UIKit

struct StudyReminderView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.pocketFull) private var pocket
    @State private var reminder = StudyReminder(scheduler: SystemReminderScheduler())
    @State private var draft: Date?

    private var selection: Date {
        if let draft { return draft }
        let saved = reminder.scheduled
        return Calendar.current.date(bySettingHour: saved?.hour ?? 20, minute: saved?.minute ?? 0,
                                     second: 0, of: .now) ?? .now
    }

    var body: some View {
        Form {
            Section {
                if !reminder.loaded {
                    ProgressView("读取提醒设置…")
                } else {
                    LabeledContent("当前状态", value: status)
                        .accessibilityIdentifier("reminder.status")
                    if reminder.blocked {
                        Text("系统通知权限已关闭。允许通知后，返回此处确认提醒时间。")
                            .foregroundStyle(.secondary)
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            Link("前往通知设置", destination: url)
                        }
                    } else {
                        DatePicker("提醒时间", selection: Binding(
                            get: { selection }, set: { draft = $0 }
                        ), displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .accessibilityIdentifier("reminder.time")
                        Button(reminder.scheduled == nil ? "开启每日提醒" : "保存时间") {
                            let time = ReminderTime(selection)
                            Task {
                                if await reminder.save(time) { draft = nil }
                            }
                        }
                        .accessibilityIdentifier("reminder.save")
                        .disabled(reminder.scheduled == ReminderTime(selection))
                    }
                    if let error = reminder.error {
                        Text(error).foregroundStyle(.secondary)
                    }
                    if reminder.scheduled != nil {
                        Button("关闭每日提醒", role: .destructive) {
                            reminder.disable()
                            draft = nil
                        }
                        .accessibilityIdentifier("reminder.disable")
                    }
                }
            } footer: {
                Text("按设备当地时间每天提醒一次。提醒保存在此设备，切换账号后仍然有效。通知里不显示账号和学习记录。")
            }
            .disabled(reminder.busy)
            if pocket { LiveProgressControls() }
        }
        .navigationTitle(pocket ? "提醒与锁屏" : "每日学习提醒")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase) {
            if phase == .active { await reminder.refresh() }
        }
    }

    private var status: String {
        if reminder.blocked { return "通知权限已关闭" }
        if let time = reminder.scheduled { return "每天 \(time.label)" }
        return "未开启"
    }
}
