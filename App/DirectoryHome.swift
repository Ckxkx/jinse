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
        let titles=book.topicNames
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
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    HStack(spacing: 10) {
                        Image(TopicDesign.icon("生活手记"))
                            .resizable().frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        Text("锦瑟手记").font(.title.bold())
                    }
                    Spacer()
                    Button {  focused=false;settings() } label:{
                        Text("锦").font(.headline).foregroundStyle(.primary)
                            .frame(width:36,height:36).modifier(DirectoryGlass())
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
                if !book.ready { ProgressView("正在读取手记") }
                else if groups.isEmpty { ContentUnavailableView("没有匹配的时间线",systemImage:"magnifyingglass") }
                else {
                    LazyVStack(spacing:11){
                        ForEach(groups){ row in
                            Button {
                                focused=false;enter(row.title,row.query)
                            } label:{
                                HStack(spacing:15){
                                    CoverImage(title: row.title, book: book, thumbnail: true).frame(width:38,height:38).clipShape(RoundedRectangle(cornerRadius:9))
                                    VStack(alignment:.leading,spacing:3){
                                        Text(row.title).font(.body).lineLimit(1)
                                        Text(row.metadata).font(.footnote).foregroundStyle(colors.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    Text("进入").font(.subheadline.weight(.semibold)).foregroundStyle(Color.blue)
                                        .padding(.horizontal,12).frame(minWidth:68,minHeight:29).background(colors.pill,in:Capsule()).fixedSize()
                                }.padding(.horizontal,14).padding(.vertical,10).frame(minHeight:65)
                                    .background(colors.card,in:RoundedRectangle(cornerRadius:23,style:.continuous))
                                    .contentShape(RoundedRectangle(cornerRadius:23,style:.continuous))
                            }.buttonStyle(CollectionPress()).accessibilityIdentifier("collection."+row.id)
                        }
                    }
                }
            }.padding(.horizontal,19).padding(.top,12).frame(maxWidth:.infinity,alignment:.leading)
        }.sheet(isPresented: $creating) {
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
