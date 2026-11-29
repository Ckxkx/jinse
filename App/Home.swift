import SwiftUI
import SwiftData

let accent=Color("JournalAccent")
let paper=Color("JournalPaper")
struct Home:View {
    @Environment(\.modelContext) var context
    @StateObject private var book:Library
    init(book:Library?=nil){
        _book=StateObject(wrappedValue:book ?? Library(root:CommandLine.arguments.contains("--ui-test") ? URL.temporaryDirectory.appending(path:UUID().uuidString):URL.applicationSupportDirectory.appending(path:"JournalV2")))
    }
    @StateObject private var sync=SyncController()
    @State private var query=""
    @State private var route: String?
    @State private var composerTopic: String?
    @State private var scope:StateTag?
    @AppStorage("appearance") private var appearance = "system"
    @State private var tab = 0
    @State private var calendarDate = Date()
    @AppStorage("eventsAscending") private var ascending = false
    @State private var settings=false
    @State private var importing=false
    @State private var selected:Moment?
    @State private var asset:Attachment?
    @Environment(\.scenePhase) var phase
    @ScaledMetric(relativeTo:.headline) var column:CGFloat=64
    func visibleEvents(in topic: String) -> [Moment] { book.events.filter { !$0.deleted && $0.topicName==topic && (scope==nil || scope==$0.status) && (query.isEmpty || [$0.title,$0.body,$0.place].contains { $0.localizedCaseInsensitiveContains(query) }) } }
    var body:some View {
        TabView(selection:$tab) {
            NavigationStack {
                DirectoryHome(book:book, settings:{ settings=true }) { filter, keyword in
                    scope=nil
                    query=keyword
                    route = filter

                }
                .navigationDestination(item: $route) { topic in
                    timeline(topic: topic).id(topic).toolbarBackground(.hidden, for: .navigationBar).navigationBarTitleDisplayMode(.inline).tint(Color(uiColor: .label))
                }
            }
            .tabItem { Label("首页",systemImage:"house") }.tag(0)
            ScrollView {
                EventCalendar(events: book.events.filter { !$0.deleted }, selected: $calendarDate) { selected = $0 }
            }.tabItem { Label("日历",systemImage:"calendar") }.tag(2)
        }
            .sheet(isPresented: Binding(get: { composerTopic != nil }, set: { if !$0 { composerTopic = nil } })) {
                if let composerTopic { Composer(initial: nil, book: book, topic: composerTopic) }
            }
            .sheet(item:$selected){item in Detail(item:item,book:book)}
            .sheet(item:$asset){Viewer(asset:$0,dir:book.media)}
            .sheet(isPresented:$settings,onDismiss:{importing=false}){Settings(book:book,sync:sync,importOnOpen:importing)}
            .alert("操作未完成",isPresented:Binding(get:{!book.error.isEmpty},set:{_ in book.error=""})){Button("好") {}} message:{Text(book.error)}
        .preferredColorScheme(appearance=="dark" ? .dark : appearance=="light" ? .light:nil)
        .tint(accent).task{
            await book.start(context)
            #if DEBUG
            if CommandLine.arguments.contains("--preview-data"),CommandLine.arguments.contains("--ui-test"),book.items.isEmpty {
                do{try book.replace(await Samples.make(in:book.media))}catch{book.error=error.localizedDescription}
            }
            #endif
            sync.schedule(book)
        }
        .onChange(of:book.items){_,_ in sync.schedule(book)}
        .onChange(of:phase){_,new in if new == .active {sync.schedule(book)} }
    }
    private func timeline(topic: String) -> some View {
        let shown = visibleEvents(in: topic)
        return GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(spacing: 0) {
                        TopicBanner(title: topic, book: book, topInset: geometry.safeAreaInsets.top).id(topic)

                        HStack {
                            Text("事件").font(.headline)
                            Spacer()
                            Menu {
                                Picker("按事件时间排序", selection: $ascending) {
                                    Text("顺序 · 最早在前").tag(true)
                                    Text("倒序 · 最新在前").tag(false)
                                }
                            } label: {
                                Label(ascending ? "顺序" : "倒序", systemImage: "arrow.up.arrow.down").frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel("事件排序")
                            Menu { Button("全部状态"){scope=nil};ForEach(StateTag.allCases,id:\.self){ s in Button(s.rawValue){scope=s} } } label:{Label("筛选", systemImage:scope==nil ? "line.3.horizontal.decrease.circle":"line.3.horizontal.decrease.circle.fill").frame(minWidth: 44, minHeight: 44)}.accessibilityLabel("筛选状态")
                        }.labelStyle(.titleAndIcon).font(.subheadline).buttonStyle(.borderless).padding(.horizontal, 14).frame(minHeight: 54)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23))
                            .padding(.horizontal, 19).padding(.top, 15)
                        if !query.isEmpty { Button("清除搜索 · "+query){query=""}.font(.caption).padding(6) }
                        if let scope { Button("清除筛选 · "+scope.rawValue){self.scope=nil}.font(.caption).padding(6) }
                        if !book.ready { ProgressView("正在读取手记").frame(maxWidth:.infinity,maxHeight:.infinity) }
                        else if shown.isEmpty {
                            ContentUnavailableView {
                                Label(!book.events.contains(where:{ !$0.deleted && $0.topicName == topic }) ? "从此刻开始" : "没有匹配的记录",systemImage:"book.pages")
                            } description:{ Text(!book.events.contains(where:{ !$0.deleted && $0.topicName == topic }) ? "记下今天做过的事，以及想留下的片刻。" : "试试其他关键词或状态。") } actions:{
                                if !book.events.contains(where:{!$0.deleted && $0.topicName==topic}) {
                                    Button("写下第一条记录"){composerTopic=topic}
                                    Button("导入已有数据"){importing=true;settings=true}
                                } else { Button("清除条件"){query="";scope=nil} }
                            }
                        } else {
                            let rows = ascending ? Array(shown.reversed()) : shown
                            LazyVStack(spacing:0) {
                                ForEach(timelineRows(rows)) { row in
                                    let index=row.index,item=row.item
                                    let first=index==0 || !Calendar.current.isDate(rows[index-1].date,inSameDayAs:item.date)
                                    TimelineRow(item:item,first:first,firstRow:index==0,lastRow:index==rows.count-1,
                                                nextDay:index+1<rows.count && !Calendar.current.isDate(rows[index+1].date,inSameDayAs:item.date),
                                                column:column,dir:book.media,open:{selected=item},preview:{asset=$0},
                                                change:{ state in book.change(item){$0.status=state} })
                                }
                            }.padding(14)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23))
                                .padding(.horizontal, 19).padding(.vertical, 12)
                        }
                    }
                }
                .contentMargins(.bottom, 80, for: .scrollContent)
                Button { composerTopic = topic } label: {
                    Image(systemName: "plus").font(.title2.weight(.semibold))
                        .frame(width: 48, height: 48).foregroundStyle(.white)
                        .background(Color.blue, in: Circle())
                }
                .accessibilityLabel("添加事件").disabled(!book.ready)
                .padding(.horizontal, 19).padding(.vertical, 6)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .ignoresSafeArea(edges: .top)
        }
    }
}
struct RowIdentity:Identifiable {
    let id:UUID
    let index:Int
    let item:Moment
}
func timelineRows(_ items:[Moment])->[RowIdentity]{
    let counts=Dictionary(grouping:items,by:\.record)
    return items.enumerated().map { offset,item in
        RowIdentity(id:counts[item.record]?.count==1 ? item.record:item.id,index:offset,item:item)
    }
}
struct TimelineRow:View {
    let item:Moment
    let first:Bool, firstRow:Bool,lastRow:Bool,nextDay:Bool
    let column:CGFloat,dir:URL
    let open:()->Void,preview:(Attachment)->Void,change:(StateTag)->Void
    @ScaledMetric(relativeTo:.headline) var axis:CGFloat=12
    var body:some View {
        HStack(alignment:.top,spacing:0) {
            VStack(alignment:.trailing,spacing:6) {
                Text(verbatim: String(format: "%02d:%02d", Calendar.current.component(.hour, from: item.date), Calendar.current.component(.minute, from: item.date))).lineLimit(1).minimumScaleFactor(0.8).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(Color.blue)
                if first {
                    if !Calendar.current.isDate(item.date,equalTo:Date(),toGranularity:.year){Text(item.date,format:.dateTime.year())}
                    ViewThatFits(in: .horizontal) {
                        Text(item.date, format: .dateTime.month(.twoDigits).day(.twoDigits).weekday(.abbreviated)).fixedSize()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(item.date, format: .dateTime.month().day())
                            Text(item.date, format: .dateTime.weekday(.abbreviated))
                        }
                    }
                }
            }.font(.caption).foregroundStyle(.secondary).frame(width:min(column,105),alignment:.trailing)
            Color.clear.frame(width:22)
            VStack(alignment:.leading,spacing:9) {
                title.frame(maxWidth: .infinity, alignment: .leading)
                if !item.title.isEmpty && !item.body.isEmpty { Button(action:open){Text(item.body).font(.subheadline).foregroundStyle(.secondary).lineSpacing(3).multilineTextAlignment(.leading)}.buttonStyle(JournalPress()) }
                if !item.media.isEmpty { Gallery(media:item.media,dir:dir,preview:preview) }
                StatusRail(selection: Binding(get: { item.status }, set: change))
                if !lastRow { Divider().padding(.top, 6) }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.bottom,lastRow ? 0 : (nextDay ? 44:30))
        .background(alignment:.topLeading){
            GeometryReader { g in
                Path { p in
                    let x=min(column,105)+11
                    p.move(to:CGPoint(x:x,y:firstRow ? axis:0));p.addLine(to:CGPoint(x:x,y:lastRow ? axis:g.size.height))
                }.stroke(Color.secondary.opacity(0.38),lineWidth:1.6)
                Circle().fill(Color.blue).frame(width:5,height:5).position(x:min(column,105)+11,y:axis)
            }
        }
    }
    private var displayTitle: String {
        guard !item.title.isEmpty else { return item.body }
        let equivalentStatus: String
        switch item.status {
        case .done: equivalentStatus = "已完成|已解决"
        case .open: equivalentStatus = "未完成|未解决"
        case .paused: equivalentStatus = "暂时挂起"
        }
        let cleaned = item.title.replacingOccurrences(
            of: #"[（(]\s*(?:\#(equivalentStatus))[!！]?\s*[）)]\s*$"#,
            with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? item.title : cleaned
    }
    var title:some View { Button(action:open){Text(displayTitle).font(item.title.isEmpty ? .body : .headline.weight(.bold)).multilineTextAlignment(.leading)}.buttonStyle(JournalPress()) }

}
struct Gallery:View {
    let media:[Attachment],dir:URL,preview:(Attachment)->Void
    var body:some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68, maximum: 76), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(media) { asset in
                Button { preview(asset) } label: {
                    Tile(asset: asset, dir: dir).frame(width: 68, height: 68)
                }.buttonStyle(JournalPress())
            }
        }

    }
}

