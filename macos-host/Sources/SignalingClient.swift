import Foundation
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO

/// WebSocket client that interfaces with the ChemFoam server.
///
/// Binary frame format sent to the server:  [kind: UInt8][timestampMicros: UInt64 BE][payload]
///   kind 1 = H.264 keyframe (Annex B, with SPS/PPS), 2 = H.264 delta frame, 3 = JPEG (fallback)
public class SignalingClient: NSObject, URLSessionWebSocketDelegate {
    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    public var serverURL: URL
    public var isConnected = false

    private let encoder = H264Encoder()
    private let ciContext = CIContext(options: [CIContextOption.useSoftwareRenderer: false])
    private let jpegQueue = DispatchQueue(label: "com.chemfoam.jpeg", qos: .userInteractive)
    private var isSendingJpeg = false
    private var lastJpegTime: Double = 0
    private var frameCount: Int = 0
    private var bytesSinceLog: Int = 0

    // Which encodings viewers currently need (set by the server)
    private var wantH264 = false
    private var wantJpeg = false

    // Last captured frame, re-encoded on keyframe requests when the screen is static
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastFrameAt: Double = 0

    // Cursor position streaming
    private var cursorTimer: DispatchSourceTimer?
    private var lastCursor = CGPoint(x: -1, y: -1)

