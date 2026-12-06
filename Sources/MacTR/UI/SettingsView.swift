// SettingsView.swift — Settings window (SwiftUI)
//
// Tabs: General | Display | magpie | Device | About
//
// Local state lives in SettingsModel (@Observable) rather than @State:
// @State's macro plugin ships only with the full Xcode toolchain, so a view
// using it can't build with the Homebrew Swift that local builds rely on.

import Observation
import ServiceManagement
import SwiftUI

@Observable
final class SettingsModel {
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var hardwareJPEG = JPEGEncoder.useHardware

    // magpie gateway — edited as drafts, applied on 保存. The key is read off
    // the main thread (loadAPIKey): the first read may wait on a Keychain prompt
    var gatewayURL = MagpieConfig.savedURL
    var apiKey = ""
    var savedGatewayURL = MagpieConfig.savedURL
    var savedAPIKey = ""
    var keyLoaded = false
    var probing = false
    var saving = false
    var gatewayStatus: String?
}

struct SettingsView: View {
    @Bindable var state: AppState
    @Bindable var model = SettingsModel()

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                generalSettings
            }

            Tab("Display", systemImage: "display") {
                displaySettings
            }

            Tab("magpie", systemImage: "point.3.connected.trianglepath.dotted") {
                magpieSettings
            }

            Tab("Device", systemImage: "cable.connector") {
                deviceSettings
            }

            Tab("About", systemImage: "info.circle") {
                aboutView
            }
        }
        .frame(width: 480, height: 380)
    }

    // MARK: - General Tab

    private var generalSettings: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at Login", isOn: $model.launchAtLogin)
                    .onChange(of: model.launchAtLogin) { _, newValue in
                        setLaunchAtLogin(newValue)
                    }
                Text("Requires .app bundle to work (not available in debug builds)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Refresh") {
                Picker("Interval", selection: $state.refreshInterval) {
                    Text("0.5s (default)").tag(0.5)
                    Text("1.0s").tag(1.0)
                    Text("2.0s").tag(2.0)
                }
                .onChange(of: state.refreshInterval) {
                    state.applySettings()
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Display Tab

    private var displaySettings: some View {
        Form {
            Section("Brightness") {
                HStack {
                    Slider(value: brightnessBinding, in: 1...10, step: 1) {
                        Text("Level")
                    }
                    Text("\(state.brightness)")
                        .monospacedDigit()
                        .frame(width: 24)
                }
                .onChange(of: state.brightness) {
                    state.applySettings()
                }
                Text("1 = original, 10 = maximum")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Encoding") {
                Toggle("Hardware JPEG encoding", isOn: $model.hardwareJPEG)
                    .onChange(of: model.hardwareJPEG) { _, on in
                        JPEGEncoder.useHardware = on
                        UserDefaults.standard.set(on, forKey: "hardwareJPEG")
                    }
                Text("Encode frames on Apple silicon's media engine: about half the CPU. Turn off if the display shows glitches")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - magpie Tab

    private var magpieSettings: some View {
        Form {
            Section("magpie 网关") {
                TextField("网关地址", text: $model.gatewayURL, prompt: Text(MagpieConfig.defaultURL))
                    .textContentType(.URL)
                SecureField("API Key", text: $model.apiKey, prompt: Text(model.keyLoaded ? "本机网关可留空" : "读取钥匙串…"))
                    .disabled(!model.keyLoaded)
                HStack {
                    Button("测试连接", action: probeGateway)
                        .disabled(model.probing || !model.keyLoaded)
                    Button("保存", action: saveGateway)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.saving || !model.keyLoaded || (model.gatewayURL == model.savedGatewayURL && model.apiKey == model.savedAPIKey))
                    Spacer()
                    if model.probing {
                        ProgressView().controlSize(.small)
                    }
                }
                if let gatewayStatus = model.gatewayStatus {
                    Text(gatewayStatus)
                        .font(.caption)
                        .foregroundStyle(gatewayStatus.hasPrefix("✗") ? .red : .green)
                }
            }

            Section {
                Text("地址留空即本机网关 \(MagpieConfig.defaultURL)。远程网关填网页 Key（magpie web 登录链接里 k= 的值）才有路由和用量；只填网关 Key 时只有订阅用量。Key 类型自动识别，保存在系统钥匙串中。保存后副屏约 1 秒内切换。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .task { await loadAPIKey() }
    }

    private func loadAPIKey() async {
        guard !model.keyLoaded else { return }
        let key = await Task.detached { MagpieConfig.apiKey }.value
        model.apiKey = key
        model.savedAPIKey = key
        model.keyLoaded = true
    }

    // MARK: - Device Tab

    private var deviceSettings: some View {
        Form {
            Section("Connection") {
                LabeledContent("Status") {
                    HStack {
                        Circle()
                            .fill(state.isConnected ? .green : .red)
                            .frame(width: 8, height: 8)
                        Text(state.isConnected ? "Connected" : "Disconnected")
                    }
                }

                if let info = state.deviceInfo {
                    LabeledContent("Resolution", value: "\(info.width) × \(info.height)")
                    LabeledContent("PM / SUB / FBL", value: "\(info.pm) / \(info.sub) / \(info.fbl)")
                    LabeledContent("PID", value: String(format: "0x%04X", info.pid))
                }

                if !state.isConnected {
                    Button("Reconnect") {
                        state.connect()
                    }
                }
            }

            Section("Statistics") {
                LabeledContent("Frames Sent", value: "\(state.frameCount)")
                LabeledContent("Last Frame", value: "\(state.lastFrameSize / 1024) KB")
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - About Tab

    private var aboutView: some View {
        VStack(spacing: 12) {
            Image(systemName: "display")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("MacTR")
                .font(.title)
                .fontWeight(.semibold)

            Text("macOS driver for Thermalright Trofeo Vision 9.16 LCD")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider().frame(width: 200)

            VStack(spacing: 4) {
                Text("Built with Swift 6.3 + libusb")
                Text("Protocol: LY Bulk (thermalright-trcc-linux)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()
        }
        .padding()
    }

    // MARK: - Helpers

    private func probeGateway() {
        model.probing = true
        model.gatewayStatus = nil
        let url = model.gatewayURL, key = model.apiKey
        Task {
            let result = await Task.detached { MagpieCollector.probe(url: url, apiKey: key) }.value
            model.gatewayStatus = result
            model.probing = false
        }
    }

    private func saveGateway() {
        model.saving = true
        let url = model.gatewayURL, key = model.apiKey
        Task {
            defer { model.saving = false }
            do {
                try await Task.detached { try MagpieConfig.save(url: url, apiKey: key) }.value
                model.savedGatewayURL = MagpieConfig.savedURL
                model.savedAPIKey = MagpieConfig.apiKey
                // Preserve edits made while the Keychain operation was pending.
                if model.gatewayURL == url { model.gatewayURL = model.savedGatewayURL }
                if model.apiKey == key { model.apiKey = model.savedAPIKey }
                model.gatewayStatus = "已保存 · 正在切换到 \(MagpieConfig.baseURL)"
            } catch {
                model.gatewayStatus = "✗ " + error.localizedDescription
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log("[Settings] Launch at login: \(error.localizedDescription)")
            model.launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { Double(state.brightness) },
            set: { state.brightness = Int($0) }
        )
    }
}
