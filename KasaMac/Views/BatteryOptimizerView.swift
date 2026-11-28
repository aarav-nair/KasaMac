//
//  BatteryOptimizerView.swift
//  KasaMac
//

import SwiftUI

struct BatteryOptimizerView: View {
    @ObservedObject var viewModel: KasaViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Battery Optimizer", isOn: $viewModel.isOptimizerEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .keyboardShortcut("b")
                .disabled(!viewModel.batteryState.isAvailable)

            if !viewModel.batteryState.isAvailable {
                Text("Battery optimization requires a Mac with an internal battery.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if viewModel.isOptimizerEnabled {
                Picker("Charger Plug", selection: $viewModel.selectedPlugID) {
                    Text("Select a plug…").tag(String?.none)
                    ForEach(viewModel.plugs) { plug in
                        Text(plug.name).tag(Optional(plug.id))
                    }
                }
                .pickerStyle(.menu)
                .disabled(viewModel.plugs.isEmpty)

                VStack(spacing: 6) {
                    Stepper(
                        value: $viewModel.minimumBattery,
                        in: 10...(viewModel.maximumBattery - 5),
                        step: 5
                    ) {
                        HStack {
                            Text("Start charging at")
                                .font(.caption)
                            Spacer()
                            Text("\(viewModel.minimumBattery)%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Stepper(
                        value: $viewModel.maximumBattery,
                        in: (viewModel.minimumBattery + 5)...100,
                        step: 5
                    ) {
                        HStack {
                            Text("Stop charging at")
                                .font(.caption)
                            Spacer()
                            Text("\(viewModel.maximumBattery)%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.batteryState.statusDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let action = viewModel.lastOptimizerAction {
                        Text(action)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if viewModel.selectedPlug == nil {
                        Text("Pick the smart plug your charger is connected to.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}

#Preview {
    BatteryOptimizerView(viewModel: .preview)
        .padding()
        .frame(width: 320)
}