    public init(serverURL: URL = URL(string: "ws://127.0.0.1:3000")!) {
        self.serverURL = serverURL
        super.init()
        self.urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: OperationQueue.main)
        self.setupFrameStreaming()
        self.startCursorStreaming()
    }

    private func setupFrameStreaming() {
        encoder.onEncoded = { [weak self] data, isKey, micros in
            guard let self = self else { return }
            self.sendFrame(kind: isKey ? 1 : 2, timestamp: micros, payload: data)
        }

        // Runs on ScreenCaptureManager.captureQueue (serial)
        ScreenCaptureManager.shared.onFrameCaptured = { [weak self] pixelBuffer, pts in
            guard let self = self, self.isConnected else { return }
            self.lastPixelBuffer = pixelBuffer
            self.lastFrameAt = ProcessInfo.processInfo.systemUptime

            if self.wantH264 {
                self.encoder.encode(pixelBuffer, pts: pts)
            }
            if self.wantJpeg {
                self.encodeJpeg(pixelBuffer, pts: pts)
            }
        }
    }

    private func encodeJpeg(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let now = ProcessInfo.processInfo.systemUptime
        // JPEG fallback is bandwidth-heavy: cap at 30 FPS and never queue more than one frame
        guard !isSendingJpeg, now - lastJpegTime >= 1.0 / 30.0 else { return }
        isSendingJpeg = true
        lastJpegTime = now
        jpegQueue.async {
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let options: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(rawValue: "kCGImageDestinationLossyFactor"): 0.35
            ]
            guard let jpeg = self.ciContext.jpegRepresentation(of: ciImage, colorSpace: CGColorSpaceCreateDeviceRGB(), options: options) else {
                self.isSendingJpeg = false
                return
            }
            self.sendFrame(kind: 3, timestamp: wallClockMicros(forHostTime: pts), payload: jpeg) {
                self.isSendingJpeg = false
            }
        }
    }

    private func sendFrame(kind: UInt8, timestamp: UInt64, payload: Data, completion: (() -> Void)? = nil) {
        guard let task = webSocketTask, isConnected else {
            completion?()
            return
        }
        var message = Data(capacity: payload.count + 9)
        message.append(kind)
        withUnsafeBytes(of: timestamp.bigEndian) { message.append(contentsOf: $0) }
        message.append(payload)

        frameCount += 1
        bytesSinceLog += message.count
        if frameCount % 300 == 0 {
            print("📡 [Host] Streamed \(frameCount) frames (avg \(bytesSinceLog / 300 / 1024) KB/frame, \(kind == 3 ? "JPEG" : "H.264"))")
            bytesSinceLog = 0
        }

        task.send(.data(message)) { _ in completion?() }
    }

    /// Force a keyframe. If the screen is static (no new frames from ScreenCaptureKit),
    /// re-encode the last captured frame so new / recovering viewers get a picture immediately.
    private func handleKeyframeRequest() {
        encoder.requestKeyframe()
        ScreenCaptureManager.shared.captureQueue.asyncAfter(deadline: .now() + 0.05) {
            guard self.wantH264, let pb = self.lastPixelBuffer,
                  ProcessInfo.processInfo.systemUptime - self.lastFrameAt > 0.04 else { return }
            self.lastFrameAt = ProcessInfo.processInfo.systemUptime
            self.encoder.encode(pb, pts: CMClockGetTime(CMClockGetHostTimeClock()))
        }
    }

    /// Stream the Mac's real cursor position at 120 Hz so viewers can draw it instantly,
    /// including when someone moves the mouse physically on the Mac.
    private func startCursorStreaming() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isConnected, self.wantH264 || self.wantJpeg else { return }
            guard let location = CGEvent(source: nil)?.location else { return }
            if abs(location.x - self.lastCursor.x) < 0.5 && abs(location.y - self.lastCursor.y) < 0.5 { return }
            self.lastCursor = location
            let size = InputInjector.shared.screenSize
            let x = (Double(location.x / size.width) * 10000).rounded() / 10000
            let y = (Double(location.y / size.height) * 10000).rounded() / 10000
            self.send(["type": "cursor", "x": x, "y": y])
        }
        timer.resume()
        cursorTimer = timer
    }

    private var reconnectScheduled = false

    public func connect() {
        print("[Signaling] Connecting to \(serverURL.host ?? "server"):\(serverURL.port ?? 0)...")
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        isSendingJpeg = false
        let request = URLRequest(url: serverURL)
        let task = urlSession!.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
        webSocketTask = task
        task.resume()
        listenForMessages(on: task)
    }

    /// Both the close delegate and the receive-failure path can fire for one drop; reconnect only once.
    private func scheduleReconnect() {
        DispatchQueue.main.async {
            guard !self.reconnectScheduled else { return }
            self.reconnectScheduled = true
            print("🔴 [Signaling] Disconnected. Reconnecting in 2s...")
            self.updateCaptureDemand(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.reconnectScheduled = false
                self.connect()
            }
        }
    }

    // URLSessionWebSocketDelegate: Called when connection is officially established
    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        print("🟢 [Signaling] WebSocket connection established!")
        self.isConnected = true
        self.lastCursor = CGPoint(x: -1, y: -1)
        self.send(["type": "register_host"])

        // Don't record yet — only verify permission. Recording starts when a viewer connects.
        if !accessVerified {
            Task {
                do {
                    try await ScreenCaptureManager.shared.verifyAccess()
                    self.accessVerified = true
                    self.warmUpEncoder()
                    print("[ScreenCapture] Permission OK — standby; capture started on demand only while a viewer is connected (menu-bar indicator hidden when idle)")
                } catch {
                    print("❌ [ScreenCapture] Failed to start capture: \(error.localizedDescription)")
                    print("   Grant Screen Recording permission to ChemFoam in System Settings → Privacy & Security, then restart it.")
                }
            }
        }
    }

    private var accessVerified = false

    /// The hardware encoder takes ~3 s to initialise the first time. Encode one blank frame at
    /// startup (no screen recording involved) so the first viewer gets a picture immediately.
    private func warmUpEncoder() {
        ScreenCaptureManager.shared.captureQueue.async {
            var buffer: CVPixelBuffer?
            let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            guard CVPixelBufferCreate(nil, 1440, 900, kCVPixelFormatType_32BGRA, attrs, &buffer) == kCVReturnSuccess,
                  let pb = buffer else { return }
            let warm = H264Encoder()
            let done = DispatchSemaphore(value: 0)
            warm.onEncoded = { _, _, _ in done.signal() }
            let start = Date()
            warm.encode(pb, pts: CMClockGetTime(CMClockGetHostTimeClock()))
            _ = done.wait(timeout: .now() + 10)
            warm.invalidate()
            print("[H264] Encoder warmed up in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        }
    }
    private var idleStopWork: DispatchWorkItem?

    /// Start capturing when viewers need the screen; stop shortly after the last one leaves,
    /// so macOS's purple screen-recording indicator only shows during a real session.
    private func updateCaptureDemand(_ needed: Bool) {
        DispatchQueue.main.async {
            self.idleStopWork?.cancel()
            self.idleStopWork = nil
            ScreenCaptureManager.shared.shouldCapture = needed
            if needed {
                Task {
                    do {
                        try await ScreenCaptureManager.shared.startCapture(fps: 60)
                    } catch {
                        print("❌ [ScreenCapture] Failed to start capture: \(error.localizedDescription)")
                        if !ScreenCaptureManager.isPermissionError(error) {
                            ScreenCaptureManager.shared.scheduleRestart(after: 5.0)
                        }
                    }
                }
            } else {
                let work = DispatchWorkItem {
                    guard !ScreenCaptureManager.shared.shouldCapture else { return }
                    Task { await ScreenCaptureManager.shared.stopCapture() }
                    ScreenCaptureManager.shared.captureQueue.async { self.lastPixelBuffer = nil }
                }
                self.idleStopWork = work
                // Short grace period so a quick reload doesn't flicker the indicator
                DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
            }
        }
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard webSocketTask === self.webSocketTask else { return }
        self.isConnected = false
        scheduleReconnect()
    }

    private func listenForMessages(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self else { return }
            // Ignore callbacks from a stale (replaced) connection
            guard task === self.webSocketTask else { return }

            switch result {
            case .failure(let error):
                if self.isConnected {
                    print("[Signaling] Receive error: \(error.localizedDescription)")
                }
                self.isConnected = false
                self.scheduleReconnect()

            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleMessage(text)
                case .data:
                    break
                @unknown default:
                    break
                }
                self.listenForMessages(on: task)
            }
        }
    }

    private func handleMessage(_ jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return
        }

        switch type {
        case "remote_input":
            if let input = json["input"] as? [String: Any] {
                self.processRemoteInput(input)
            }
        case "streams":
            let h264 = json["h264"] as? Bool ?? false
            let jpeg = json["jpeg"] as? Bool ?? false
            ScreenCaptureManager.shared.captureQueue.async {
                let h264Started = h264 && !self.wantH264
                self.wantH264 = h264
                self.wantJpeg = jpeg
                if h264Started { self.handleKeyframeRequest() }
            }
            updateCaptureDemand(h264 || jpeg)
            print("[Signaling] Viewers need: \(h264 ? "H.264 " : "")\(jpeg ? "JPEG" : "")\(!h264 && !jpeg ? "nothing (idle)" : "")")
        case "keyframe":
            handleKeyframeRequest()
        case "clock_ping":
            // Echo the viewer's ping with our wall-clock time so it can compute its clock offset
            var reply = json
            reply["type"] = "clock_pong"
            reply["h"] = Date().timeIntervalSince1970 * 1000
            send(reply)
        case "bitrate":
            if let bps = json["bps"] as? Int {
                encoder.setBitrate(bps)
            }
        default:
            break
        }
    }

    private func processRemoteInput(_ input: [String: Any]) {
        guard let inputType = input["type"] as? String else { return }

        switch inputType {
        case "mouse_move":
            if let x = input["x"] as? Double, let y = input["y"] as? Double {
                InputInjector.shared.moveMouse(normalizedX: x, normalizedY: y)
            }

        case "mouse_down":
            let button = input["button"] as? Int ?? 0
            let x = input["x"] as? Double
            let y = input["y"] as? Double
            InputInjector.shared.setMouseButton(button: button, isDown: true, normalizedX: x, normalizedY: y)

        case "mouse_up":
            let button = input["button"] as? Int ?? 0
            let x = input["x"] as? Double
            let y = input["y"] as? Double
            InputInjector.shared.setMouseButton(button: button, isDown: false, normalizedX: x, normalizedY: y)

        case "mouse_click":
            let button = input["button"] as? Int ?? 0
            let x = input["x"] as? Double
            let y = input["y"] as? Double
            InputInjector.shared.clickMouse(button: button, normalizedX: x, normalizedY: y)

        case "wheel":
            let dx = input["deltaX"] as? Double ?? 0
            let dy = input["deltaY"] as? Double ?? 0
            InputInjector.shared.scroll(deltaX: dx, deltaY: dy)

        case "key_down", "key_up":
            let isDown = (inputType == "key_down")
            let code = input["code"] as? String
            let key = input["key"] as? String
            let modifiers = input["modifiers"] as? [String: Bool] ?? [:]
            InputInjector.shared.sendKey(code: code, key: key, isDown: isDown, modifiers: modifiers)

        case "text_input":
            if let text = input["text"] as? String {
                InputInjector.shared.typeText(text)
            }

        default:
            break
        }
    }

    private func send(_ dictionary: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let string = String(data: data, encoding: .utf8) else {
            return
        }
        webSocketTask?.send(.string(string)) { _ in }
    }
}
