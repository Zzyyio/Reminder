import SwiftUI
import EventKit

struct Item: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    let timed: Bool
    let writable: Bool
    static func deadlineHue(seconds:TimeInterval) -> Double {
        // A continuous HSV arc from red (0°) through yellow to green (120°).
        let days = seconds / 86400
        return min(1,max(0,(days - 1) / 6)) / 3
    }
    func deadlineColor(at now:Date) -> Color {
        guard let due else { return .gray }
        let hue = Self.deadlineHue(seconds:due.timeIntervalSince(now))
        return Color(hue:hue,saturation:0.76,brightness:0.97)
    }
    func label(_ now: Date) -> String {
        guard let due else { return "" }
        let cal = Calendar.current
        let time = String(format:"%02d:%02d",cal.component(.hour,from:due),cal.component(.minute,from:due))
        if cal.isDate(now, inSameDayAs:due) { return timed ? time : "今天" }
        let tomorrow = cal.date(byAdding:.day,value:1,to:now)!
        let day = cal.isDate(tomorrow,inSameDayAs:due) ? "明天" : "\(cal.component(.month,from:due))/\(cal.component(.day,from:due))"
        return timed ? day + " " + time : day
    }
    static func earlier(_ a:Item,_ b:Item) -> Bool {
        let x = a.due ?? .distantFuture, y = b.due ?? .distantFuture
        return x == y ? (a.title,a.id) < (b.title,b.id) : x < y
    }
}

@MainActor final class Store: NSObject, ObservableObject {
    @Published var useEvents = !UserDefaults.standard.bool(forKey:"remindersOnly") {
        didSet { UserDefaults.standard.set(!useEvents,forKey:"remindersOnly") }
    }
    var calendars:[EKCalendar] {
        db.calendars(for:.event).filter { $0.allowsContentModifications && !$0.isSubscribed }
    }
    var selected:EKCalendar? {
        let options = calendars
        if let id = UserDefaults.standard.string(forKey:"eventCalendar") {
            return options.first { $0.calendarIdentifier == id }
        }
        return options.first { $0.title == "个人" && $0.source.sourceType == .calDAV }
            ?? options.first { $0.title == "个人" }
    }
    private let db = EKEventStore()
    @Published var items = [Item]()
    @Published var allowed = false
    @Published var error: String?
    @Published var finishing = Set<String>()
    @Published var now = Date()
    private var generation = 0
    private var pending: Task<Void,Never>?
    func start() {
        NotificationCenter.default.addObserver(self, selector:#selector(changed), name:.EKEventStoreChanged, object:db)
        refresh()
    }
    @objc func changed() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for:.milliseconds(260))
            if !Task.isCancelled { refresh() }
        }
    }
    func authorize() {
        if EKEventStore.authorizationStatus(for:useEvents ? .event : .reminder) == .notDetermined {
            Task {
                do {
                    if useEvents { _ = try await db.requestFullAccessToEvents() }
                    else { _ = try await db.requestFullAccessToReminders() }
                }
                catch { self.error = error.localizedDescription }
                refresh()
            }
        } else {
            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_\(useEvents ? "Calendars" : "Reminders")")!)
        }
    }
    func refresh() {
        now = Date()
        generation += 1
        let version = generation
        allowed = EKEventStore.authorizationStatus(for:useEvents ? .event : .reminder) == .fullAccess
        guard allowed else { items = []; return }
        if useEvents { loadEvents(); return }
        items.removeAll { $0.id.hasPrefix("event:") }
        db.fetchReminders(matching:db.predicateForIncompleteReminders(withDueDateStarting:nil, ending:nil, calendars:nil)) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.generation == version else { return }
                guard let result else { self.error = "读取失败，请重试"; return }
                let list = result.filter { !$0.isCompleted }.map { r in
                    let c = r.dueDateComponents
                    let due = c.flatMap { ($0.calendar ?? Calendar.current).date(from:$0) }
                    return Item(id:r.calendarItemIdentifier,title:r.title ?? "",due:due,timed:c?.hour != nil,writable:r.calendar.allowsContentModifications)
                }.sorted(by:Item.earlier)
                if self.items != list { self.items = list }
            }
        }
    }
    static let confirmationDuration = 0.32
    func complete(_ item:Item) {
        guard finishing.insert(item.id).inserted else { return }
        Task {
            try? await Task.sleep(for:.seconds(Self.confirmationDuration))
            defer {
                // Start the list transition before refreshing EventKit.
                finishing.remove(item.id)
                changed()
            }
            if item.id.hasPrefix("event:") {
                if useEvents { finishEvent(item) }
                return
            }
            guard !useEvents, let r = db.calendarItem(withIdentifier:item.id) as? EKReminder, !r.isCompleted else { return }
            r.isCompleted = true
            do {
                try db.save(r,commit:true)
                items.removeAll { $0.id == item.id }
            } catch {
                _ = r.refresh()
                self.error = error.localizedDescription
            }
        }
    }
    func add(_ title:String, date:Date) -> Bool {
        if useEvents { return newEvent(title,date) }
        guard let target = db.defaultCalendarForNewReminders(), target.allowsContentModifications else {
            error = "请先设置可写的默认提醒列表"; return false
        }
        let r = EKReminder(eventStore:db)
        r.calendar = target
        r.title = title
        r.dueDateComponents = Calendar.current.dateComponents([.calendar,.year,.month,.day,.hour,.minute],from:date)
        r.addAlarm(EKAlarm(absoluteDate:r.dueDateComponents!.date ?? date))
        do { try db.save(r,commit:true); refresh(); return true }
        catch { self.error = error.localizedDescription; return false }
    }
}

