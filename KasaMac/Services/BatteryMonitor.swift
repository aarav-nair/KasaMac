//
//  BatteryMonitor.swift
//  KasaMac
//

import Foundation
import IOKit.ps

struct BatteryState: Equatable, Sendable {
    var level: Int
    var isCharging: Bool
    var isOnACPower: Bool
    var isAvailable: Bool

    static let unavailable = BatteryState(
        level: 0,
        isCharging: false,
        isOnACPower: true,
        isAvailable: false
    )

    var symbolName: String {
        guard isAvailable else { return "powerplug" }
        if isCharging || isOnACPower {
            return "battery.100percent.bolt"
        }
        switch level {
        case 88...100: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var statusDescription: String {
        guard isAvailable else { return "No battery detected" }
        if isCharging {
            return "\(level)% · Charging"
        } else if isOnACPower {
            return "\(level)% · Plugged In"
        } else {
            return "\(level)% · On Battery"
        }
    }
}

private final class PowerSourceObserver {
    private let onChange: @Sendable () -> Void
    private var runLoopSource: CFRunLoopSource?

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let unmanagedSource = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let observer = Unmanaged<PowerSourceObserver>.fromOpaque(ctx).takeUnretainedValue()
            observer.onChange()
        }, context) {
            let source = unmanagedSource.takeRetainedValue()
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    deinit {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            CFRunLoopSourceInvalidate(source)
        }
    }
}

/// Monitors macOS battery level and power source natively via IOKit.ps.
@MainActor
final class BatteryMonitor: ObservableObject {
    @Published private(set) var state: BatteryState = .unavailable

    var onUpdate: ((BatteryState) -> Void)?
    private var observer: PowerSourceObserver?

    init(startMonitoring: Bool = true) {
        if startMonitoring {
            refresh()
            observer = PowerSourceObserver { [weak self] in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        }
    }

    func refresh() {
        let newState = Self.readCurrentBatteryState()
        let changed = newState != state
        state = newState
        if changed {
            onUpdate?(newState)
        }
    }

    static func readCurrentBatteryState() -> BatteryState {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return .unavailable
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }

            // Prefer the internal MacBook battery if multiple power sources (e.g. UPS) are present.
            if let type = description[kIOPSTypeKey] as? String,
               type != kIOPSInternalBatteryType {
                continue
            }

            guard let currentCapacity = description[kIOPSCurrentCapacityKey] as? Int,
                  let maxCapacity = description[kIOPSMaxCapacityKey] as? Int,
                  maxCapacity > 0
            else {
                continue
            }

            let percentage = Int((Double(currentCapacity) / Double(maxCapacity) * 100.0).rounded())
            let clamped = max(0, min(100, percentage))
            let powerSourceState = description[kIOPSPowerSourceStateKey] as? String
            let isOnAC = (powerSourceState == kIOPSACPowerValue)
            let isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false

            return BatteryState(
                level: clamped,
                isCharging: isCharging,
                isOnACPower: isOnAC,
                isAvailable: true
            )
        }

        return .unavailable
    }
}
