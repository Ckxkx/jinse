import XCTest
import Foundation
@testable import Timeline

// Emulate only the HTTP/WebDAV methods the client sends. Ciphertext and
// conditional requests go through the production URLSession and vault code.
private final class FixtureDAV:URLProtocol,@unchecked Sendable {
    static let lock=NSLock()
    static var objects:[String:(Data,String)]=[:]
    static var ignorePUTConditions=false
    static var omitETag=false
    static var interrupt=false
    override class func canInit(with request:URLRequest)->Bool{request.url?.host=="journal-fixture.invalid"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();defer{Self.lock.unlock()}
        let name=request.url!.lastPathComponent
        var status=200,data=Data(),headers:[String:String]=[:]
        switch request.httpMethod{
        case "PROPFIND":
            status = 207
            let entries = Self.objects.keys.map { "<d:response><d:href>/Jinse/" + $0 + "</d:href></d:response>" }.joined()
            data = Data(("<d:multistatus xmlns:d=\"DAV:\">" + entries + "</d:multistatus>").utf8)
        case "GET":
            if let (bytes,etag)=Self.objects[name]{data=bytes;if !Self.omitETag { headers["ETag"]=etag }}else{status=404}
        case "PUT":
            let current=Self.objects[name]?.1
            if !Self.ignorePUTConditions, let match=request.value(forHTTPHeaderField:"If-Match"),match != current{status=412}
            else if !Self.ignorePUTConditions, request.value(forHTTPHeaderField:"If-None-Match")=="*",current != nil{status=412}
            else if Self.interrupt && name.hasPrefix("jinse-snapshot-") {
                client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost));return
            }else{
                var bytes=request.httpBody ?? Data()
                if let stream=request.httpBodyStream{
                    stream.open();defer{stream.close()};var buffer=[UInt8](repeating:0,count:16384)
                    while true {let n=stream.read(&buffer,maxLength:buffer.count);if n<=0{break};bytes.append(contentsOf:buffer.prefix(n))}
                }
                let tag="\""+UUID().uuidString+"\"";Self.objects[name]=(bytes,tag);headers["ETag"]=tag;status=201
            }
        case "MOVE" where Self.ignorePUTConditions: status=409
        case "MOVE":
            if let header = request.value(forHTTPHeaderField: "Destination"),
               let target = URL(string: header)?.lastPathComponent, let object = Self.objects[name] {
                if Self.objects[target] != nil && request.value(forHTTPHeaderField: "Overwrite") == "F" { status = 412 }
                else { Self.objects[target] = object; Self.objects[name] = nil; status = 201 }
            } else { status = 404 }
        case "DELETE":Self.objects[name]=nil;status=204
        default:status=405
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class SyncTests:XCTestCase {
    func testMissingETagPublishesAndReadsUniqueSnapshots() async throws {
        FixtureDAV.objects = [:]
        FixtureDAV.omitETag = true
        defer { FixtureDAV.omitETag = false; FixtureDAV.objects = [:] }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureDAV.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var login = Login()
        login.server = "https://journal-fixture.invalid"
        login.phrase = "测试口令"
        let dav = try DAV(login, transport: session)
        let dir = try tempFolder()
        defer { try? files.removeItem(at: dir) }
        let first = Moment(), second = Moment(), third = Moment()
        for item in [first, second, third] {
            let batch = try await dav.exchange(items: [item], media: dir) { _ in }
            try files.removeItem(at: batch.folder)
        }
        XCTAssertEqual(FixtureDAV.objects.keys.filter { $0.hasPrefix("jinse-snapshot-") }.count, 3)
        let result = try await dav.exchange(items: [], media: dir) { _ in }
        defer { try? files.removeItem(at: result.folder) }
        XCTAssertEqual(Set(result.items.map(\.id)), Set([first.id, second.id, third.id]))
        XCTAssertEqual(FixtureDAV.objects.keys.filter { $0.hasPrefix("jinse-snapshot-") }.count, 3)
    }
    func testConcurrentNoETagIgnoringConditionalPUT() async throws {
        FixtureDAV.objects = [:]
        FixtureDAV.ignorePUTConditions = true
        FixtureDAV.omitETag = true
        defer {
            FixtureDAV.objects = [:]
            FixtureDAV.ignorePUTConditions = false
            FixtureDAV.omitETag = false
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureDAV.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var login = Login()
        login.server = "https://journal-fixture.invalid"
        login.phrase = "测试口令"
        let dav = try DAV(login, transport: session)
        let dir = try tempFolder()
        defer { try? files.removeItem(at: dir) }
        let seed = Moment(), a = Moment(), b = Moment()
        let first = try await dav.exchange(items: [seed], media: dir) { _ in }
        try files.removeItem(at: first.folder)
        async let fromA = dav.exchange(items: [a], media: dir) { _ in }
        async let fromB = dav.exchange(items: [b], media: dir) { _ in }
        let batches = try await [fromA, fromB]
        for batch in batches { try files.removeItem(at: batch.folder) }
        let restored = try await dav.exchange(items: [], media: dir) { _ in }
        defer { try? files.removeItem(at: restored.folder) }
        XCTAssertEqual(Set(restored.items.map(\.id)), Set([seed.id, a.id, b.id]))
    }
    func testTwoLibrariesConflictWrongKeyAndInterruptedPublication()async throws{
        let configuration=URLSessionConfiguration.ephemeral;configuration.protocolClasses=[FixtureDAV.self]
        let session=URLSession(configuration:configuration);defer{session.invalidateAndCancel()}
        var config=Login();config.server="https://journal-fixture.invalid";config.phrase="测试设备口令"
        let dav=try DAV(config,transport:session)
        let a=try tempFolder(),b=try tempFolder()
        defer{try? files.removeItem(at:a);try? files.removeItem(at:b)}
        let start=try await Samples.make(in:a)[0]
        let file=try XCTUnwrap(start.media.last?.file)
        XCTAssertTrue(start.media.contains(where: \.video))
        let one=try await dav.exchange(items:[start],media:a){_ in};defer{try? files.removeItem(at:one.folder)}
        let two=try await dav.exchange(items:[],media:b){_ in};defer{try? files.removeItem(at:two.folder)}
        try two.install(in:b);XCTAssertEqual(two.items,[start]);XCTAssertEqual(try digest(b.appending(path:file)),String(file.prefix(64)))
        var left=start.revised(),right=start.revised();left.body="在第一台继续写";right.deleted=true
        let upload=try await dav.exchange(items:[left],media:a){_ in};defer{try? files.removeItem(at:upload.folder)}
        let before = FixtureDAV.objects.filter { $0.key.hasPrefix("jinse-snapshot-") }.mapValues { $0.0 }
        config.phrase="错误口令"
        do{_=try await DAV(config,transport:session).exchange(items:[right],media:b){_ in};XCTFail("应拒绝错误口令")}catch{}
        XCTAssertEqual(FixtureDAV.objects.filter { $0.key.hasPrefix("jinse-snapshot-") }.mapValues { $0.0 },before)
        FixtureDAV.interrupt=true
        do{_=try await dav.exchange(items:[right],media:b){_ in};XCTFail("应保留旧清单")}catch{}
        FixtureDAV.interrupt=false
        XCTAssertEqual(FixtureDAV.objects.filter { $0.key.hasPrefix("jinse-snapshot-") }.mapValues { $0.0 },before)
        let retry=try await dav.exchange(items:[right],media:b){_ in};defer{try? files.removeItem(at:retry.folder)}
        XCTAssertEqual(Set(retry.items.map(\.id)),[left.id,right.id])
        let again=try await dav.exchange(items:[left],media:a){_ in};defer{try? files.removeItem(at:again.folder)}
        XCTAssertEqual(Set(again.items.map(\.id)),[left.id,right.id])
    }
}
