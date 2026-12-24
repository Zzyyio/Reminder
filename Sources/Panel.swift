import SwiftUI

let bounce = Animation.spring(response:0.31,dampingFraction:0.78,blendDuration:0.08)
let flow = Animation.spring(response:0.37,dampingFraction:0.86,blendDuration:0.1)
// Coordinates are relative to the top centre, increasing downwards.
// Only a layout contraction can create a temporary return path.
struct PanelPointer {
    private var previousHeight: CGFloat = 0
    private var anchor: CGPoint?
    private var wasDown = false

    mutating func recordFooterChange(height:CGFloat) {
        previousHeight = height
    }

    mutating func update(x:CGFloat, y:CGFloat, height:CGFloat, mouseDown:Bool) -> Bool {
        let newClick = mouseDown && !wasDown
        defer {
            previousHeight = height
            wasDown = mouseDown
        }
        guard abs(x) <= 172, y > height, !newClick else {
            anchor = nil
            return false
        }
        if anchor == nil && y <= previousHeight {
            anchor = CGPoint(x:x,y:y)
        }
        guard let origin = anchor else { return false }
        // Allow small hand tremors and diagonal motion back toward the list.
        let upward = max(0,origin.y-y)
        if y > origin.y + 6 || abs(x-origin.x) > 8 + upward * 2 {
            anchor = nil
            return false
        }
        return true
    }
}

@MainActor final class StateModel: ObservableObject {
    @Published var open = false
    @Published var target:EditTarget? {
        didSet {
            if oldValue?.field == .time && target?.field != .time {
                returnUntil = ProcessInfo.processInfo.systemUptime + 0.45
            }
        }
    }
    @Published var editing = false {
        didSet { if !editing { calendarPresented = false } }
    }
    @Published var calendarPresented = false {
        didSet {
            if oldValue && !calendarPresented { returnUntil = ProcessInfo.processInfo.systemUptime + 0.45 }
        }
    }
    private var returnUntil:TimeInterval = 0
    var choosingDate:Bool {
        calendarPresented || target?.field == .time || ProcessInfo.processInfo.systemUptime < returnUntil
    }
    static func selectDay(_ day:Date,keepingTime time:Date) -> Date {
        let cal = Calendar.current
        return cal.date(bySettingHour:cal.component(.hour,from:time),
                        minute:cal.component(.minute,from:time),second:0,of:day) ?? day
    }
    @Published var notch: CGFloat = 32
    @Published var width: CGFloat = 200
    var focus: ()->Void = {}
    @Published var bottom = false
    var footer: CGFloat { editing ? 53 : (bottom ? 48 : 9) }
    func footerHeight(_ store:Store) -> CGFloat {
        if store.allowed && store.items.isEmpty && !editing { return 48 }
        return footer
    }
    func trackBottom(_ store:Store, dx:CGFloat, dy:CGFloat) {
        let edge = height(store) - footer
        let next = open && store.allowed && !store.items.isEmpty && !editing && dx <= 172 &&
            dy >= edge - (bottom ? 10 : 4) && dy <= edge + (bottom ? 48 : 13)
        if next != bottom { bottom = next }
    }
    func height(_ store:Store) -> CGFloat {
        let rows = store.allowed ? min(7,store.items.count) : 1
        return notch + 10 + CGFloat(rows) * 44 + footerHeight(store) + (store.error == nil ? 0 : 40)
    }
}
struct Pop: ViewModifier {
    let show:Bool
    var up = false
    func body(content: Content) -> some View {
        content.scaleEffect(show ? 1 : 0.48)
            .offset(x:show || up ? 0 : 12, y:show || !up ? 0 : 12)
            .opacity(show ? 1 : 0).allowsHitTesting(show)
            .animation(bounce,value:show)
    }
}
let islandGreen = Color(red:0.24,green:0.91,blue:0.52)

struct HoldBorder: Shape {
    func path(in rect:CGRect) -> Path {
        let box = rect.insetBy(dx:1,dy:1)
        let r = min(13,box.height/2,box.width/2)
        let a = CGPoint(x:box.maxX,y:box.minY)
        let b = CGPoint(x:box.maxX,y:box.maxY)
        let c = CGPoint(x:box.minX,y:box.maxY)
        let d = CGPoint(x:box.minX,y:box.minY)
        var path = Path()
        path.move(to:CGPoint(x:box.midX,y:box.minY))
        for (corner,next) in [(a,b),(b,c),(c,d),(d,a)] {
            path.addArc(tangent1End:corner,tangent2End:next,radius:r)
        }
        path.closeSubpath()
        return path
    }
}

