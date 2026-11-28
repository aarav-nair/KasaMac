//
//  KasaViewModel.swift
//  KasaMac
//

import Foundation
import SwiftUI

@MainActor
final class KasaViewModel: ObservableObject {
    private enum DefaultsKey {
        static let isOptimizerEnabled = "kasa.optimizer.enabled"
        static let selectedPlugID = "kasa.optimizer.selectedPlugID"
        static let minimumBattery = "kasa.optimizer.minimumBattery"
        static let maximumBattery = "kasa.optimizer.maximumBattery"
        static let customPythonPath = "kasa.python.customPath"
        static let broadcastTarget = "kasa.network.broadcastTarget"
        static let kasaUsername = "kasa.auth.username"
    }

    private static let passwordAccount = "tplink_kasa_password"

    // MARK: - Published State

    @Published private(set) var plugs: [KasaPlug] = []
    @Published private(set) var hasDiscovered: Bool = false
    @Published private(set) var isDiscovering: Bool = false
    @Published private(set) var busyPlugIDs: Set<String> = []
    @Published var errorMessage: String?

    @Published private(set) var batteryState: BatteryState = .unavailable
    @Published private(set) var lastOptimizerAction: String?

    @Published var isOptimizerEnabled: Bool {
        didSet {
            defaults.set(isOptimizerEnabled, forKey: DefaultsKey.isOptimizerEnabled)
            lastCommandSentAt = nil
            lastSentOptimizerState = nil
            updateOptimizerLoop()
            if isOptimizerEnabled {
                Task { await evaluateOptimizer(force: true) }
            }
        }
    }

    @Published var selectedPlugID: String? {
        didSet {
            defaults.set(selectedPlugID, forKey: DefaultsKey.selectedPlugID)
            lastCommandSentAt = nil
            lastSentOptimizerState = nil
            if isOptimizerEnabled {
                Task { await evaluateOptimizer(force: true) }
            }
        }
    }

    @Published var minimumBattery: Int {
        didSet {
            let clamped = max(10, min(minimumBattery, maximumBattery - 5))
            if clamped != minimumBattery {
                minimumBattery = clamped
                return
            }
            defaults.set(minimumBattery, forKey: DefaultsKey.minimumBattery)
            if isOptimizerEnabled {
                Task { await evaluateOptimizer(force: false) }
            }
        }
    }

    @Published var maximumBattery: Int {
        didSet {
            let clamped = min(100, max(maximumBattery, minimumBattery + 5))
            if clamped != maximumBattery {
                maximumBattery = clamped
                return
            }
            defaults.set(maximumBattery, forKey: DefaultsKey.maximumBattery)
            if isOptimizerEnabled {
                Task { await evaluateOptimizer(force: false) }
            }
        }
    }

    @Published var customPythonPath: String
    @Published var broadcastTarget: String
    @Published var kasaUsername: String
    @Published var kasaPassword: String

    // MARK: - Services & Internals

    private let defaults: UserDefaults
    private let kasaService: KasaService
    private let batteryMonitor: BatteryMonitor

    private final class TaskHandle {
        private var task: Task<Void, Never>?

        func replace(with newTask: Task<Void, Never>?) {
            task?.cancel()
            task = newTask
        }

        deinit {
            task?.cancel()
        }
    }

    private let optimizerLoop = TaskHandle()
    private var isEvaluatingOptimizer = false
    private var lastCommandSentAt: Date?
    private var lastSentOptimizerState: Bool?
    private let commandCooldownSeconds: TimeInterval = 20

    var selectedPlug: KasaPlug? {
        guard let selectedPlugID else { return nil }
        return plugs.first { $0.id == selectedPlugID }
    }

    var detectedPythonPath: String? {
        kasaService.resolvedPythonPath(customPath: customPythonPath)
    }

    var menuBarIconName: String {
        isOptimizerEnabled && selectedPlug != nil ? "powerplug.fill" : "powerplug"
    }

    func saveSettings(
        username: String,
        password: String,
        customPythonPath: String,
        broadcastTarget: String
    ) {
        self.kasaUsername = username
        self.kasaPassword = password
        self.customPythonPath = customPythonPath
        self.broadcastTarget = broadcastTarget

        defaults.set(username, forKey: DefaultsKey.kasaUsername)
        defaults.set(customPythonPath, forKey: DefaultsKey.customPythonPath)
        defaults.set(broadcastTarget, forKey: DefaultsKey.broadcastTarget)

        if password.isEmpty {
            KeychainHelper.delete(account: Self.passwordAccount)
        } else {
            KeychainHelper.save(password, account: Self.passwordAccount)
        }
    }

    // MARK: - Lifecycle

    init(
        defaults: UserDefaults = .standard,
        kasaService: KasaService = KasaService(),
        autoStart: Bool = true
    ) {
        self.defaults = defaults
        self.kasaService = kasaService
        self.batteryMonitor = BatteryMonitor(startMonitoring: autoStart)

        let storedMin = defaults.object(forKey: DefaultsKey.minimumBattery) as? Int ?? 20
        let storedMax = defaults.object(forKey: DefaultsKey.maximumBattery) as? Int ?? 80
        let safeMin = max(10, min(storedMin, 90))
        let safeMax = max(safeMin + 5, min(storedMax, 100))

        self.minimumBattery = safeMin
        self.maximumBattery = safeMax
        self.isOptimizerEnabled = defaults.bool(forKey: DefaultsKey.isOptimizerEnabled)
        self.selectedPlugID = defaults.string(forKey: DefaultsKey.selectedPlugID)
        self.customPythonPath = defaults.string(forKey: DefaultsKey.customPythonPath) ?? ""
        self.broadcastTarget = defaults.string(forKey: DefaultsKey.broadcastTarget) ?? ""
        self.kasaUsername = defaults.string(forKey: DefaultsKey.kasaUsername) ?? ""
        self.kasaPassword = autoStart ? (KeychainHelper.load(account: Self.passwordAccount) ?? "") : ""
        self.batteryState = batteryMonitor.state

        guard autoStart else { return }

        batteryMonitor.onUpdate = { [weak self] newState in
            guard let self else { return }
            self.batteryState = newState
            if self.isOptimizerEnabled {
                Task { await self.evaluateOptimizer(force: false) }
            }
        }

        updateOptimizerLoop()

        Task {
            await self.discoverPlugs()
            if self.isOptimizerEnabled {
                await self.evaluateOptimizer(force: false)
            }
        }
    }

