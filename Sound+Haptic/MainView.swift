//
//  MainView.swift
//  Sound+Haptic
//
//  Created by Mixon on 30.01.2026.
//

import SwiftUI

struct MainView: View {
    var body: some View {
        NavigationStack {
                   VStack(spacing: 24) {
                       NavigationLink {
                           HapticView()
                       } label: {
                           ZStack {
                               RoundedRectangle(cornerRadius: 20, style: .continuous)
                                   .fill(.thinMaterial)
                               VStack(spacing: 12) {
                                   Image(systemName: "hand.tap")
                                       .font(.system(size: 44))
                                   Text("HAPTIC")
                                       .font(.title2.weight(.bold))
                               }
                               .foregroundStyle(.primary)
                           }
                           .aspectRatio(1, contentMode: .fit)
                       }
                       .buttonStyle(.plain)

                       NavigationLink {
                           RecordAssignPadsView()
                       } label: {
                           ZStack {
                               RoundedRectangle(cornerRadius: 20, style: .continuous)
                                   .fill(.thinMaterial)
                               VStack(spacing: 12) {
                                   Image(systemName: "waveform")
                                       .font(.system(size: 44))
                                   Text("AUDIO+PADS")
                                       .font(.title2.weight(.bold))
                               }
                               .foregroundStyle(.primary)
                           }
                           .aspectRatio(1, contentMode: .fit)
                       }
                       .buttonStyle(.plain)

                       Spacer()
                   }
                   .padding(24)
                   .navigationTitle("Sound + Haptic")
                   .navigationBarTitleDisplayMode(.large)
               }
    }
}

#Preview {
    MainView()
}
