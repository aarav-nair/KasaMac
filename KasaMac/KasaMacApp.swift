//
//  KasaMacApp.swift
//  KasaMac
//

import SwiftUI

@main
struct KasaMacApp: App {
    @StateObject private var viewModel = KasaViewModel()

    var body: some Scene {
        MenuBarExtra("KasaMac", systemImage: viewModel.menuBarIconName) {
            ContentView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}