struct JournalPress:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72:1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985:1)
    }
}

private struct EventCalendar: View {
    let events: [Moment]
    @Binding var selected: Date
    let open: (Moment) -> Void
    @Environment(\.calendar) private var calendar
    @AppStorage("profilePhoto") private var avatarData = Data()
    @State private var choosingDate = false

    var body: some View {
        let avatar = UIImage(data: avatarData)
        let byDay = Dictionary(grouping: events) { calendar.startOfDay(for: $0.date) }
        let day = calendar.startOfDay(for: selected)
        let sections = Dictionary(grouping: byDay[day] ?? [], by: \.topicName)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { choosingDate = true } label: {
                    HStack {
                        Text(selected, format: .dateTime.year().month(.wide))
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }.popover(isPresented: $choosingDate) {
                    DatePicker("跳转到日期", selection: $selected, displayedComponents: .date)
                        .datePickerStyle(.wheel).padding().presentationCompactAdaptation(.popover)
                }
                Spacer()
                ForEach([-1, 1], id: \.self) { step in
                    Button {
                        if let date = calendar.date(byAdding: .month, value: step, to: selected) { selected = date }
                    } label: {
                        Image(systemName: step < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 44)
                    }.accessibilityLabel(step < 0 ? "上个月" : "下个月")
                }
            }.font(.headline)
            if let start = calendar.dateInterval(of: .month, for: day)?.start,
               let days = calendar.range(of: .day, in: .month, for: day) {
                let leading = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 5) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 44) }
                    ForEach(Array(days), id: \.self) { number in
                        if let date = calendar.date(byAdding: .day, value: number - 1, to: start) {
                            let marked = byDay[calendar.startOfDay(for: date)] != nil
                            let active = calendar.isDate(date, inSameDayAs: day)
                            Button { selected = date } label: {
                                ZStack {
                                    if active { Circle().fill(Color.primary).frame(width: 31, height: 31) }
                                    Text(String(number)).foregroundStyle(active ? Color(uiColor: .systemBackground) : Color.primary)
                                }
                                .frame(width: 36, height: 36)
                                .overlay(alignment: .topTrailing) {
                                    if marked {
                                        Group {
                                            if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
                                            else { Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary) }
                                        }
                                            .frame(width: 18, height: 18).clipShape(Circle())
                                            .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1))
                                            .offset(x: 4, y: -3)
                                            .accessibilityHidden(true)
                                    }
                                }.frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .accessibilityLabel(Text(date, format: .dateTime.month().day()))
                            .accessibilityValue(marked ? "有记录" : "无记录")
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
            }
            if sections.isEmpty { Text("当天没有事件").foregroundStyle(.secondary).padding(.top) }
            ForEach(sections.keys.sorted(), id: \.self) { name in
                Text(name).font(.headline).padding(.top, 8)
                ForEach(sections[name] ?? []) { item in
                    Button { open(item) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text(item.date, style: .time).font(.subheadline.weight(.semibold))
                                .monospacedDigit().foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title.isEmpty ? item.body : item.title)
                                    .font(.headline).lineLimit(item.title.isEmpty ? 3 : 2)
                                if !item.title.isEmpty && !item.body.isEmpty {
                                    Text(item.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: item.status.icon).foregroundStyle(.secondary)
                        }.multilineTextAlignment(.leading).padding(12)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }.padding().buttonStyle(.plain)
    }
}

