import AVFoundation
import Foundation

/// One foreground, user-initiated utterance. Local recognition remains available.
final class CloudListening {
    private let stream: AsyncStream<Data>
    private let sink: AsyncStream<Data>.Continuation
    private var job: Task<Void,Never>?
    private let converter: AVAudioConverter
    private let pcm: AVAudioFormat
    init?(input: AVAudioFormat) {
        guard let pcm = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:true),
              let converter = AVAudioConverter(from:input,to:pcm) else { return nil }
        self.pcm = pcm
        self.converter = converter
        let pair = AsyncStream<Data>.makeStream(bufferingPolicy:.bufferingNewest(24))
        stream = pair.stream
        sink = pair.continuation
    }
    func append(_ buffer:AVAudioPCMBuffer) {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength)*16000/buffer.format.sampleRate)+2
        guard let output=AVAudioPCMBuffer(pcmFormat:pcm,frameCapacity:capacity) else { return }
        var provided = false
        var error:NSError?
        converter.convert(to:output,error:&error) { _, status in
            status.pointee = provided ? .noDataNow : .haveData
            if provided { return nil }; provided = true; return buffer
        }
        if error == nil, output.frameLength>0, let samples=output.int16ChannelData?[0] {
            sink.yield(Data(bytes:samples,count:Int(output.frameLength)*2))
        }
    }
    func stop() { sink.finish(); job?.cancel() }
    /// A nil result detaches a failed stream from this listening window.
    /// Cancelling an obsolete window must never reset its replacement.
    func start(onEnd: @escaping (String?) -> Void) {
        job = Task {
            do {
                let data = try await BackendAccess.send("sessions",method:"POST")
                guard let sid = (try JSONSerialization.jsonObject(with:data) as? [String:String])?["id"] else {
                    throw URLError(.cannotParseResponse)
                }
                defer { Task { _ = try? await BackendAccess.send("sessions/"+sid,method:"DELETE") } }
                try Task.checkCancellation()
                var request = try BackendAccess.request("sessions/"+sid+"/voice",method:"GET")
                guard var parts=URLComponents(url:request.url!,resolvingAgainstBaseURL:false) else { throw URLError(.badURL) }
                parts.scheme = parts.scheme?.lowercased() == "https" ? "wss" : "ws"
                request.url = parts.url
                let socket=BackendAccess.session.webSocketTask(with:request)
                socket.resume()
                defer { socket.cancel(with:.goingAway,reason:nil) }
                let sender = Task {
                    for await block in stream { try await socket.send(.data(block)) }
                }
                defer { sender.cancel() }
                try await withTaskCancellationHandler {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        if case .string(let string) = message,
                           let event = try JSONSerialization.jsonObject(with:Data(string.utf8)) as? [String:Any],
                           event["final"] as? Bool == true, let text=event["text"] as? String {
                            await MainActor.run { onEnd(text) }; return
                        }
                    }
                } onCancel: { socket.cancel(with:.goingAway,reason:nil) }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { onEnd(nil) }
            }
        }
    }
}
