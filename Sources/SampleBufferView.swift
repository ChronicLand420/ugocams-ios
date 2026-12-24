import UIKit
import AVFoundation
import WebRTC

/// A view backed by AVSampleBufferDisplayLayer: shows WebRTC frames and can be floated with PiP.
final class SampleBufferView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    private(set) lazy var renderer: FrameRenderer = FrameRenderer(layer: self.displayLayer)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// Receives decoded WebRTC frames (VideoToolbox CVPixelBuffers) and enqueues them for immediate display.
final class FrameRenderer: NSObject, RTCVideoRenderer {
    private let layer: AVSampleBufferDisplayLayer
    private var format: CMVideoFormatDescription?
    private var lastWidth = 0
    private var lastHeight = 0
    private let lock = NSLock()
    private var lastFrame: TimeInterval = 0

    /// When the last decoded frame arrived (0 = none yet). Used for the NOT LIVE warning.
    var lastFrameTime: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return lastFrame
    }

    init(layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, let buffer = frame.buffer as? RTCCVPixelBuffer else { return }
        lock.lock(); lastFrame = Date().timeIntervalSince1970; lock.unlock()
        let pb = buffer.pixelBuffer
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        if format == nil || w != lastWidth || h != lastHeight {
            var f: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                         formatDescriptionOut: &f)
            format = f
            lastWidth = w
            lastHeight = h
        }
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                 formatDescription: format, sampleTiming: &timing,
                                                 sampleBufferOut: &sample)
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        DispatchQueue.main.async { [layer] in
            if layer.status == .failed || layer.requiresFlushToResumeDecoding { layer.flush() }
            layer.enqueue(sample)
        }
    }
}
