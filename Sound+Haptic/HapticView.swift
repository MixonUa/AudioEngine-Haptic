//
//  HapticView.swift
//  Sound+Haptic
//
//  Created by Mixon on 30.01.2026.
//

import SwiftUI

struct HapticView: View {

    @StateObject private var haptic = HapticManager()

    // Зона вождения пальцем
    @State private var dragStartTime: Date?
    @State private var lastDragTime: Date?
    @State private var lastDragPoint: CGPoint?
    @State private var lastFeedbackTime: Date?
    private let dragFeedbackInterval: TimeInterval = 0.05
    private let velocityScale: CGFloat = 4000
    private let durationScale: TimeInterval = 2.5

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Text(haptic.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .onAppear { haptic.setupIfNeeded() }

                if !haptic.supportsHaptics {
                    VStack(spacing: 12) {
                        Image(systemName: "hand.tap")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Хаптики недоступны")
                            .font(.headline)
                        Text("Устройство не поддерживает Core Haptics")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 120)
                    .frame(maxWidth: .infinity)
                } else {

                    // ——— Зона вождения пальцем ———
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Ведите пальцем", systemImage: "hand.draw")
                            .font(.headline)
                        Text("Чем быстрее — тем сильнее отдача. Чем дольше ведёте — тем острее ощущение.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        DragZoneView(
                            haptic: haptic,
                            dragStartTime: $dragStartTime,
                            lastDragTime: $lastDragTime,
                            lastDragPoint: $lastDragPoint,
                            lastFeedbackTime: $lastFeedbackTime,
                            feedbackInterval: dragFeedbackInterval,
                            velocityScale: velocityScale,
                            durationScale: durationScale
                        )
                        .frame(height: 200)
                        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 2)
                        )
                    }
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.tertiarySystemBackground)))

                    // ——— Кнопки типов вибрации ———
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Типы вибрации")
                            .font(.headline)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {

                            // Импульсная
                            HapticTypeButton(
                                title: "Импульс",
                                subtitle: "Короткий щелчок",
                                icon: "bolt.fill",
                                haptic: haptic,
                                onPress: { haptic.playImpulse(intensity: 1, sharpness: 0.6) }
                            )

                            // Нарастающая (держи кнопку — вибрация усиливается каждые 0.5 с)
                            RampUpHoldButton(haptic: haptic)

                            // Понижающая
                            HapticTypeButton(
                                title: "Понижающая",
                                subtitle: "100% → 0",
                                icon: "arrow.down",
                                haptic: haptic,
                                onPress: { haptic.playRampDown(duration: 0.6) }
                            )

                            // Ритмичная (пока держишь — вибрирует)
                            RhythmicHoldButton(haptic: haptic)
                        }
                    }
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.tertiarySystemBackground)))
                }

                Spacer(minLength: 24)
            }
            .padding()
        }
        .navigationTitle("Хаптик")
    }
}

// MARK: - Зона вождения пальцем

private struct DragZoneView: View {
    @ObservedObject var haptic: HapticManager
    @Binding var dragStartTime: Date?
    @Binding var lastDragTime: Date?
    @Binding var lastDragPoint: CGPoint?
    @Binding var lastFeedbackTime: Date?
    var feedbackInterval: TimeInterval
    var velocityScale: CGFloat
    var durationScale: TimeInterval

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let now = Date()
                            if dragStartTime == nil {
                                dragStartTime = now
                                lastDragTime = now
                                lastDragPoint = value.startLocation
                                lastFeedbackTime = now
                                haptic.playDragFeedback(intensity: 0.2, sharpness: 0.2)
                                return
                            }
                            guard let start = dragStartTime, let last = lastDragTime, let lastPt = lastDragPoint else { return }
                            let dt = now.timeIntervalSince(last)
                            guard dt > 0 else { return }
                            let dx = value.location.x - lastPt.x
                            let dy = value.location.y - lastPt.y
                            let distance = sqrt(dx * dx + dy * dy)
                            let velocity = distance / CGFloat(dt)
                            let duration = now.timeIntervalSince(start)

                            lastDragTime = now
                            lastDragPoint = value.location

                            guard let lastFB = lastFeedbackTime, now.timeIntervalSince(lastFB) >= feedbackInterval else { return }
                            lastFeedbackTime = now

                            let intensity = Float(min(1, velocity / velocityScale))
                            let sharpness = Float(min(1, duration / durationScale))
                            haptic.playDragFeedback(intensity: 0.2 + intensity * 0.8, sharpness: 0.2 + sharpness * 0.8)
                        }
                        .onEnded { _ in
                            dragStartTime = nil
                            lastDragTime = nil
                            lastDragPoint = nil
                        }
                )
        }
    }
}

// MARK: - Кнопка типа вибрации (одиночный тап)

private struct HapticTypeButton: View {
    let title: String
    let subtitle: String
    let icon: String
    @ObservedObject var haptic: HapticManager
    var onPress: () -> Void

    var body: some View {
        Button {
            onPress()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 14).fill(.thinMaterial))
        }
        .buttonStyle(.plain)
        .disabled(!haptic.supportsHaptics)
    }
}

// MARK: - Кнопка «держать — нарастающая вибрация каждые 0.5 с»

private struct RampUpHoldButton: View {
    @ObservedObject var haptic: HapticManager
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.up")
                .font(.title2)
            Text("Нарастающая")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Держите кнопку")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 14).fill(.thinMaterial))
        .opacity(isPressed ? 0.8 : 1)
        .scaleEffect(isPressed ? 0.98 : 1)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        isPressed = true
                        haptic.startRampUpHold()
                    }
                }
                .onEnded { _ in
                    isPressed = false
                    haptic.stopRampUpHold()
                }
        )
        .disabled(!haptic.supportsHaptics)
    }
}

// MARK: - Кнопка «держать для ритмичной вибрации»

private struct RhythmicHoldButton: View {
    @ObservedObject var haptic: HapticManager
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.title2)
            Text("Ритмичная")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Держите кнопку")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 14).fill(.thinMaterial))
        .opacity(isPressed ? 0.8 : 1)
        .scaleEffect(isPressed ? 0.98 : 1)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        isPressed = true
                        haptic.startRhythmic(interval: 0.12)
                    }
                }
                .onEnded { _ in
                    isPressed = false
                    haptic.stopRhythmic()
                }
        )
        .disabled(!haptic.supportsHaptics)
    }
}

#Preview {
    NavigationStack {
        HapticView()
    }
}