struct HoldAppearance: ViewModifier {
    let hover:Bool
    let progress:CGFloat
    let done:Bool
    func body(content:Content) -> some View {
        content
            .compositingGroup()
            .blur(radius:done ? 4 : 0)
            .drawingGroup()
            .opacity(done ? 0.36 : 1)
            .animation(.easeOut(duration:0.13),value:done)
            .background(Color.white.opacity(hover ? 0.065 : 0),in:RoundedRectangle(cornerRadius:14))
            .overlay {
                HoldBorder().stroke(.white.opacity(hover ? 0.32 : 0),lineWidth:hover ? 1.7 : 0.5)
                    .animation(bounce,value:hover)
            }
            .overlay {
                HoldBorder().trim(from:0,to:done ? 1 : progress)
                    .stroke(islandGreen,style:StrokeStyle(lineWidth:2,lineCap:.round))
            }
            .overlay {
                Image(systemName:"checkmark").font(.system(size:21,weight:.bold))
                    .foregroundStyle(islandGreen)
                    .scaleEffect(done ? 1 : 0.54).opacity(done ? 1 : 0)
                    .animation(.spring(response:0.22,dampingFraction:0.77),value:done)
                    .accessibilityHidden(true)
            }
    }
}

enum EditField { case name, time }

struct EditTarget {
    let original:Item
    let field:EditField
}

struct RowHits {
    var name = CGRect.zero
    var time = CGRect.zero
    func target(at p:CGPoint) -> EditField? {
        if time.contains(p) { return .time }
        if name.contains(p) { return .name }
        return nil
    }
    static let clickLimit:TimeInterval = 0.32
    func holdDelay(at point:CGPoint) -> TimeInterval {
        target(at:point) == nil ? 0.12 : Self.clickLimit
    }
    func click(from start:CGPoint,to end:CGPoint,seconds:TimeInterval) -> EditField? {
        guard seconds < Self.clickLimit, hypot(start.x-end.x,start.y-end.y) < 6,
              target(at:start) == target(at:end) else { return nil }
        return target(at:start)
    }
}

struct DateEditor: View {
    @Binding var date:Date
    let confirm:()->Void
    let cancel:()->Void
    var body: some View {
        VStack(spacing:8) {
            DatePicker("",selection:Binding(get:{ date },set:{ day in
                date = StateModel.selectDay(day,keepingTime:date)
            }),displayedComponents:.date)
                .labelsHidden().datePickerStyle(.graphical)
            HStack {
                DatePicker("",selection:$date,displayedComponents:.hourAndMinute)
                    .labelsHidden().datePickerStyle(.field)
                Spacer()
                Button(action:confirm) {
                    Image(systemName:"checkmark.circle.fill")
                        .font(.title2).foregroundStyle(islandGreen)
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction).accessibilityLabel("确定时间")
            }
        }.padding(12).fixedSize().onExitCommand(perform:cancel)
    }
}

struct TaskLine: View {
    @ObservedObject var store:Store
    @ObservedObject var state:StateModel
    let item:Item
    @State private var hover = false
    @State private var hot:EditField?
    @State private var hits = RowHits()
    @State private var draftTitle = ""
    @State private var draftTime = Date()
    @FocusState private var typing:Bool
    @GestureState private var pressing = false
    @State private var progress:CGFloat = 0
    @State private var pending:Task<Void,Never>?
    @State private var blocked = false
    @State private var started:Date?
    static let duration = 0.8