extension Store {
    static func isTask(title:String, alarm:Bool, invited:Bool, repeating:Bool) -> Bool {
        let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        return !invited && !repeating && !name.isEmpty &&
            !["✓","✔","✅","☑"].contains(where:name.hasPrefix) &&
            (alarm || name.hasPrefix("【待办】") || name.hasPrefix("[待办]"))
    }
    private func matches(_ event:EKEvent) -> Bool {
        guard event.status != .canceled, !event.isDetached else { return false }
        let alarm = event.alarms?.contains { a in
            if let date = a.absoluteDate { return abs(date.timeIntervalSince(event.startDate)) < 1 }
            return a.relativeOffset == 0
        } ?? false
        return Self.isTask(title:event.title ?? "",alarm:alarm,invited:event.hasAttendees,repeating:event.hasRecurrenceRules)
    }
    private func loadEvents() {
        guard let cal = selected else { items = []; error = "请右键选择日历"; return }
        let day = Calendar.current.startOfDay(for:now)
        let start = Calendar.current.date(byAdding:.day,value:-30,to:day)!
        let end = Calendar.current.date(byAdding:.day,value:366,to:day)!
        let query = db.predicateForEvents(withStart:start,end:end,calendars:[cal])
        let result = db.events(matching:query).filter(matches).map { event in
            Item(id:"event:" + event.calendarItemIdentifier,title:event.title ?? "",
                 due:event.startDate,timed:!event.isAllDay,
                 writable:cal.allowsContentModifications)
        }.sorted(by:Item.earlier)
        if items != result { items = result }
    }
    private func finishEvent(_ item:Item) {
        guard let e = db.calendarItem(withIdentifier:String(item.id.dropFirst(6))) as? EKEvent,
              e.calendar.calendarIdentifier == selected?.calendarIdentifier,
              e.title == item.title, e.startDate == item.due, matches(e) else { return }
        e.title = "✓ " + item.title
        do {
            try db.save(e,span:.thisEvent,commit:true)
            items.removeAll { $0.id == item.id }
        }
        catch { _ = e.refresh(); self.error = error.localizedDescription }
    }
    private func newEvent(_ title:String,_ date:Date) -> Bool {
        guard let cal = selected else { error = "请右键选择日历"; return false }
        let event = EKEvent(eventStore:db)
        event.calendar = cal
        event.title = title
        event.startDate = Calendar.current.dateInterval(of:.minute,for:date)?.start ?? date
        event.endDate = event.startDate.addingTimeInterval(300)
        event.addAlarm(EKAlarm(relativeOffset:0))
        do { try db.save(event,span:.thisEvent,commit:true); refresh(); return true }
        catch { self.error = error.localizedDescription; return false }
    }
}

