import AppKit
import SwiftUI

private final class BillingTransportFixture: URLProtocol {
    static var response = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.path == "/functions/v1/pro-billing" && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        precondition(request.value(forHTTPHeaderField: "apikey") == "sb_publishable_fake_test_key")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Self.response)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main @MainActor struct ProBillingPreviewTests {
    static let account = "11111111-1111-4111-8111-111111111111"
    static func fixture(active: Bool, renew: Bool, pending: Bool = false, test: Bool = false,
                        url: URL? = nil, accountID: String = "11111111-1111-4111-8111-111111111111") -> ProBillingSnapshot {
        let expiry: Int64? = active ? 1_798_790_400_000 : nil
        return ProBillingSnapshot(account: accountID, test: test, active: active, expiresAt: expiry,
                                  autoRenew: renew, nextCharge: renew ? expiry : nil, amount: "249.00", currency: "RUB",
                                  terms: ProBillingClient.terms, checkoutAvailable: true, pending: pending,
                                  checkoutURL: url, reconciliationRequired: nil)
    }

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        precondition(!ProBillingClient.releaseEnabled && ProBillingClient.terms == "focuselle_pro_monthly_v2")
        _ = try fixture(active: false, renew: false).validated(accountID: account)
        _ = try fixture(active: true, renew: true).validated(accountID: account)
        for bad in [fixture(active: false, renew: false, test: true),
                    fixture(active: true, renew: true, accountID: "22222222-2222-4222-8222-222222222222"),
                    fixture(active: false, renew: true),
                    fixture(active: false, renew: false, pending: true, url: URL(string: "https://evil.invalid")),
                    fixture(active: false, renew: false, pending: false, url: URL(string: "https://yoomoney.ru/test"))] {
            do { _ = try bad.validated(accountID: account); preconditionFailure("Accepted invalid billing reply") }
            catch ProEntitlementFailure.invalid {}
        }
        let project=SupabaseProject(url:"https://abcdefghijklmnopqrst.supabase.co",key:"sb_publishable_fake_test_key")!
        let auth=AccountSession(token:"fixture",expiresAt:Date().timeIntervalSince1970+600,account:AccountIdentity(id:account,username:"fixture"))
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[BillingTransportFixture.self]
        let client=URLSession(configuration:config)
        defer { client.invalidateAndCancel() }
        for action in [ProBillingClient.Action.status,.checkout,.cancel,.refresh] {
            BillingTransportFixture.response=try JSONEncoder().encode(fixture(active:true,renew:action != .cancel))
            let result=try await ProBillingClient.send(project:project,session:auth,action:action,consent:true,transport:client)
            precondition(result.active && result.autoRenew == (action != .cancel))
        }
        BillingTransportFixture.response=try JSONEncoder().encode(fixture(active:true,renew:true,test:true))
        do { _=try await ProBillingClient.send(project:project,session:auth,action:.status,transport:client);preconditionFailure("Accepted sandbox response") }
        catch ProEntitlementFailure.invalid {}
        let output=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/billing-previews")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixtures: [(String, ProBillingSnapshot)] = [
            ("checkout", fixture(active: false, renew: false)),
            ("active", fixture(active: true, renew: true)),
            ("cancelled", fixture(active: true, renew: false)),
            ("pending", fixture(active: false, renew: false, pending: true))
        ]
        for (name, snapshot) in fixtures {
            for dark in [false,true] {
                let palette=FocusPalette(phase:.focus,dark:dark,style:.focuselle)
                let size=CGSize(width:560,height:430)
                let content=VStack(alignment:.leading,spacing:20){
                    Text("Focuselle Pro").font(.system(size:28,weight:.medium)).foregroundStyle(palette.ink)
                    BillingDetailsView(snapshot:snapshot,palette:palette,russian:true,locale:Locale(identifier:"ru_RU"),
                                       busy:false,onCheckout:{_ in},onCancel:{},onRefresh:{})
                    Spacer(minLength:0)
                }.padding(24).frame(width:size.width,height:size.height,alignment:.topLeading)
                    .background(palette.background).environment(\.colorScheme,dark ? .dark : .light)
                let host=NSHostingView(rootView:content)
                let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
                window.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
                window.contentView=host
                window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for:.milliseconds(180))
                guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                host.cacheDisplay(in:host.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+(dark ? "-dark.png":"-light.png")))
                window.orderOut(nil)
            }
        }
        print("PASS native billing validation, no live checkout enabled, eight actual SwiftUI previews")
    }
}
