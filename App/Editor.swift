import SwiftUI
import PhotosUI

struct Composer:View {
    let initial:Moment?
    @ObservedObject var book:Library
    @Environment(\.dismiss) var dismiss
    @State private var draft:Moment
    @State private var fresh:Moment
    @State private var staging:URL?
    @State private var picks:[PhotosPickerItem]=[]
    @State private var busy=false
    @State private var message=""
    @State private var discard=false
    init(initial:Moment?,book:Library,topic:String="生活手记"){
        self.initial=initial;self.book=book
        var value=initial ?? Moment()
        if initial==nil{value.topic=topic}
        _draft=State(initialValue:value);_fresh=State(initialValue:value)
    }
    func directory(_ a:Attachment)->URL { if let staging,files.fileExists(atPath:staging.appending(path:a.file).path){return staging};return book.media }
    var body:some View {
        NavigationStack {
            Form {
                Section(draft.topicName) {
                    TextField("小标题",text:$draft.title,axis:.vertical).font(.title3.weight(.semibold))
                    TextField("写下当时的事…",text:$draft.body,axis:.vertical).lineLimit(4...18)
                }
                Section("事件信息") {
                    DatePicker("日期", selection: $draft.date, displayedComponents: .date)
                    DatePicker("时刻", selection: $draft.date, displayedComponents: .hourAndMinute)
                    LabeledContent("事件状态") { StatusMenu(selection: $draft.status) }
                    if initial != nil {
                        Picker("所属时间线", selection: Binding(get: { draft.topicName }, set: { draft.topic = $0 })) {
                            ForEach(book.topicNames, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                Section("图片与视频") {
                    ForEach(Array(draft.media.enumerated()),id:\.element.id){i,a in
                        HStack{
                            Tile(asset:a,dir:directory(a)).frame(width:65,height:52)
                            Spacer()
                            Button {draft.media.swapAt(i,i-1)} label:{Image(systemName:"arrow.up")}.disabled(i==0).accessibilityLabel("前移")
                            Button {draft.media.swapAt(i,i+1)} label:{Image(systemName:"arrow.down")}.disabled(i==draft.media.count-1).accessibilityLabel("后移")
                            Button {draft.media.remove(at:i)} label:{Image(systemName:"minus.circle")}.accessibilityLabel("移除")
                        }.buttonStyle(.borderless)
                    }
                    PhotosPicker(selection:$picks,selectionBehavior:.ordered,matching:.any(of:[.images,.videos])){Label("选择图片和视频",systemImage:"photo.on.rectangle")}
                }
                if busy {ProgressView("正在处理附件…")}
                if !message.isEmpty {Text(message).foregroundStyle(.red)}
            }.scrollContentBackground(.hidden).background(Color(uiColor: .systemGroupedBackground)).tint(.blue).disabled(busy).navigationTitle(initial==nil ? "添加事件":"编辑事件").navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){if draft != fresh {discard=true}else{dismiss()}}.disabled(busy)}
                ToolbarItem(placement:.confirmationAction){Button("保存"){save()}.disabled(busy || (draft.title+draft.body).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
            }
            .interactiveDismissDisabled(draft != fresh || busy)
            .confirmationDialog("放弃这次修改？",isPresented:$discard,titleVisibility:.visible){Button("放弃修改",role:.destructive){dismiss()};Button("继续编辑",role:.cancel){}}
            .onChange(of:picks){_,selection in
                guard !selection.isEmpty else{return}
                busy=true
                Task {
                    defer {picks=[];busy=false}
                    do {
                        let folder=try staging ?? tempFolder();staging=folder
                        for item in selection {
                            guard let pick=try await item.loadTransferable(type:PickedFile.self) else{throw Problem("媒体未能从相册读取。")}
                            defer {try? files.removeItem(at:pick.url)}
                            let video=item.supportedContentTypes.contains{$0.conforms(to:.movie)}
                            draft.media.append(try await MediaIO.ingest(pick.url,video:video,into:folder))
                        }
                    } catch {message=error.localizedDescription}
                }
            }.onDisappear{if let staging{try? files.removeItem(at:staging)}}
        }
    }
    func save(){
        do {
            for a in draft.media {
                let dest=book.media.appending(path:a.file)
                if !files.fileExists(atPath:dest.path){try files.copyItem(at:directory(a).appending(path:a.file),to:dest)}
            }
            var item=initial==nil ? draft:draft.revised()
            item.modified=Date()
            if initial==nil {item.created=item.modified}
            try book.save(item);dismiss()
        }catch{message="保存失败，草稿已保留。"+error.localizedDescription}
    }
}
struct Detail:View {
    let item:Moment
    @ObservedObject var book:Library
    @Environment(\.dismiss) var dismiss
    @State private var editing=false
    @State private var deleting=false
    @State private var preview:Attachment?
    var current:Moment { book.items.first{$0.id==item.id} ?? book.items.first{$0.record==item.record && $0.ancestors.contains(item.id)} ?? item }
    var body:some View {
        NavigationStack{
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(current.date.formatted(date: .long, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        StatusMenu(selection: Binding(get: { current.status }, set: { status in
                            book.change(current) { $0.status = status }
                        }))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if !current.title.isEmpty { Text(current.title).font(.title2.bold()) }
                        if !current.body.isEmpty { Text(current.body).lineSpacing(3).textSelection(.enabled) }
                    }
                    if !current.place.isEmpty {
                        Label(current.place, systemImage: "mappin")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !current.media.isEmpty {
                        Gallery(media: current.media, dir: book.media) { preview = $0 }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(paper)
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Label("返回", systemImage: "chevron.backward")
                        .padding(.horizontal, 12).frame(minHeight: 44)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary)
                .padding(.bottom, 6)
            }
            .navigationTitle(current.topicName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("删除记录", role: .destructive) { deleting = true }
                    } label: { Label("更多操作", systemImage: "ellipsis") }
                }
                ToolbarItem(placement: .primaryAction) { Button("编辑") { editing = true } }
            }
            .sheet(isPresented:$editing){Composer(initial:current,book:book)}
            .sheet(item:$preview){Viewer(asset:$0,dir:book.media)}
            .confirmationDialog("移入最近删除？",isPresented:$deleting,titleVisibility:.visible){Button("删除，可在设置中恢复",role:.destructive){book.change(current){$0.deleted=true};dismiss()}}
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