struct StatusRail: View {
    @Binding var selection: StateTag
    @Environment(\.colorScheme) private var scheme
    @Namespace private var railAnimation
    @State private var hover: StateTag?
    private let states: [StateTag] = [.open, .paused, .done]
    var body: some View {
        let active = hover ?? selection
        let highlight = LinearGradient(colors: [
            Color(red: 0.28, green: 0.23, blue: 0.70),
            Color(red: 0.48, green: 0.20, blue: 0.68),
            Color(red: 0.62, green: 0.18, blue: 0.56)
        ], startPoint: .leading, endPoint: .trailing)
        HStack(spacing: 0) {
            ForEach(states, id: \.self) { state in
                Button {
                    if selection != state { selection = state }
                } label: {
                    Text(state.rawValue).font(.caption.weight(.semibold))
                        .foregroundStyle(state == active ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if state == active { Capsule().fill(highlight).matchedGeometryEffect(id: "selection", in: railAnimation) }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(state == selection ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: RailWidth.self, value: geo.size.width)
            }
        }
        .onPreferenceChange(RailWidth.self) { width = $0 }
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) { hover = state(at: value.location.x) }
                else { hover = nil }
            }
            .onEnded { value in
                defer { hover = nil }
                if hover != nil {
                    let target = state(at: value.location.x)
                    if selection != target { selection = target }
                }
            })
        .padding(3).background(Color.purple.opacity(scheme == .dark ? 0.21 : 0.09), in: Capsule())
        .animation(.easeOut(duration: 0.15), value: active)
    }
    @State private var width: CGFloat = 1
    private func state(at x: CGFloat) -> StateTag {
        states[min(2, max(0, Int(x / max(1, width) * 3)))]
    }
    private struct RailWidth: PreferenceKey {
        static var defaultValue: CGFloat { 0 }
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }
}
