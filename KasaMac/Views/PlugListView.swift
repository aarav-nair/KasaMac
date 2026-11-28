//
//  PlugListView.swift
//  KasaMac
//

import SwiftUI

struct PlugListView: View {
    @ObservedObject var viewModel: KasaViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.isDiscovering && viewModel.plugs.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Scanning local network…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            } else if viewModel.plugs.isEmpty {
                VStack(spacing: 8) {
                    Text(viewModel.hasDiscovered ? "No Kasa plugs found on your network." : "Scan your network to find Kasa plugs.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button("Discover Plugs") {
                        Task { await viewModel.discoverPlugs() }
                    }
                    .keyboardShortcut("d")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(viewModel.plugs) { plug in
                            plugRow(plug)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
    }

    private func plugRow(_ plug: KasaPlug) -> some View {
        let isBusy = viewModel.busyPlugIDs.contains(plug.id)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(plug.name)
                        .font(.subheadline)
                        .lineLimit(1)

                    if plug.authError {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help(plug.error ?? "Authentication required")
                    }
                }

                Text(plug.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isBusy {
                ProgressView()
                    .controlSize(.small)
            }

            Toggle(
                isOn: Binding(
                    get: { plug.isOn },
                    set: { newValue in
                        Task { await viewModel.setPlug(plug, isOn: newValue) }
                    }
                )
            ) {
                EmptyView()
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isBusy || plug.authError)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    PlugListView(viewModel: .preview)
        .padding()
        .frame(width: 320)
}
