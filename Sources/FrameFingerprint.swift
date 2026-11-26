import CoreVideo

enum FrameFingerprint {
    /// Difference hash of the luma plane; insensitive to uniform exposure changes.
    static func make(_ frame: CVPixelBuffer) -> UInt64? {
        guard CVPixelBufferGetPlaneCount(frame)>0, CVPixelBufferLockBaseAddress(frame,.readOnly)==kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame,.readOnly) }
        guard let base=CVPixelBufferGetBaseAddressOfPlane(frame,0) else { return nil }
        let w=CVPixelBufferGetWidthOfPlane(frame,0), h=CVPixelBufferGetHeightOfPlane(frame,0)
        let stride=CVPixelBufferGetBytesPerRowOfPlane(frame,0)
        var hash:UInt64=0
        for y in 0..<8 {
            let row=base.advanced(by:(2*y+1)*h/16*stride).assumingMemoryBound(to:UInt8.self)
            for x in 0..<8 {
                hash = (hash << 1) | (row[(2*x+1)*w/18] > row[(2*x+3)*w/18] ? 1 : 0)
            }
        }
        return hash
    }
}
