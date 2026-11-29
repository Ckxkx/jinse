import SwiftUI

private struct DirectoryPalette {
    let dark: Bool
    private func gray(_ darkValue: Int,_ lightValue: Int)->Color {
        let rgb = dark ? darkValue : lightValue
        return Color(red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
    }
    var background:Color { Color(uiColor: .systemGroupedBackground) }
    var card:Color { Color(uiColor: .secondarySystemGroupedBackground) }
    var pill:Color { gray(0x2D2D2D,0xE7E7E7) }
    var secondary:Color { gray(0xA1A1A1,0x626262) }
    var foreground:Color { dark ? .white:.black }
}
private struct CollectionPress:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.055:0)
            .scaleEffect(configuration.isPressed && !reduced ? 0.98:1)
            .animation(reduced ? nil:.easeOut(duration:0.12),value:configuration.isPressed)
    }
}
struct DirectoryHome:View {
    @ObservedObject var book:Library
    let settings:()->Void
    let enter:(String,String)->Void
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused:Bool
    @State private var creating = false
    @AppStorage("pinnedTimelineNames") private var pinData = Data()
    @AppStorage("profilePhoto") private var avatarData = Data()
    @State private var deletion: String?
    private var pins: [String] {
        ((try? JSONDecoder().decode([String].self, from: pinData)) ?? []).filter { book.topicNames.contains($0) }
    }
    private func setPins(_ names: [String]) { pinData = (try? JSONEncoder().encode(names)) ?? Data() }
    private func togglePin(_ name: String) {
        if pins.contains(name) { setPins(pins.filter { $0 != name }) }
        else if pins.count < 3 { setPins(pins + [name]) }
        else { book.error = "最多可置顶三条时间线，请先取消一个置顶。" }
    }
    @State private var keyword=""
    private var colors:DirectoryPalette { DirectoryPalette(dark:scheme == .dark) }
    private var records:[Moment] { book.events.filter{!$0.deleted} }
    private struct GroupRow:Identifiable {
        let title:String
        let records:[Moment]
        let query:String
        var id:String {title}
        var metadata:String {
            guard let first=records.first,let last=records.last else{return "0 个节点"}
            let cal=Calendar.current
            let days=(cal.dateComponents([.day],from:cal.startOfDay(for:last.date),to:cal.startOfDay(for:first.date)).day ?? 0)+1
            return "\(records.count) 个节点 · 跨度 \(days) 天"
        }
    }
    private var groups:[GroupRow] {
        let all=records,term=keyword.trimmingCharacters(in:.whitespacesAndNewlines)
        let titles = pins + book.topicNames.filter { !pins.contains($0) }
        return titles.compactMap { title in
            let named=title.localizedCaseInsensitiveContains(term)
            let items=all.filter { item in
                item.topicName==title && (term.isEmpty || named || [item.title,item.body,item.place].contains{$0.localizedCaseInsensitiveContains(term)})
            }
            guard term.isEmpty || named || !items.isEmpty else{return nil}
            return GroupRow(title:title,records:items,query:named ? "":term)
        }
    }
    var body:some View {
        List {
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    HStack(spacing: 10) {
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(LinearGradient(colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityHidden(true)
                        Text("锦瑟手记").font(.title3.weight(.semibold))
                    }
                    Spacer()
                    Button {  focused=false;settings() } label:{
                        Group {
                            if let avatar = UIImage(data: avatarData) {
                                Image(uiImage: avatar).resizable().scaledToFill()
                            } else { Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.secondary) }
                        }
                            .frame(width:36,height:36).clipShape(Circle())
                            .frame(width:44,height:44)
                    }.accessibilityLabel("个人设置")
                }.padding(.bottom,22)
                HStack(spacing:9){
                Image(systemName:"magnifyingglass").foregroundStyle(colors.secondary)
                TextField("搜索",text:$keyword,prompt:Text("搜索").foregroundColor(colors.secondary))
                    .focused($focused).submitLabel(.search)
                if !keyword.isEmpty { Button {keyword=""} label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("清除搜索") }
            }.padding(.leading,14).padding(.trailing,3).frame(minHeight:44)
                .modifier(DirectoryGlass())
                .padding(.bottom,16)
                HStack {
                    Text("我的时间线")
                    Spacer()
                    Button { creating = true } label: { Label("新建时间线", systemImage: "plus") }
                        .foregroundStyle(Color.blue).disabled(!book.ready)
                }.font(.subheadline.weight(.medium)).foregroundStyle(colors.secondary)
                    .padding(.leading,12).padding(.bottom,12)
            }.padding(.top,12)
                .listRowInsets(EdgeInsets(top: 0, leading: 19, bottom: 0, trailing: 19))
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
                if !book.ready { ProgressView("正在读取手记") }
                else if groups.isEmpty { ContentUnavailableView("没有匹配的时间线",systemImage:"magnifyingglass") }
                else {

                        ForEach(groups){ row in
                            Button {
                                focused=false;enter(row.title,row.query)
                            } label:{
                                HStack(spacing:15){
                                    CoverImage(title: row.title, book: book, thumbnail: true).frame(width:38,height:38).clipShape(RoundedRectangle(cornerRadius:9))
                                    VStack(alignment:.leading,spacing:3){
                                        HStack {
                                            Text(row.title).font(.body).lineLimit(1)
                                            if pins.contains(row.title) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.blue).accessibilityLabel("已置顶") }
                                        }
                                        Text(row.metadata).font(.footnote).foregroundStyle(colors.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    Text("进入").font(.subheadline.weight(.semibold)).foregroundStyle(Color.blue)
                                        .padding(.horizontal,12).frame(minWidth:68,minHeight:29).background(colors.pill,in:Capsule()).fixedSize()
                                }.padding(.horizontal,14).padding(.vertical,10).frame(minHeight:65)
                                    .background(colors.card,in:RoundedRectangle(cornerRadius:23,style:.continuous))
                                    .contentShape(RoundedRectangle(cornerRadius:23,style:.continuous))
                            }.buttonStyle(CollectionPress()).accessibilityIdentifier("collection."+row.id)
                            .listRowInsets(EdgeInsets(top: 0, leading: 19, bottom: 11, trailing: 19))
                            .listRowSeparator(.hidden).listRowBackground(Color.clear)
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button { deletion = row.title } label: { Label("删除", systemImage: "trash") }.tint(.red)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { togglePin(row.title) } label: {
                                    Label(pins.contains(row.title) ? "取消置顶" : "置顶", systemImage: "pin")
                                }.tint(.blue)
                            }
                        }
                }
        }.listStyle(.plain).scrollContentBackground(.hidden)
        .confirmationDialog("删除「" + (deletion ?? "") + "」？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible, presenting: deletion) { name in
            Button("删除时间线", role: .destructive) {
                book.trashTopic(name)
                if book.removedTopics.contains(name) { setPins(pins.filter { $0 != name }) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("时间线和其中的事件将一同隐藏，可在设置的「最近删除」中恢复。") }
        .sheet(isPresented: $creating) {
            TimelineForm(book: book) { name in
                creating = false
                keyword = ""
                enter(name, "")
            }
        }.scrollDismissesKeyboard(.interactively)
        .background(colors.background.ignoresSafeArea()).foregroundStyle(Color.primary).tint(colors.foreground)
    }
}

private struct DirectoryGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        }
    }
}