    private var target:EditTarget? {
        state.target?.original.id == item.id ? state.target : nil
    }
    private var done:Bool { store.finishing.contains(item.id) }
    private var canEdit:Bool { item.writable && !done && !state.editing }
    private func edit(_ field:EditField) {
        guard canEdit else { return }
        draftTitle = item.title
        draftTime = item.due ?? Date().addingTimeInterval(3600)
        hot = nil
        state.focus()
        state.target = EditTarget(original:item,field:field)
    }
    private func dismiss() {
        if target != nil { state.target = nil }
    }
    private func save(_ change:ItemChange) {
        guard let original = target?.original else { return }
        if store.update(original,change:change) { dismiss() }
    }
    private func cancel() {
        pending?.cancel()
        pending = nil
        if progress > 0 { withAnimation(.easeOut(duration:0.16)) { progress = 0 } }
    }
    private func begin(at point:CGPoint) {
        guard canEdit, pending == nil, !blocked else { return }
        state.target = nil
        let delay = hits.holdDelay(at:point)
        pending = Task { @MainActor in
            // A click must finish without ever scheduling a border animation.
            do { try await Task.sleep(for:.seconds(delay)) } catch { return }
            guard !Task.isCancelled, !blocked, NSEvent.pressedMouseButtons & 1 == 1,
                  store.items.contains(item) else { return }
            let remaining = Self.duration - delay
            withAnimation(.linear(duration:remaining)) { progress = 1 }
            do { try await Task.sleep(for:.seconds(remaining)) } catch { return }
            guard !Task.isCancelled, !blocked, NSEvent.pressedMouseButtons & 1 == 1,
                  store.items.contains(item) else { cancel(); return }
            blocked = true
            store.complete(item)
        }
    }
    private var press:some Gesture {
        DragGesture(minimumDistance:0)
            .updating($pressing) { _,active,_ in active = true }
            .onChanged { value in
                if started == nil { started = value.time }
                let p = value.location
                if p.x < 0 || p.x > 324 || p.y < 0 || p.y > 44 {
                    blocked = true
                    cancel()
                } else { begin(at:value.startLocation) }
            }
            .onEnded { value in
                let field = hits.click(from:value.startLocation,to:value.location,
                                       seconds:started.map { value.time.timeIntervalSince($0) } ?? 1)
                let tap = !blocked && pending != nil
                cancel()
                blocked = false
                started = nil
                if tap, let field { edit(field) }
            }
    }
    private func fill(_ field:EditField) -> some View {
        RoundedRectangle(cornerRadius:7)
            .fill(Color.white.opacity((hot == field && progress == 0) || target?.field == field ? 0.135 : 0))
            .animation(.easeOut(duration:0.13),value:hot)
    }
    private var line:some View {
        HStack(spacing:0) {
            Text(item.title).font(.system(size:15,weight:.medium)).lineLimit(1)
                .padding(.horizontal,5).frame(height:28)
                .background(fill(.name))
                .onGeometryChange(for:CGRect.self) { $0.frame(in:.named(item.id)) } action:{ hits.name = $0 }
            Spacer(minLength:0)
            Text(item.due == nil ? "—" : item.label(store.now))
                .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                .padding(.horizontal,5).frame(height:28)
                .background(fill(.time))
                .onGeometryChange(for:CGRect.self) { $0.frame(in:.named(item.id)) } action:{ hits.time = $0 }
            Circle().fill(item.deadlineColor(at:store.now)).frame(width:9,height:9)
                .padding(.leading,5).accessibilityHidden(true)
        }
        .padding(.leading,9).padding(.trailing,14).frame(height:42)
        .modifier(HoldAppearance(hover:hover || pressing,progress:progress,done:done))
        .frame(height:44).contentShape(Rectangle())
        .coordinateSpace(name:item.id)
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                if !hover { withAnimation(bounce) { hover = true } }
                let next = canEdit ? hits.target(at:p) : nil
                if next != hot { hot = next }
            case .ended:
                withAnimation(bounce) { hover = false }
                hot = nil
                if pending != nil { blocked = true; cancel() }
            }
        }
        .gesture(press)
        .onChange(of:pressing) { _,active in
            if !active { cancel(); blocked = false; started = nil }
        }
        .onDisappear { cancel(); hover = false; hot = nil }
        .accessibilityElement(children:.combine)
        .accessibilityAction(named:"完成") { if canEdit { store.complete(item) } }
        .accessibilityAction(named:"修改名称") { edit(.name) }
        .accessibilityAction(named:"修改时间") { edit(.time) }
        .help(item.title + (item.writable ? "" : "（只读）"))
    }
    var body:some View {
        Group {
            if target?.field == .name {
                HStack(spacing:10) {
                    TextField("事项名称",text:$draftTitle)
                        .textFieldStyle(.plain).lineLimit(1).font(.system(size:15,weight:.medium))
                        .focused($typing).onSubmit { save(.name(draftTitle)) }
                        .onExitCommand { dismiss() }
                        .onAppear { typing = true }
                    Text(item.label(store.now)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    Circle().fill(item.deadlineColor(at:store.now)).frame(width:9,height:9)
                }.padding(.horizontal,14).frame(height:42)
                    .background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
                    .frame(height:44)
            } else {
                line
            }
        }
        .popover(isPresented:Binding(get:{ target?.field == .time },set:{ visible in
            if !visible && target?.field == .time { dismiss() }
        }),arrowEdge:.bottom) {
            DateEditor(date:$draftTime,confirm:{ save(.time(draftTime)) },cancel:dismiss)
        }
    }
}
struct ScrollingTitle: View {
    let text:String
    @State private var width:CGFloat = 0
    @State private var shift:CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geo in
            let overflow = max(0,width - geo.size.width)
            Text(text).lineLimit(1).fixedSize()
                .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { width = $0 }
                .offset(x:-shift)
                .frame(height:geo.size.height)
                .task(id:overflow) {
                    shift = 0
                    guard overflow > 0, !reduceMotion else { return }
                    let seconds = max(0.6,Double(overflow)/32)
                    while !Task.isCancelled {
                        do {
                            try await Task.sleep(for:.seconds(0.75))
                            withAnimation(.linear(duration:seconds)) { shift = overflow }
                            try await Task.sleep(for:.seconds(seconds+0.75))
                            withAnimation(.linear(duration:seconds)) { shift = 0 }
                            try await Task.sleep(for:.seconds(seconds))
                        } catch { return }
                    }
                }
        }.frame(height:24).clipped()
    }
}

