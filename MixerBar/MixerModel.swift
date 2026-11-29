import AppKit
import Combine
import CoreAudio
import Foundation
import ServiceManagement

/// Saved per-app settings, keyed by the app's bundle identifier.
struct AppSetting: Codable, Equatable {
    var volume: Float = 1
    var muted = false

    var isDefault: Bool { !muted && abs(volume - 1) < 0.005 }
    var effectiveGain: Float { muted ? 0 : volume }
}

/// One row in the mixer: an app and the audio processes that belong to it.
struct MixerApp: Identifiable, Equatable {
    let id: String              // grouping key (usually the app's bundle ID)
    let name: String
    let icon: NSImage?
    var processObjectIDs: [AudioObjectID]
    var isPlaying: Bool
    var setting: AppSetting

    static func == (a: MixerApp, b: MixerApp) -> Bool {
        a.id == b.id && a.name == b.name && a.processObjectIDs == b.processObjectIDs
            && a.isPlaying == b.isPlaying && a.setting == b.setting
    }
}

@MainActor
final class MixerModel: ObservableObject {
    @Published private(set) var apps: [MixerApp] = []
    @Published private(set) var outputName = ""
    @Published private(set) var errorMessage: String?
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet { updateLoginItem() }
    }

    private var settings: [String: AppSetting] = [:]
    private var taps: [String: ProcessTap] = [:]
    private var outputUID = ""
    private var pollTimer: Timer?
    private let defaultsKey = "AppSettings.v1"
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init() {
        loadSettings()
        refreshOutputDevice()
        refresh()

        CoreAudioSystem.observe(kAudioHardwarePropertyProcessObjectList) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        CoreAudioSystem.observe(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            Task { @MainActor in self?.outputDeviceChanged() }
        }
        // "Is playing" has no system-wide notification, so check it gently every 2 seconds.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - User actions

    func setVolume(_ volume: Float, for id: String) {
        var setting = settings[id] ?? AppSetting()
        setting.volume = min(max(volume, 0), ProcessTap.maxGain)
        if setting.volume > 0.005 { setting.muted = false }
        update(setting, for: id)
    }

    func toggleMute(_ id: String) {
        var setting = settings[id] ?? AppSetting()
        setting.muted.toggle()
        update(setting, for: id)
    }

    func resetAll() {
        settings.removeAll()
        saveSettings()
        taps.values.forEach { $0.invalidate() }
        taps.removeAll()
        refresh()
    }

    // MARK: - Core logic

    private func update(_ setting: AppSetting, for id: String) {
        settings[id] = setting.isDefault ? nil : setting
        saveSettings()
        if let index = apps.firstIndex(where: { $0.id == id }) {
            apps[index].setting = setting
            syncTap(for: apps[index])
        }
    }

    /// Re-reads the process list and rebuilds the app rows.
    func refresh() {
        let processes: [AudioProcess]
        do {
            processes = try CoreAudioSystem.processes()
        } catch {
            errorMessage = "Couldn't read audio apps: \(error.localizedDescription)"
            return
        }

        var grouped: [String: MixerApp] = [:]
        for process in processes where process.pid != ownPID {
            guard let identity = AppIdentity.resolve(process) else { continue }
            var row = grouped[identity.key] ?? MixerApp(
                id: identity.key, name: identity.name, icon: identity.icon,
                processObjectIDs: [], isPlaying: false,
                setting: settings[identity.key] ?? AppSetting())
            row.processObjectIDs.append(process.objectID)
            row.isPlaying = row.isPlaying || process.isPlaying
            grouped[identity.key] = row
        }

        // Show apps that are playing, plus any app the user has already adjusted.
        let visible = grouped.values
            .filter { $0.isPlaying || !$0.setting.isDefault || taps[$0.id] != nil }
            .map { row -> MixerApp in
                var row = row
                row.processObjectIDs.sort()
                return row
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        // Remove taps for apps that have gone away.
        for id in taps.keys where grouped[id] == nil {
            taps[id]?.invalidate()
            taps[id] = nil
        }

        visible.forEach { syncTap(for: $0) }
        if visible != apps { apps = visible }
    }

    /// Creates, updates or removes the tap for one app so it matches its setting.
    private func syncTap(for app: MixerApp) {
        let setting = app.setting

        // At 100 % and unmuted we don't touch the app's audio at all.
        if setting.isDefault {
            taps[app.id]?.invalidate()
            taps[app.id] = nil
            return
        }

        if let tap = taps[app.id],
           tap.processObjectIDs == app.processObjectIDs,
           tap.outputUID == outputUID {
            tap.setGain(setting.effectiveGain)
            return
        }

        taps[app.id]?.invalidate()
        taps[app.id] = nil
        guard !outputUID.isEmpty, !app.processObjectIDs.isEmpty else { return }

        do {
            taps[app.id] = try ProcessTap(processObjectIDs: app.processObjectIDs,
                                          outputUID: outputUID,
                                          gain: setting.effectiveGain,
                                          label: app.name)
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't control \(app.name). Check that MixerBar is allowed under System Settings › Privacy & Security › Screen & System Audio Recording. (\(error.localizedDescription))"
        }
    }

    private func refreshOutputDevice() {
        guard let device = try? CoreAudioSystem.defaultOutputDevice(),
              let uid = try? CoreAudioSystem.deviceUID(device) else {
            outputUID = ""
            outputName = "No output device"
            return
        }
        outputUID = uid
        outputName = CoreAudioSystem.deviceName(device)
    }

    /// Headphones plugged in, AirPods connected, etc.: rebuild every tap on the new device.
    private func outputDeviceChanged() {
        refreshOutputDevice()
        taps.values.forEach { $0.invalidate() }
        taps.removeAll()
        apps.forEach { syncTap(for: $0) }
    }

    // MARK: - Persistence & login item

    private func loadSettings() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode([String: AppSetting].self, from: data) else { return }
        settings = saved
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private func updateLoginItem() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Couldn't change Launch at Login: \(error.localizedDescription)"
        }
    }
}