enum ItemChange {
    case name(String)
    case time(Date)

    func applying(to item:Item) -> Item? {
        var title = item.title
        var due = item.due
        var timed = item.timed
        switch self {
        case .name(let value):
            title = value.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            if item.id.hasPrefix("event:") {
                guard !["✓","✔","✅","☑"].contains(where:title.hasPrefix) else { return nil }
                // Some events are identified only by this marker.
                for tag in ["【待办】","[待办]"] where item.title.hasPrefix(tag) {
                    if !title.hasPrefix("【待办】") && !title.hasPrefix("[待办]") { title = tag + title }
                }
            }
        case .time(let date):
            due = Calendar.current.dateInterval(of:.minute,for:date)?.start ?? date
            timed = true
        }
        return Item(id:item.id,title:title,due:due,timed:timed,writable:item.writable)
    }
}

extension Store {
    private func shiftAlarms(_ record:EKCalendarItem,from previous:Date?,to next:Date) {
        guard let previous, let alarms = record.alarms else { return }
        let delta = next.timeIntervalSince(previous)
        let moved = alarms.map { alarm -> EKAlarm in
            guard let date = alarm.absoluteDate, let copy = alarm.copy() as? EKAlarm else { return alarm }
            copy.absoluteDate = date.addingTimeInterval(delta)
            return copy
        }
        if alarms.contains(where:{ $0.absoluteDate != nil }) { record.alarms = moved }
    }

    @discardableResult
    func update(_ original:Item, change:ItemChange) -> Bool {
        guard original.writable, allowed, !finishing.contains(original.id),
              items.contains(original), original.id.hasPrefix("event:") == useEvents else {
            error = "事项已变更，请重新打开"; return false
        }
        guard let revised = change.applying(to:original) else {
            error = "请输入有效的事项名称"; return false
        }
        if revised == original { return true }
        let conflict = "事项已变更，请刷新后重试"
        if useEvents {
            guard let event = db.calendarItem(withIdentifier:String(original.id.dropFirst(6))) as? EKEvent,
                  event.calendar.calendarIdentifier == selected?.calendarIdentifier,
                  event.calendar.allowsContentModifications, matches(event),
                  event.title == original.title, event.startDate == original.due,
                  event.isAllDay == !original.timed else { error = conflict; return false }
            switch change {
            case .name: event.title = revised.title
            case .time:
                guard let date = revised.due else { return false }
                let start = event.startDate!
                let duration = event.endDate.timeIntervalSince(start)
                if event.isAllDay { event.isAllDay = false }
                event.startDate = date
                event.endDate = date.addingTimeInterval(duration)
                shiftAlarms(event,from:start,to:date)
            }
            do { try db.save(event,span:.thisEvent,commit:true) }
            catch { _ = event.refresh(); self.error = error.localizedDescription; return false }
        } else {
            guard let reminder = db.calendarItem(withIdentifier:original.id) as? EKReminder,
                  reminder.calendar.allowsContentModifications, !reminder.isCompleted,
                  reminder.title == original.title else { error = conflict; return false }
            let components = reminder.dueDateComponents
            let old = components.flatMap { ($0.calendar ?? Calendar.current).date(from:$0) }
            guard old == original.due, (components?.hour != nil) == original.timed else {
                error = conflict; return false
            }
            switch change {
            case .name: reminder.title = revised.title
            case .time:
                guard let date = revised.due else { return false }
                var cal = components?.calendar ?? Calendar.current
                if let zone = components?.timeZone { cal.timeZone = zone }
                var due = cal.dateComponents([.calendar,.year,.month,.day,.hour,.minute],from:date)
                due.timeZone = components?.timeZone
                reminder.dueDateComponents = due
                shiftAlarms(reminder,from:old,to:date)
            }
            do { try db.save(reminder,commit:true) }
            catch { _ = reminder.refresh(); self.error = error.localizedDescription; return false }
        }
        error = nil
        items = items.map { $0.id == original.id ? revised : $0 }.sorted(by:Item.earlier)
        refresh()
        return true
    }
}