struct PanelView: View {
    @ObservedObject var state: StateModel
    @ObservedObject var store: Store
    @State private var title = ""
    @State private var date = Date()
    @FocusState private var typing: Bool
    private var clean: String { title.trimmingCharacters(in:.whitespacesAndNewlines) }
    func save() {
        guard state.editing, !state.calendarPresented, !clean.isEmpty, store.add(clean,date:date) else { return }
        title = ""; state.editing = false
    }
    private var draft: Item {
        Item(id:"draft",title:title,due:date,timed:true,writable:true)
    }
    var editor: some View {
        HStack(spacing:6) {
            ZStack(alignment:.leading) {
                TextField("新提醒事项",text:$title)
                    .textFieldStyle(.plain).lineLimit(1)
                    .focused($typing).onSubmit(save)
                    .opacity(typing || title.isEmpty ? 1 : 0)
                if !typing && !title.isEmpty {
                    ScrollingTitle(text:title)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .font(.system(size:15,weight:.medium))
            .frame(minWidth:0,maxWidth:.infinity,alignment:.leading)
            .clipped().contentShape(Rectangle())
            .onTapGesture { typing = true }
            Button {
                typing = false
                state.calendarPresented = true
            } label: {
                HStack(spacing:10) {
                    Text(draft.label(store.now)).monospacedDigit().foregroundStyle(.secondary)
                    Circle().fill(draft.deadlineColor(at:store.now)).frame(width:9,height:9)
                }.fixedSize()
                    .frame(height:36).contentShape(Rectangle())
            }
            .accessibilityLabel("选择日期和时间")
            .popover(isPresented:$state.calendarPresented,arrowEdge:.bottom) {
                DateEditor(date:$date,confirm:{ state.calendarPresented = false },
                           cancel:{ state.calendarPresented = false })
            }
        }
        .padding(.horizontal,14).frame(height:42)
        .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
        .frame(height:44)
        .onAppear { state.focus(); typing = true }
        .onChange(of:state.calendarPresented) { _,presented in
            guard !presented, state.editing else { return }
            DispatchQueue.main.async {
                guard state.editing, !state.calendarPresented else { return }
                state.focus()
                typing = true
            }
        }
        .onExitCommand {
            if state.calendarPresented { state.calendarPresented = false }
            else {
                title = ""
                typing = false
                state.editing = false
            }
        }
    }
    var list: some View {
        let showPlus = state.bottom || store.items.isEmpty
        return VStack(spacing:0) {
            Color.clear.frame(height:state.notch + 10)
            if !store.allowed {
                Button(store.useEvents ? "允许访问日历" : "允许访问提醒事项",action:store.authorize).frame(height:44)
            } else if !store.items.isEmpty {
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(store.items) { item in
                            TaskLine(store:store,state:state,item:item)
                                .transition(.opacity)
                        }
                    }
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .frame(height:CGFloat(min(7,store.items.count))*44)
            }
            if let error = store.error {
                Button { store.error = nil; store.refresh() } label: {
                    Text(error).lineLimit(2).foregroundStyle(.orange)
                }.frame(height:40)
            }
            if state.editing {
                editor.padding(.bottom,9).transition(.opacity.combined(with:.move(edge:.bottom)))
            } else {
                ZStack {
                    Color.clear
                    if store.allowed {
                        Capsule().fill(islandGreen)
                            .frame(width:34,height:3)
                            .scaleEffect(x:showPlus ? 0.25 : 1,y:1)
                            .opacity(showPlus ? 0 : 0.9)
                            .animation(bounce,value:showPlus)
                            .allowsHitTesting(false).accessibilityHidden(true)
                        Button {
                            if title.isEmpty { date = Date().addingTimeInterval(3600) }
                            state.target = nil
                            state.editing = true
                        } label: {
                            Image(systemName:"plus").font(.system(size:16,weight:.medium))
                                .foregroundStyle(islandGreen).frame(width:30,height:30).background(islandGreen.opacity(0.17),in:Circle())
                        }.accessibilityLabel("新建").modifier(Pop(show:showPlus,up:true))
                    }
                }.frame(maxWidth:.infinity).frame(height:state.footerHeight(store)).clipped()
            }
        }
    }
    var body: some View {
        let h = state.height(store)
        list.padding(.horizontal,10).frame(width:344,height:h,alignment:.top)
            .opacity(state.open ? 1 : 0).offset(y:state.open ? 0 : -14)
            .frame(width:state.open ? 344 : state.width,height:state.open ? h : state.notch,alignment:.top)
            .background(.black)
            .clipShape(IslandOutline(neck:state.width,inset:state.notch))
            .shadow(color:.black.opacity(state.open ? 0.32 : 0),radius:15,y:7)
            .animation(flow,value:state.open).animation(flow,value:h).animation(flow,value:store.items)
            .frame(width:400,height:560,alignment:.top)
            .buttonStyle(.plain).environment(\.colorScheme,.dark)
            .onChange(of:store.items) { _,items in
                if let target = state.target, !items.contains(target.original) { state.target = nil }
            }
            .onChange(of:state.open) { _,open in if !open { state.target = nil; state.bottom = false; state.editing = false } }
    }
}

// Leave the menu bar visible on both sides of the camera.
struct IslandOutline: Shape {
    let neck: CGFloat
    let inset: CGFloat
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let y = min(inset,h)
        let x = max(0,(w-neck)/2)
        let a = min(12,x/2,y/2)
        let b = min(15,x/2,max(0,h-y)/2)
        let r = min(24,max(0,h-y-b))
        var p = Path()
        p.move(to:.init(x:x,y:0))
        p.addLine(to:.init(x:x,y:y-a))
        p.addQuadCurve(to:.init(x:x-a,y:y),control:.init(x:x,y:y))
        p.addLine(to:.init(x:b,y:y))
        p.addQuadCurve(to:.init(x:0,y:y+b),control:.init(x:0,y:y))
        p.addLine(to:.init(x:0,y:h-r))
        p.addQuadCurve(to:.init(x:r,y:h),control:.init(x:0,y:h))
        p.addLine(to:.init(x:w-r,y:h))
        p.addQuadCurve(to:.init(x:w,y:h-r),control:.init(x:w,y:h))
        p.addLine(to:.init(x:w,y:y+b))
        p.addQuadCurve(to:.init(x:w-b,y:y),control:.init(x:w,y:y))
        p.addLine(to:.init(x:w-x+a,y:y))
        p.addQuadCurve(to:.init(x:w-x,y:y-a),control:.init(x:w-x,y:y))
        p.addLine(to:.init(x:w-x,y:0))
        p.closeSubpath()
        return p
    }
}
