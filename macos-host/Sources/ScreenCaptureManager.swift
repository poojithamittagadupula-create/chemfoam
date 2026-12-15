import Foundation
import ScreenCaptureKit
import CoreGraphics
import CoreMedia

/// Captures macOS display frames using Apple's modern ScreenCaptureKit framework
public class ScreenCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate {
    public static let shared = ScreenCaptureManager()

    private var stream: SCStream?
    public var isCapturing = false
    /// Whether anyone currently needs the screen. Capture (and macOS's purple recording indicator)
    /// only runs while this is true.
    public var shouldCapture = false
    private var isStarting = false
    /// Serial queue on which frames are delivered (and on which encoding is driven)
    public let captureQueue = DispatchQueue(label: "com.chemfoam.screencapture", qos: .userInteractive)
    public var onFrameCaptured: ((CVPixelBuffer, CMTime) -> Void)?

    /// Check if Screen Recording permission is granted
    public func checkScreenCaptureAccess() -> Bool {
        return CGPreflightScreenCaptureAccess()
    }

    /// Request Screen Recording permission
    public func requestScreenCaptureAccess() -> Bool {
        return CGRequestScreenCaptureAccess()
    }

    /// Start capturing the primary macOS display
    /// Confirms Screen Recording permission without recording (no menu-bar indicator).
    public func verifyAccess() async throws {
        _ = try await SCShareableContent.current
    }

    public func startCapture(fps: Int = 60) async throws {
        guard !isCapturing, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        // Fetch shareable displays
        let content = try await SCShareableContent.current
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw NSError(domain: "ChemFoam", code: 1, userInfo: [NSLocalizedDescriptionKey: "No display found"])
        }

        InputInjector.shared.updateScreenResolution(width: CGFloat(display.width), height: CGFloat(display.height))

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()

        // Capture at the display's point resolution (sharp text), capped at 1920 wide.
        // H.264 needs even dimensions.
        let targetWidth = min(display.width, 1920) & ~1
        let targetHeight = Int(Double(targetWidth) * Double(display.height) / Double(display.width)) & ~1

        config.width = targetWidth
        config.height = targetHeight
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = 5
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // The cursor is NOT baked into the video. Its position is streamed separately and drawn
        // by the viewer, so it moves instantly instead of waiting for the next video frame.
        config.showsCursor = false

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        try await newStream.startCapture()

        self.stream = newStream
        self.isCapturing = true
        // A viewer may have left while we were starting
        if !shouldCapture {
            await stopCapture()
            return
        }
        print("[ScreenCapture] \(fps) FPS capture started (\(targetWidth)x\(targetHeight))")
    }

    public func stopCapture() async {
        guard isCapturing, let stream = stream else { return }
        do {
            try await stream.stopCapture()
            self.stream = nil
            self.isCapturing = false
            print("[ScreenCapture] Screen capture stopped")
        } catch {
            print("[ScreenCapture] Error stopping capture: \(error)")
        }
    }

    // SCStreamOutput callback
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }

        // Only complete frames carry new pixels (idle / blank frames have no image)
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let rawStatus = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: rawStatus),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrameCaptured?(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    // SCStreamDelegate error callback — capture can be interrupted (display sleep, replayd restart,
    // another process using the same executable path, etc.). Automatically restart it.
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("[ScreenCapture] Stream stopped with error: \(error.localizedDescription). Restarting in 2s...")
        self.stream = nil
        self.isCapturing = false
        scheduleRestart()
    }

    private var restartScheduled = false

    /// True when capture failed because macOS refused Screen Recording permission (TCC)
    public static func isPermissionError(_ error: Error) -> Bool {
        let text = (error.localizedDescription + " \(error)").lowercased()
        return text.contains("declined") || text.contains("tcc") || text.contains("not authorized") || text.contains("permission")
    }

    /// Retry starting capture until it succeeds
    public func scheduleRestart(after delay: Double = 2.0) {
        guard !restartScheduled else { return }
        restartScheduled = true
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
            self.restartScheduled = false
            guard self.shouldCapture else { return }   // nobody watching: stay idle
            Task {
                do {
                    try await self.startCapture()
                } catch {
                    if ScreenCaptureManager.isPermissionError(error) {
                        // Retrying would make macOS show the permission dialog again and again
                        print("❌ [ScreenCapture] Screen Recording permission denied — not retrying. Approve it in System Settings, then restart ChemFoam.")
                        return
                    }
                    print("[ScreenCapture] Restart failed: \(error.localizedDescription). Retrying in 5s...")
                    self.scheduleRestart(after: 5.0)
                }
            }
        }
    }
}
