//
//  ContentView.swift
//  KasaMac
//

import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: KasaViewModel
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if let error = viewModel.errorMessage {
                errorBanner(error)
            }

            Divider()

            if showingSettings {
                SettingsView(viewModel: viewModel) {
                    showingSettings = false
                }
            } else {
                PlugListView(viewModel: viewModel)
                Divider()
                BatteryOptimizerView(viewModel: viewModel)
            }

            Divider()

            footer
        }
        .padding(14)
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: viewModel.menuBarIconName)
                .foregroundStyle(.tint)

            Text("KasaMac")
                .font(.headline)

            Spacer()

            if viewModel.batteryState.isAvailable {
                Label("\(viewModel.batteryState.level)%", systemImage: viewModel.batteryState.symbolName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(viewModel.batteryState.statusDescription)
            }

            Button {
                Task { await viewModel.discoverPlugs() }
            } label: {
                if viewModel.isDiscovering {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isDiscovering)
            .keyboardShortcut("r")
            .help("Discover Kasa plugs (⌘R)")

            Button {
                showingSettings.toggle()
            } label: {
                Image(systemName: showingSettings ? "xmark.circle" : "gearshape")
            }
            .buttonStyle(.borderless)
            .help(showingSettings ? "Close Settings" : "Settings")
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)

            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(8)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }

    private var footer: some View {
        HStack {
            Text(viewModel.plugs.isEmpty ? "No plugs" : "\(viewModel.plugs.count) plug\(viewModel.plugs.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("q")
        }
    }
}

#Preview {
    ContentView(viewModel: .preview)
}
