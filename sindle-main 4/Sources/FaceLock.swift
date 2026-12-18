import SwiftUI
import AVFoundation
import Vision
import LocalAuthentication

/// Face Unlock (beta) for Spindle's private tabs (Tray, Notes, Tasks, Diary). It does NOT unlock the Mac.
/// Compares your face to photos taken at set-up using Apple's Vision feature prints.
/// This is a convenience lock, not strong security: a photo of you might fool it. Touch ID / password is always offered.
final class FaceLock: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = FaceLock()
    @Published var unlocked = false
    @Published var status = ""
    @Published var enrolled: Int
    @Published var threshold: Double { didSet { UserDefaults.standard.set(threshold, forKey: "s.faceThreshold") } }

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "spindle.face")
    private enum Mode { case idle, enrol(Int), verify }
    private var mode = Mode.idle
    private var prints: [VNFeaturePrintObservation]
    private var laContext: LAContext?
    private var lastTick = Date.distantPast
    private var hits = 0
    private var started = Date()

    // Face prints live in an owner-only (0600) file, not in UserDefaults. Older builds stored them
    // in UserDefaults; those are moved once and the defaults key is removed.
    private static var printsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spindle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("face-prints.plist")
    }

    private static func loadSaved() -> [VNFeaturePrintObservation] {
        var data = try? Data(contentsOf: printsURL)
        if data == nil, let legacy = UserDefaults.standard.array(forKey: "s.facePrints") as? [Data] {
            if let blob = try? PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0) {
                try? blob.write(to: printsURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: printsURL.path)
                data = blob
            }
            UserDefaults.standard.removeObject(forKey: "s.facePrints")
        }
        guard let data,
              let arr = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Data] else { return [] }
        return arr.compactMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: $0) }
    }

    @discardableResult
    private static func save(_ list: [VNFeaturePrintObservation]) -> Bool {
        let arr = list.compactMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: arr, format: .binary, options: 0) else { return false }
        do {
            try data.write(to: printsURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: printsURL.path)
            return true
        } catch { return false }
    }

    private override init() {
        prints = Self.loadSaved()
        enrolled = prints.count
        threshold = UserDefaults.standard.object(forKey: "s.faceThreshold") as? Double ?? 0.5
        super.init()
    }

    // MARK: public
    func startEnrol() { prints = []; post("Look at the camera…", enrolled: 0); startCamera(.enrol(8)) }
    func startVerify() { guard enrolled > 0, !unlocked else { return }; post("Looking for you…"); startCamera(.verify) }
    func lock() { stopCamera(); post("", unlocked: false) }
    func resetFace() {
        prints = []
        try? FileManager.default.removeItem(at: Self.printsURL)
        UserDefaults.standard.removeObject(forKey: "s.facePrints")
        stopCamera(); post("Face data removed", unlocked: false, enrolled: 0)
    }
    func usePassword() {
        NSApp.activate(ignoringOtherApps: true)
        let ctx = LAContext(); var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { post("No Touch ID or password available"); return }
        laContext = ctx
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Spindle's private tabs") { ok, _ in
            if ok { self.stopCamera(); self.post("Unlocked", unlocked: true) }
            self.laContext = nil
        }
    }

    // MARK: camera
    private func post(_ s: String, unlocked u: Bool? = nil, enrolled e: Int? = nil) {
        DispatchQueue.main.async {
            self.status = s
            if let u { self.unlocked = u }
            if let e { self.enrolled = e }
        }
    }
    private func startCamera(_ m: Mode) {
        NSApp.activate(ignoringOtherApps: true)
        AVCaptureDevice.requestAccess(for: .video) { ok in
            guard ok else { self.post("Camera access is off"); return }
            self.queue.async {
                self.mode = m; self.hits = 0; self.started = Date()
                if self.session.inputs.isEmpty, let dev = MirrorNSView.pickCamera(),
                   let input = try? AVCaptureDeviceInput(device: dev), self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                if self.session.outputs.isEmpty {
                    self.output.alwaysDiscardsLateVideoFrames = true
                    self.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    self.output.setSampleBufferDelegate(self, queue: self.queue)
                    if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
                }
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }
    private func stopCamera() { queue.async { self.mode = .idle; self.session.stopRunning() } }

    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        if case .idle = mode { return }
        guard Date().timeIntervalSince(lastTick) > 0.7, let pix = CMSampleBufferGetImageBuffer(sb) else { return }
        lastTick = Date()
        let faces = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pix, orientation: .up)
        try? handler.perform([faces])
        guard let box = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox,
              box.width > 0.15 else { timeoutCheck(); return }
        let fp = VNGenerateImageFeaturePrintRequest()
        // a little wider than the face itself, so the hairline and chin count too
        let wide = box.insetBy(dx: -box.width * 0.12, dy: -box.height * 0.12).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        fp.regionOfInterest = wide
        try? handler.perform([fp])
        guard let obs = fp.results?.first as? VNFeaturePrintObservation else { return }

        switch mode {
        case .enrol(let left):
            prints.append(obs)
            if left <= 1 {
                if Self.save(prints) {
                    mode = .idle; session.stopRunning()
                    post("Face saved. Turn on the lock in Settings.", enrolled: prints.count)
                } else {
                    post("Could not save face data")
                }
            } else {
                mode = .enrol(left - 1)
                post("Keep looking, turn a little each time… \(8 - left + 1)/8", enrolled: prints.count)
            }
        case .verify:
            var best = Float.greatestFiniteMagnitude
            for p in prints { var d: Float = 0; if (try? p.computeDistance(&d, to: obs)) != nil { best = min(best, d) } }
            if Double(best) < min(max(threshold, 0.1), 2) {
                hits += 1
                if hits >= 2 { mode = .idle; session.stopRunning(); post("Unlocked", unlocked: true) }
            } else {
                hits = 0
                post(String(format: "Looking for you… score %.2f, needs under %.2f", Double(best), threshold))
                timeoutCheck()
            }
        case .idle: break
        }
    }
    private func timeoutCheck() {
        if case .verify = mode, Date().timeIntervalSince(started) > 10 {
            mode = .idle; session.stopRunning()
            post("No match. Use Touch ID or password.")
            return
        }
        if case .enrol = mode, Date().timeIntervalSince(started) > 20 {
            mode = .idle; session.stopRunning()
            post("Enrolment timed out. Try again.")
        }
    }
}

struct LockedPage: View {
    @ObservedObject var face: FaceLock
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "faceid").font(.system(size: 26)).foregroundStyle(.white)
            Text(face.status.isEmpty ? "Private tabs are locked" : face.status)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 8) {
                if face.enrolled > 0 { chip("Scan face") { face.startVerify() } }
                chip("Touch ID / password") { face.usePassword() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { face.startVerify() }
    }
    private func chip(_ t: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(.white.opacity(0.16)))
        }.buttonStyle(.plain)
    }
}
