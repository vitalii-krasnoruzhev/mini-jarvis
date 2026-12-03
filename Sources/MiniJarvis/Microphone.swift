import AVFoundation
import Speech
import MiniJarvisCore

/// Records from one chosen microphone without touching the sound output.
/// Recording from Bluetooth headphones puts them into call mode; leaving it cuts off the beginning of the reply.
final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.mini-jarvis.microphone")
    private var session: AVCaptureSession?      // only on the queue
    private var request: SFSpeechAudioBufferRecognitionRequest?  // only on the queue
    private var onSound: (@Sendable () -> Void)?

    static func choose(preferMac: Bool) -> AVCaptureDevice? {
        let usual = AVCaptureDevice.default(for: .audio)
        guard preferMac, usual.map({ isBluetooth($0.transportType) }) ?? true else { return usual }
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return all.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) && $0.isConnected && !$0.isSuspended } ?? usual
    }
    private static func isBluetooth(_ type: Int32) -> Bool {
        type == Int32(bitPattern: kAudioDeviceTransportTypeBluetooth) || type == Int32(bitPattern: kAudioDeviceTransportTypeBluetoothLE)
    }
    func start(_ device: AVCaptureDevice, request: SFSpeechAudioBufferRecognitionRequest, onSound: @escaping @Sendable () -> Void) throws {
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession(), output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                AVLinearPCMIsNonInterleaved: false]
        guard session.canAddInput(input), session.canAddOutput(output) else { throw MiniError.message("Нет доступного микрофона.") }
        session.addInput(input); session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        queue.async { self.session = session; self.request = request; self.onSound = onSound; session.startRunning() }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        request?.appendAudioSampleBuffer(sampleBuffer)
        onSound?(); onSound = nil
    }
    /// Everything recorded so far is delivered before the request is told that the sound has ended.
    func stop() {
        queue.async { self.session?.stopRunning(); self.session = nil; self.request?.endAudio(); self.request = nil; self.onSound = nil }
    }
}
