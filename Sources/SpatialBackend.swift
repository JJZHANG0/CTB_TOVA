import Foundation
import CoreImage
import UIKit
import Security

enum BackendAccess {
    static let account: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.tova.spatial.backend",kSecAttrAccount as String:"device"]
    static func save(_ value: String) {
        SecItemDelete(account as CFDictionary)
        guard !value.isEmpty else { return }
        var record = account
        record[kSecValueData as String] = Data(value.utf8)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(record as CFDictionary,nil)
    }
    static func request(_ path: String, method: String, body: [String:Any]? = nil) throws -> URLRequest {
        guard let base = UserDefaults.standard.string(forKey: "backendURL").flatMap(URL.init(string:)),
              base.host != nil, base.scheme == "https" || (base.scheme == "http" && ["localhost","127.0.0.1"].contains(base.host ?? "")) else { throw URLError(.badURL) }
        var query = account
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&result) == errSecSuccess, let data = result as? Data,
              let token = String(data:data,encoding:.utf8) else { throw URLError(.userAuthenticationRequired) }
        var req = URLRequest(url:base.appendingPathComponent("api/v1/" + path))
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("Bearer " + token, forHTTPHeaderField:"Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        return req
    }
    static func send(_ path:String, method:String, body:[String:Any]? = nil) async throws -> Data {
        let (data,response) = try await URLSession.shared.data(for:request(path,method:method,body:body))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }
}

final class SpatialBackend {
    private var sid: String?
    private var generation = UUID()
    private var job: Task<Void,Never>?
    private var last = Date.distantPast
    private var fingerprint: UInt64?
    private var mostRecentHash: UInt64?
    private var signature = ""
    private let renderer = CIContext()
    private var latest: (CVPixelBuffer,String,Date)?
    var output: ((String,Bool) -> Void)?
    var failure: (() -> Void)?
    func stop() {
        generation = UUID()
        job?.cancel(); job = nil
        latest = nil; fingerprint = nil; mostRecentHash = nil; signature = ""; last = .distantPast
        if let sid { Task { _ = try? await BackendAccess.send("sessions/" + sid,method:"DELETE") } }
        sid = nil
    }
    func observe(_ buffer:CVPixelBuffer, local:String) {
        guard UserDefaults.standard.bool(forKey:"cloudVision") else { return }
        latest = (buffer,local,Date())
        mostRecentHash = FrameFingerprint.make(buffer)
        let changed = fingerprint.map { (($0 ^ (mostRecentHash ?? $0)).nonzeroBitCount >= 14) } ?? true
        let elapsed = -last.timeIntervalSinceNow
        guard job == nil, elapsed >= (signature == local && !changed ? 12 : 2) else { return }
        submit(question:nil)
    }
    func ask(_ text:String) -> Bool {
        guard UserDefaults.standard.bool(forKey:"cloudVision"), let latest, -latest.2.timeIntervalSinceNow < 3 else { return false }
        job?.cancel()
        submit(question:text)
        return true
    }
    private func submit(question:String?) {
        guard let (buffer, local, captured) = latest else { return }
        last = Date(); signature = local; fingerprint = mostRecentHash
        let run = generation
        let sourceHash = mostRecentHash
        job = Task { @MainActor in
            defer { if generation == run && !Task.isCancelled { job = nil } }
            do {
                if sid == nil {
                    let data = try await BackendAccess.send("sessions",method:"POST")
                    guard let id = (try JSONSerialization.jsonObject(with:data) as? [String:String])?["id"] else { throw URLError(.cannotParseResponse) }
                    guard generation == run && !Task.isCancelled else {
                        _ = try? await BackendAccess.send("sessions/"+id,method:"DELETE"); return
                    }
                    sid = id
                }
                guard let sid else { return }
                let jpeg = await Task.detached(priority:.utility) { [renderer] in
                    let input = CIImage(cvPixelBuffer:buffer).oriented(.right)
                    let scale = min(1,640/max(input.extent.width,input.extent.height))
                    let image = input.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
                    return renderer.jpegRepresentation(of:image,colorSpace:CGColorSpaceCreateDeviceRGB(),options:[.init(rawValue:kCGImageDestinationLossyCompressionQuality as String):0.65])
                }.value
                try Task.checkCancellation()
                guard let jpeg else { throw URLError(.cannotDecodeContentData) }
                let payload:[String:Any] = ["jpeg":jpeg.base64EncodedString(),"local":local,"frame":UUID().uuidString,"captured":captured.timeIntervalSince1970,"question":question ?? ""]
                let data = try await BackendAccess.send("sessions/"+sid+(question == nil ? "/frames" : "/query"),method:"POST",body:payload)
                guard generation == run, !Task.isCancelled, -captured.timeIntervalSinceNow < 9,
                      let record = try JSONSerialization.jsonObject(with:data) as? [String:Any], let summary = record["summary"] as? String else { return }
                if let sourceHash, let mostRecentHash, (sourceHash ^ mostRecentHash).nonzeroBitCount >= 18 { return }
                output?(summary, question != nil)
            } catch {
                if generation == run && !Task.isCancelled { failure?() }
            }
        }
    }
}
