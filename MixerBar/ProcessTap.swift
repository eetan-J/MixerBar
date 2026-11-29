import Accelerate
import AudioToolbox
import CoreAudio
import Foundation

/// Gain shared between the UI and the real-time audio thread.
/// A single aligned Float store/load is effectively atomic on Apple silicon and Intel,
/// which is all a volume control needs; a torn read would only last one buffer.
final class GainBox: @unchecked Sendable {
    var value: Float
    init(_ value: Float) { self.value = value }
}

/// Captures the audio of one or more processes with a Core Audio process tap,
/// mutes the original, and plays it back to the output device at a chosen gain.
///
/// No audio driver is installed: this uses the public process-tap API added in macOS 14.2.
/// The user is asked once for permission to capture app audio.
final class ProcessTap {
    let processObjectIDs: [AudioObjectID]
    let outputUID: String

    private let gain: GainBox
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "MixerBar.ProcessTap", qos: .userInteractive)

    /// Highest gain we allow (150 %). Output is clipped to avoid harsh distortion.
    static let maxGain: Float = 1.5

    init(processObjectIDs: [AudioObjectID], outputUID: String, gain: Float, label: String) throws {
        self.processObjectIDs = processObjectIDs
        self.outputUID = outputUID
        self.gain = GainBox(gain)

        do {
            try start(label: label)
        } catch {
            invalidate()
            throw error
        }
    }

    deinit { invalidate() }

    func setGain(_ value: Float) {
        gain.value = min(max(value, 0), Self.maxGain)
    }

    private func start(label: String) throws {
        // 1. A private tap on the app's audio. `.mutedWhenTapped` silences the original
        //    output so only our adjusted copy is heard.
        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.name = "MixerBar – \(label)"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped

        var newTap = AudioObjectID(kAudioObjectUnknown)
        try AudioHardwareCreateProcessTap(description, &newTap).check("Creating audio tap")
        tapID = newTap

        // 2. A private aggregate device: the tap is its input, the real output device its output.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MixerBar – \(label)",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString
                ]
            ]
        ]

        var newAggregate = AudioObjectID(kAudioObjectUnknown)
        try AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate).check("Creating aggregate device")
        aggregateID = newAggregate

        // 3. Real-time callback: copy tap input to device output, scaled by gain.
        let gainBox = gain
        var procID: AudioDeviceIOProcID?
        try AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, inInputData, _, outOutputData, _ in
            Self.render(input: inInputData, output: outOutputData, gain: gainBox.value)
        }.check("Creating audio callback")
        ioProcID = procID

        try AudioDeviceStart(aggregateID, procID).check("Starting audio")
    }

    /// Runs on the real-time audio thread: no allocation, no locks.
    private static func render(input: UnsafePointer<AudioBufferList>,
                               output: UnsafeMutablePointer<AudioBufferList>,
                               gain: Float) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        var g = gain
        var low: Float = -1
        var high: Float = 1

        for index in 0..<outputs.count {
            let outBuffer = outputs[index]
            guard let outData = outBuffer.mData else { continue }
            let outCount = Int(outBuffer.mDataByteSize) / MemoryLayout<Float>.size
            let outPtr = outData.assumingMemoryBound(to: Float.self)

            guard index < inputs.count, let inData = inputs[index].mData else {
                memset(outData, 0, Int(outBuffer.mDataByteSize))
                continue
            }

            let inCount = Int(inputs[index].mDataByteSize) / MemoryLayout<Float>.size
            let n = min(inCount, outCount)
            let inPtr = inData.assumingMemoryBound(to: Float.self)

            vDSP_vsmul(inPtr, 1, &g, outPtr, 1, vDSP_Length(n))
            if g > 1 {
                vDSP_vclip(outPtr, 1, &low, &high, outPtr, 1, vDSP_Length(n))
            }
            if n < outCount {
                (outPtr + n).update(repeating: 0, count: outCount - n)
            }
        }
    }

    /// Stops audio and tears down the aggregate device and tap. Safe to call twice.
    func invalidate() {
        if aggregateID.isValid {
            if let procID = ioProcID {
                _ = AudioDeviceStop(aggregateID, procID)
                _ = AudioDeviceDestroyIOProcID(aggregateID, procID)
                ioProcID = nil
            }
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID.isValid {
            _ = AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}
