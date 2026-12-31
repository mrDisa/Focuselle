import Foundation
#if os(macOS)
import Darwin
#elseif os(Linux)
import Glibc
#endif

@main struct BrowserSnapshotModelTests {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let file=root.appendingPathComponent("snapshot.json")
        let browser="com.google.Chrome"
        func body(_ status:String="domain",_ timestamp:Any=1000.0,domain:String?="example.com",browserID:String=browser)->[String:Any] {
            var value:[String:Any]=["browserID":browserID,"observedAt":timestamp,"status":status]
            value["domain"]=domain
            return value
        }
        func data(_ value:[String:Any])throws->Data {try JSONSerialization.data(withJSONObject:value)}
        func decoded(_ value:[String:Any])throws->BrowserSnapshotRecord? {
            try BrowserSnapshotRecord.decode(data(value),browserID:browser)
        }
        let good=try decoded(body())!
        precondition(good.domain=="example.com")
        try data(body()).write(to:file)
        precondition(BrowserSnapshotRecord.read(file,browserID:browser)==good)
        let badCases=[
            body("private"), body("unknown",1000,domain:"example.com"),
            body("domain",true),body("domain","1000"),body("domain",1000,domain:"https://example.com/private"),
            body("domain",1000,domain:"example.com:123"),body("domain",1000,domain:"example.com",browserID:"another"),
            body("domain",1000,domain:nil)
        ]
        for item in badCases {let result=try decoded(item);precondition(result==nil)}
        var extra=body();extra["title"]="unneeded";let invalid=try decoded(extra);precondition(invalid==nil)
        let privateSignal=try decoded(body("unavailable",1000,domain:nil))!
        let newer=try decoded(body("domain",1001,domain:"new.example.com"))!
        let equalOther=try decoded(body("domain",1000,domain:"other.example.com"))!
        precondition(good.mergingLatest(privateSignal).domain==nil && privateSignal.mergingLatest(good).domain==nil)
        precondition(good.mergingLatest(equalOther).domain==nil && equalOther.mergingLatest(good).domain==nil)
        precondition(privateSignal.mergingLatest(newer).domain=="new.example.com")
        let symlink=root.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at:symlink,withDestinationURL:file)
        precondition(BrowserSnapshotRecord.read(symlink,browserID:browser)==nil)
        try Data(repeating:65,count:4097).write(to:file)
        precondition(BrowserSnapshotRecord.read(file,browserID:browser)==nil)
        let pipe=root.appendingPathComponent("pipe.json")
        precondition(pipe.path.withCString{mkfifo($0,0o600)}==0)
        precondition(BrowserSnapshotRecord.read(pipe,browserID:browser)==nil)
        precondition(BrowserSnapshotRecord.read(root,browserID:browser)==nil)
        print("PASS browser snapshot model: bounded regular files, private signal precedence, invalid data, symlink and FIFO rejection")
    }
}
