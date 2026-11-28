//
//  SettingsView.swift
//  KasaMac
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: KasaViewModel
    let onDone: () -> Void

    @State private var username: String
    @State private var password: String
    @State private var customPythonPath: String
    @State private var broadcastTarget: String

    init(viewModel: KasaViewModel, onDone: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onDone = onDone
        _username = State(initialValue: viewModel.kasaUsername)
        _password = State(initialValue: viewModel.kasaPassword)
        _customPythonPath = State(initialValue: viewModel.customPythonPath)
        _broadcastTarget = State(initialValue: viewModel.broadcastTarget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TP-Link Account (Optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("Only needed for newer Kasa/Tapo plugs that require local authentication.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                TextField("Email", text: $username)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password (stored in Keychain)", text: $password)
                    .textFieldStyle(.roundedBorder)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Python Environment")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("Custom python3 path (auto-detected if blank)", text: $customPythonPath)
                    .textFieldStyle(.roundedBorder)

                if let detected = viewModel.detectedPythonPath {
                    Text("Using: \(detected)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                } else {
                    Text("No python3 found. Run ./scripts/setup_python.sh")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Broadcast Target (Optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("e.g. 192.168.1.255 (default 255.255.255.255)", text: $broadcastTarget)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Button("Cancel") {
                    onDone()
                }
                .controlSize(.small)

                Spacer()

                Button("Save & Refresh") {
                    viewModel.saveSettings(
                        username: username,
                        password: password,
                        customPythonPath: customPythonPath,
                        broadcastTarget: broadcastTarget
                    )
                    onDone()
                    Task { await viewModel.discoverPlugs() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }
}

#Preview {
    SettingsView(viewModel: .preview, onDone: {})
        .padding()
        .frame(width: 320)
}
