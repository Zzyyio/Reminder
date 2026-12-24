import SwiftUI
import AppKit
@main struct Preview {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let state = StateModel()
        state.open = true
        let store = Store()
        store.allowed = true
        let now = Calendar.current.startOfDay(for:Date())
        store.now = now
        let hues = [-1.0,0,0.99,1,1.01,2,3.5,4,5.5,6.99,7,8].map { Item.deadlineHue(seconds:$0 * 86400) }
        precondition(hues.prefix(4).allSatisfy { $0 == 0 })
        precondition(hues.suffix(2).allSatisfy { $0 == 1.0 / 3 })
        precondition(hues[7] == 1.0 / 6)
        precondition(zip(hues[3...9],hues[4...10]).allSatisfy { $0 < $1 })
        precondition(Item(id:"u",title:"",due:nil,timed:false,writable:true).deadlineColor(at:now) == .gray)
        let times = [990,1080,1230,1440]
        let titles = ["提交数学作业","联系老师","剪辑社团视频","写夏校申请"]
        for i in [3,1,0,2] {
            store.items.append(Item(id:String(i),title:titles[i],due:now.addingTimeInterval(Double(times[i]*60)),timed:i != 3,writable:true))
        }
        store.items.sort(by:Item.earlier)
        precondition(store.items.map(\.title) == titles)
        let labels = store.items.map { $0.label(now) }
        print(labels)
        precondition(labels == ["16:30","18:00","20:30","明天"])
        let originals = store.items
        let original = originals[1]
        let renamed = ItemChange.name("  重新约时间  ").applying(to:original)!
        precondition(renamed.id == original.id && renamed.due == original.due && renamed.title == "重新约时间")
        precondition(ItemChange.name("   ").applying(to:original) == nil)
        let earlier = ItemChange.time(now.addingTimeInterval(1817)).applying(to:renamed)!
        let updated = originals.map { $0.id == earlier.id ? earlier : $0 }.sorted(by:Item.earlier)
        precondition(updated.count == 4 && updated.first == earlier && earlier.title == renamed.title)
        precondition(updated.filter { $0.id != earlier.id } == originals.filter { $0.id != earlier.id })
        precondition(store.items == originals)
        let tagged = Item(id:"event:abc",title:"【待办】测试",due:now,timed:true,writable:true)
        precondition(ItemChange.name("修改").applying(to:tagged)?.title == "【待办】修改")
        precondition(ItemChange.name("✓ 修改").applying(to:tagged) == nil)
        let zones = RowHits(name:CGRect(x:9,y:8,width:92,height:28),time:CGRect(x:244,y:8,width:52,height:28))
        let n = CGPoint(x:20,y:20), t = CGPoint(x:260,y:20)
        precondition(zones.click(from:n,to:n,seconds:0.1) == .name)
        precondition(zones.click(from:t,to:t,seconds:0.1) == .time)
        for point in [n,t] {
            let delay = zones.holdDelay(at:point)
            precondition(delay == RowHits.clickLimit && delay < TaskLine.duration)
            precondition(zones.click(from:point,to:point,seconds:delay-0.001) != nil)
            precondition(zones.click(from:point,to:point,seconds:delay) == nil)
        }
        precondition(zones.holdDelay(at:CGPoint(x:150,y:20)) == 0.12)
        precondition(zones.click(from:n,to:t,seconds:0.1) == nil)
        precondition(zones.click(from:t,to:t,seconds:0.55) == nil)
        precondition(zones.click(from:n,to:n,seconds:0.81) == nil)
        state.target = EditTarget(original:original,field:.time)
        precondition(state.choosingDate)
        state.target = nil
        state.editing = true
        precondition(state.footer == 44+9)
        state.calendarPresented = true
        precondition(state.choosingDate)
        let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:now)!
        let chosen = StateModel.selectDay(tomorrow,keepingTime:now.addingTimeInterval(18*3600+51*60))
        precondition(Calendar.current.isDate(chosen,inSameDayAs:tomorrow))
        precondition(Calendar.current.component(.hour,from:chosen) == 18 && Calendar.current.component(.minute,from:chosen) == 51)
        state.calendarPresented = false
        precondition(state.choosingDate)
        RunLoop.main.run(until:Date().addingTimeInterval(0.5))
        precondition(!state.choosingDate)
        state.editing = false
        var pointer = PanelPointer()
        let compact = state.height(store)
        for y in [compact+14,compact+39] {
            state.editing = true
            precondition(!pointer.update(x:0,y:y,height:state.height(store),mouseDown:false))
            state.editing = false
            for _ in 0..<100 {
                precondition(pointer.update(x:0,y:y,height:state.height(store),mouseDown:false))
            }
            precondition(pointer.update(x:8,y:y-8,height:compact,mouseDown:false))
            precondition(!pointer.update(x:8,y:compact-2,height:compact,mouseDown:false))
            precondition(!pointer.update(x:8,y:y,height:compact,mouseDown:false))
        }
        // Completing the bottom row exposes the space below the new panel.
        let last = store.items.removeLast()
        let shorter = state.height(store)
        precondition(pointer.update(x:45,y:compact-24,height:shorter,mouseDown:false))
        precondition(!pointer.update(x:45,y:compact-12,height:shorter,mouseDown:false))
        precondition(!pointer.update(x:45,y:compact-24,height:shorter,mouseDown:false))
        store.items.append(last)
        _ = pointer.update(x:0,y:compact-20,height:compact,mouseDown:false)
        precondition(pointer.update(x:0,y:compact-20,height:shorter,mouseDown:false))
        precondition(!pointer.update(x:0,y:compact-20,height:shorter,mouseDown:true))
        precondition(!pointer.update(x:180,y:compact-20,height:shorter,mouseDown:false))
        // Holding through the completion animation is not a new click.
        _ = pointer.update(x:0,y:compact-24,height:compact,mouseDown:true)
        precondition(pointer.update(x:0,y:compact-24,height:shorter,mouseDown:true))
        precondition(pointer.update(x:0,y:compact-24,height:shorter,mouseDown:false))
        precondition(!pointer.update(x:30,y:compact-24,height:shorter,mouseDown:false))
        let edge = state.height(store) - 9
        for (offset,expected) in [(-22,false),(0,true),(24,true),(44,true),(-6,true),(-15,false),(30,false)] {
            state.trackBottom(store,dx:0,dy:edge+CGFloat(offset))
            precondition(state.bottom == expected)
            precondition(state.height(store) == edge + (expected ? 48 : 9))
        }
        precondition(Store.isTask(title:"写夏校申请",alarm:true,invited:false,repeating:false))
        precondition(Store.isTask(title:"【待办】项目",alarm:false,invited:false,repeating:false))
        precondition(!Store.isTask(title:"✓ 已完成",alarm:true,invited:false,repeating:false))
        precondition(!Store.isTask(title:"课程",alarm:false,invited:false,repeating:false))
        precondition(!Store.isTask(title:"邀请",alarm:true,invited:true,repeating:false))
        precondition(!Store.isTask(title:"每周",alarm:true,invited:false,repeating:true))
        let border = HoldBorder().path(in:CGRect(x:0,y:0,width:324,height:42))
        let quarter = border.trimmedPath(from:0,to:0.25).boundingRect
        precondition(quarter.minX >= 161 && quarter.maxX > 320)
        precondition(border.trimmedPath(from:0,to:0.75).boundingRect.minX < 4)
        let stages = NSHostingView(rootView:VStack(spacing:4) {
            ForEach([0.0,0.25,0.5,0.75,1.0,1.1],id: \.self) { t in
                HStack {
                    Text("联系老师").font(.system(size:15,weight:.medium))
                    Spacer()
                    Text("18:00").foregroundStyle(.secondary)
                    Circle().fill(.red).frame(width:9,height:9)
                }.padding(.horizontal,14).frame(width:324,height:42)
                 .modifier(HoldAppearance(hover:true,progress:min(t,1),done:t>1))
            }
        }.padding(12).background(.black).environment(\.colorScheme,.dark))
        stages.frame.size = stages.fittingSize
        stages.layoutSubtreeIfNeeded()
        let preview = stages.bitmapImageRepForCachingDisplay(in:stages.bounds)!
        stages.cacheDisplay(in:stages.bounds,to:preview)
        try preview.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".cache/stages.png"))
        var view = NSHostingView(rootView:PanelView(state:state,store:store))
        let win = IslandWindow()
        let policy:NSWindow.CollectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary]
        precondition(win.collectionBehavior.isSuperset(of:policy) && !win.hidesOnDeactivate)
        win.contentView = view
        win.backgroundColor = .gray
        win.setFrameOrigin(NSPoint(x:-4000,y:0))
        win.showOnCurrentSpace()
        win.hideAfterCollapse()
        win.showOnCurrentSpace()
        RunLoop.main.run(until:Date().addingTimeInterval(0.5))
        precondition(win.isVisible && win.collectionBehavior.isSuperset(of:policy))
        win.hideAfterCollapse()
        RunLoop.main.run(until:Date().addingTimeInterval(0.5))
        precondition(!win.isVisible && win.ignoresMouseEvents)
        win.showOnCurrentSpace()
        for name in ["list","plus","editor","deadlines","empty","access"] {
            if name == "deadlines" {
                store.items = [0.5,2.5,4,5.5,7].enumerated().map { i,days in
                    Item(id:String(i),title:"剩余 \(days) 天",due:now.addingTimeInterval(days*86400),timed:true,writable:true)
                }
            }
            state.bottom = name == "plus"
            state.editing = name == "editor"
            if name == "empty" {
                store.items = []
                precondition(state.height(store) == state.notch + 10 + 48)
                precondition(state.footerHeight(store) == 48)
            }
            if name == "access" { store.allowed = false }
            view = NSHostingView(rootView:PanelView(state:state,store:store))
            win.contentView = view
            win.display()
            RunLoop.main.run(until:Date().addingTimeInterval(0.65))
            view.layoutSubtreeIfNeeded()
            let rect = NSRect(x:0,y:view.isFlipped ? 0 : 180,width:400,height:380)
            let bitmap = view.bitmapImageRepForCachingDisplay(in:rect)!
            view.cacheDisplay(in:rect,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".cache/"+name+".png"))
        }
    }
}