    // MARK: - Plug Actions

    func discoverPlugs() async {
        guard !isDiscovering else { return }
        isDiscovering = true
        errorMessage = nil
        defer { isDiscovering = false }

        do {
            let discovered = try await kasaService.discover(configuration: serviceConfiguration)
            plugs = discovered
            hasDiscovered = true

            if let selectedPlugID, !discovered.contains(where: { $0.id == selectedPlugID }) {
                // Keep saved ID only if nothing was found; clear if device vanished.
                if !discovered.isEmpty {
                    self.selectedPlugID = nil
                }
            }

            if discovered.contains(where: { $0.authError }) {
                errorMessage = "One or more devices require TP-Link credentials. Enter them in Settings."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setPlug(_ plug: KasaPlug, isOn newState: Bool) async {
        guard !busyPlugIDs.contains(plug.id) else { return }
        busyPlugIDs.insert(plug.id)
        errorMessage = nil
        defer { busyPlugIDs.remove(plug.id) }

        do {
            let updated = try await kasaService.setState(
                host: plug.address,
                childIndex: plug.childIndex,
                isOn: newState,
                configuration: serviceConfiguration
            )
            updateCachedPlug(updated)
        } catch {
            errorMessage = "Failed to toggle \(plug.name): \(error.localizedDescription)"
        }
    }

    // MARK: - Battery Optimizer

    private func updateOptimizerLoop() {
        guard isOptimizerEnabled else {
            optimizerLoop.replace(with: nil)
            return
        }

        // IOKit delivers real-time power notifications; this 60s loop is a gentle safety net.
        optimizerLoop.replace(with: Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { break }
                self.batteryMonitor.refresh()
                await self.evaluateOptimizer(force: false)
            }
        })
    }

    func evaluateOptimizer(force: Bool) async {
        guard isOptimizerEnabled,
              !isEvaluatingOptimizer,
              batteryState.isAvailable,
              let plug = selectedPlug
        else {
            return
        }

        if !force,
           let lastSent = lastCommandSentAt,
           Date().timeIntervalSince(lastSent) < commandCooldownSeconds {
            return
        }

        // Clear remembered action once battery moves comfortably back inside the target band.
        if batteryState.level > minimumBattery + 2 && batteryState.level < maximumBattery - 2 {
            lastSentOptimizerState = nil
        }

        let desiredState: Bool?
        if batteryState.level >= maximumBattery {
            if plug.isOn || (batteryState.isOnACPower && lastSentOptimizerState != false) {
                desiredState = false
            } else {
                desiredState = nil
            }
        } else if batteryState.level <= minimumBattery {
            if !plug.isOn || (!batteryState.isOnACPower && lastSentOptimizerState != true) {
                desiredState = true
            } else {
                desiredState = nil
            }
        } else {
            desiredState = nil
        }

        guard let targetState = desiredState else { return }

        isEvaluatingOptimizer = true
        lastCommandSentAt = Date()
        defer { isEvaluatingOptimizer = false }

        do {
            let updated = try await kasaService.setState(
                host: plug.address,
                childIndex: plug.childIndex,
                isOn: targetState,
                configuration: serviceConfiguration
            )
            updateCachedPlug(updated)
            lastSentOptimizerState = targetState
            let actionWord = targetState ? "Turned on" : "Turned off"
            let timeStr = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
            lastOptimizerAction = "\(actionWord) \(plug.name) at \(batteryState.level)% · \(timeStr)"
            errorMessage = nil
        } catch {
            errorMessage = "Optimizer error: \(error.localizedDescription)"
        }
    }

    // MARK: - Helpers

    private var serviceConfiguration: KasaService.Configuration {
        KasaService.Configuration(
            customPythonPath: customPythonPath,
            credentials: KasaCredentials(username: kasaUsername, password: kasaPassword),
            broadcastTarget: broadcastTarget
        )
    }

    private func updateCachedPlug(_ updated: KasaPlug) {
        if let index = plugs.firstIndex(where: { $0.id == updated.id }) {
            plugs[index] = updated
        }
    }

    // MARK: - Preview Helper

    static var preview: KasaViewModel {
        let vm = KasaViewModel(autoStart: false)
        vm.plugs = [
            KasaPlug(id: "192.168.1.42", name: "Desk Charger", address: "192.168.1.42", model: "EP10", isOn: true),
            KasaPlug(id: "192.168.1.55", name: "Floor Lamp", address: "192.168.1.55", model: "HS103", isOn: false),
        ]
        vm.hasDiscovered = true
        vm.selectedPlugID = "192.168.1.42"
        vm.batteryState = BatteryState(level: 64, isCharging: true, isOnACPower: true, isAvailable: true)
        return vm
    }
}
