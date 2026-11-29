import CoreAudio
import Foundation

/// Error wrapper for Core Audio OSStatus codes.
struct CoreAudioError: LocalizedError {
    let status: OSStatus
    let context: String

    var errorDescription: String? {
        "\(context) failed (\(status.fourCharString))"
    }
}

extension OSStatus {
    /// Renders an OSStatus as its four-character code when printable, e.g. 'nope'.
    var fourCharString: String {
        let n = UInt32(bitPattern: self)
        let bytes = [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) {
            return "'" + String(bytes: bytes, encoding: .ascii)! + "'"
        }
        return String(self)
    }

    func check(_ context: String) throws {
        if self != noErr { throw CoreAudioError(status: self, context: context) }
    }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    var isValid: Bool { self != kAudioObjectUnknown }

    private func address(_ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads a fixed-size property value.
    func read<T>(_ selector: AudioObjectPropertySelector,
                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                 default defaultValue: T) throws -> T {
        var addr = address(selector, scope)
        var size = UInt32(MemoryLayout<T>.size)
        var value = defaultValue
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(self, &addr, 0, nil, &size, ptr)
        }
        try status.check("Reading property \(selector)")
        return value
    }

    /// Reads a CFString property.
    func readString(_ selector: AudioObjectPropertySelector) throws -> String {
        try read(selector, default: "" as CFString) as String
    }

    /// Reads a variable-length array property.
    func readArray<T>(_ selector: AudioObjectPropertySelector, of _: T.Type) throws -> [T] {
        var addr = address(selector)
        var size: UInt32 = 0
        try AudioObjectGetPropertyDataSize(self, &addr, 0, nil, &size).check("Sizing property \(selector)")
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let buffer = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { buffer.deallocate() }
        try AudioObjectGetPropertyData(self, &addr, 0, nil, &size, buffer).check("Reading property \(selector)")
        return Array(UnsafeBufferPointer(start: buffer, count: Int(size) / MemoryLayout<T>.stride))
    }
}

/// A process that Core Audio knows about (macOS 14.2+).
struct AudioProcess: Hashable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isPlaying: Bool
}

enum CoreAudioSystem {
    /// Every process currently registered with the audio system.
    static func processes() throws -> [AudioProcess] {
        let ids = try AudioObjectID.system.readArray(kAudioHardwarePropertyProcessObjectList, of: AudioObjectID.self)
        return ids.compactMap { id in
            guard let pid = try? id.read(kAudioProcessPropertyPID, default: pid_t(-1)), pid > 0 else { return nil }
            let bundleID = (try? id.readString(kAudioProcessPropertyBundleID)) ?? ""
            let running = (try? id.read(kAudioProcessPropertyIsRunningOutput, default: UInt32(0))) ?? 0
            return AudioProcess(objectID: id, pid: pid, bundleID: bundleID, isPlaying: running != 0)
        }
    }

    static func defaultOutputDevice() throws -> AudioObjectID {
        let id = try AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(kAudioObjectUnknown))
        guard id.isValid else { throw CoreAudioError(status: kAudioHardwareBadDeviceError, context: "Finding output device") }
        return id
    }

    static func deviceUID(_ device: AudioObjectID) throws -> String {
        try device.readString(kAudioDevicePropertyDeviceUID)
    }

    static func deviceName(_ device: AudioObjectID) -> String {
        (try? device.readString(kAudioObjectPropertyName)) ?? "Output"
    }

    /// Calls `handler` on the main queue whenever a system-level property changes.
    @discardableResult
    static func observe(_ selector: AudioObjectPropertySelector, handler: @escaping () -> Void) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: selector,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID.system, &addr, DispatchQueue.main) { _, _ in
            handler()
        }
        return status == noErr
    }
}
