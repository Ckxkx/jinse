import SwiftUI
import PhotosUI
import CryptoKit

enum TopicDesign {
    static func icon(_ topic:String)->String {
        switch topic {case "独立开发日志":return "mark-build";case "海岸散步":return "mark-coast";default:return "mark-life"}
    }
    static var examples:[Moment] {
        let specs:[(String,String,String,StateTag)]=[
            ("独立开发日志","画出第一版首页","删掉重复的入口，给手记本身多留一点空间。",.done),
            ("独立开发日志","打磨离线体验","在地铁上记了一段话，准备到站后检查保存结果。",.open),
            ("独立开发日志","搁置桌面小组件","先把手机上的阅读体验做好。",.paused),
            ("海岸散步","走到白城沙滩","退潮后沿着潮线慢慢走，捡到一枚有细纹的贝壳。",.done),
            ("海岸散步","再去一次灯塔","想在傍晚同一个位置拍下涨潮后的样子。",.open)]
        return specs.enumerated().map { index,spec in
            var m=Moment()
            let key=UUID(uuidString:String(format:"9239AAAD-FD82-4774-91B2-%012d",index+1))!
            m.id=key;m.record=key;m.topic=spec.0;m.title=spec.1;m.body=spec.2;m.status=spec.3
            m.date=Date(timeIntervalSince1970:1795309200+Double(index)*86400);m.created=m.date;m.modified=m.date
            return m
        }
    }
}
struct CoverImage: View {
    let title: String
    @ObservedObject var book: Library
    var thumbnail = false
    @State private var image: UIImage?

    var body: some View {
        let cover = book.timeline(named: title)?.media.first
        let fallback = thumbnail ? TopicDesign.icon(title) : (title == "海岸散步" ? "sample-sea" : "sample-cafe")
        GeometryReader { geometry in
            Image(uiImage: image ?? UIImage(named: fallback) ?? UIImage())
                .resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .task(id: cover?.file ?? title) {
            if let cover {
                let result: UIImage?
                if thumbnail { result = await MediaIO.cached(cover, at: book.media) }
                else { result = try? await MediaIO.thumbnail(book.media.appending(path: cover.file), video: false, maxPixelSize: 3072) }
                if !Task.isCancelled { image = result }
            } else {
                let key = SHA256.hash(data: Data(title.utf8)).map { String(format: "%02x", $0) }.joined()
                image = UIImage(contentsOfFile: book.root.appending(path: "cover-" + key + ".jpg").path)
            }
        }
    }
}

private func importCover(_ selection: PhotosPickerItem, into directory: URL) async throws -> Attachment {
    guard let picked = try await selection.loadTransferable(type: PickedFile.self) else {
        throw Problem("无法读取所选照片。")
    }
    defer { try? files.removeItem(at: picked.url) }
    return try await MediaIO.ingest(picked.url, video: false, into: directory)
}

struct TopicBanner: View {
    let title: String
    @ObservedObject var book: Library
    let topInset: CGFloat
    @ScaledMetric(relativeTo: .largeTitle) private var originalTitleHeight: CGFloat = 41

    var body: some View {
        let originalHeight = topInset + 4 + 44 + 75 + originalTitleHeight + 18
        Text(title).font(.title2.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 19).padding(.bottom, 18).padding(.top, topInset)
            .frame(maxWidth: .infinity, minHeight: originalHeight * 1.10, alignment: .bottomLeading)
            .background {
                CoverImage(title: title, book: book)
                    .overlay(LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.15), location: 0.45),
                        .init(color: .black.opacity(0.72), location: 0.83),
                        .init(color: .black.opacity(0.82), location: 1)
                    ], startPoint: .top, endPoint: .bottom))
            }
    }
}

struct TimelineRowActions: ViewModifier {
    let title: String
    @ObservedObject var book: Library
    let pinned: Bool
    let togglePin: () -> Void
    let delete: () -> Void
    @State private var pickingCover = false
    @State private var selection: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(action: delete) { Label("删除", systemImage: "trash") }.tint(.red)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button(action: togglePin) { Label(pinned ? "取消置顶" : "置顶", systemImage: "pin") }.tint(.blue)
                Button { pickingCover = true } label: { Label("更换封面", systemImage: "photo") }.tint(.indigo)
            }
            .photosPicker(isPresented: $pickingCover, selection: $selection, matching: .images)
            .onChange(of: selection) { _, picked in
                guard let picked else { return }
                Task {
                    do {
                        let cover = try await importCover(picked, into: book.media)
                        try book.saveTimeline(title, cover: cover, creating: false)
                    } catch { book.error = error.localizedDescription }
                }
                selection = nil
            }
    }
}

struct TimelineForm: View {
    @ObservedObject var book: Library
    let created: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var selection: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var saving = false
    @State private var error = ""

    var body: some View {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section("时间线名称") { TextField("例如：海岸散步", text: $title) }
                Section("封面") {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 170)
                    }
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label(selection == nil ? "选择封面照片" : "重新选择照片", systemImage: "photo")
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("新建时间线").disabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                var cover: Attachment?
                                if let selection { cover = try await importCover(selection, into: book.media) }
                                try book.saveTimeline(name, cover: cover, creating: true)
                                created(name)
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(name.isEmpty || saving)
                }
            }
            .interactiveDismissDisabled(saving)
            .task(id: selection) {
                preview = nil
                guard let selection, let data = try? await selection.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                let scaled = await image.byPreparingThumbnail(ofSize: CGSize(width: 640, height: 480))
                if !Task.isCancelled { preview = scaled }
            }
        }
    }
}
