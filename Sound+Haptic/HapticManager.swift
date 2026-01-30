//
//  HapticManager.swift
//  Sound+Haptic
//

import Foundation
import CoreHaptics
import SwiftUI

@MainActor
final class HapticManager: ObservableObject {

    private var engine: CHHapticEngine?
    private var rhythmicPlayer: CHHapticPatternPlayer?
    private var rhythmicStopped = false

    private var rampUpTimer: Timer?
    private var rampUpStep: Int = 0
    private let rampUpInterval: TimeInterval = 0.5
    private let rampUpMinIntensity: Float = 0.2
    private let rampUpMaxIntensity: Float = 1.0
    private let rampUpMinSharpness: Float = 0.2
    private let rampUpMaxSharpness: Float = 0.85
    private let rampUpStepsToMax = 8

    @Published var supportsHaptics = false
    @Published var statusText = "Проверка…"
    private var didSetup = false

    init() {
        // Не трогаем Core Haptics в init — иначе краш при создании view из NavigationLink (EXC_BAD_ACCESS).
        // Инициализация в setupIfNeeded(), вызывается из onAppear.
    }

    /// Вызвать при появлении экрана (onAppear). Инициализация движка отложена, чтобы не крашить при загрузке.
    func setupIfNeeded() {
        guard !didSetup else { return }
        didSetup = true
        checkSupport()
    }

    private func checkSupport() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            supportsHaptics = false
            statusText = "Хаптики не поддерживаются"
            return
        }
        supportsHaptics = true
        do {
            engine = try CHHapticEngine()
            try engine?.start()
            statusText = ""
            setupEngineHandlers()
        } catch {
            statusText = "Ошибка: \(error.localizedDescription)"
        }
    }

    private func setupEngineHandlers() {
        engine?.stoppedHandler = { [weak self] _ in
            Task { @MainActor in
                self?.statusText = "Движок остановлен"
            }
        }
        engine?.resetHandler = { [weak self] in
            Task { @MainActor in
                try? self?.engine?.start()
            }
        }
    }

    /// Один короткий импульс (щёлчок).
    func playImpulse(intensity: Float = 1, sharpness: Float = 0.5) {
        guard supportsHaptics, let engine = engine else { return }
        let i = CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity)
        let s = CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [i, s], relativeTime: 0)
        playEvents([event])
    }

    /// Отдача при движении пальца: вызывать с троттлингом (напр. каждые 50 мс).
    func playDragFeedback(intensity: Float, sharpness: Float) {
        let i = min(1, max(0.1, intensity))
        let s = min(1, max(0, sharpness))
        playImpulse(intensity: i, sharpness: s)
    }

    /// Нарастающая вибрация пока держишь кнопку: каждые 0.5 с непрерывный сегмент с плавным ростом intensity и sharpness.
    func startRampUpHold() {
        guard supportsHaptics else { return }
        stopRampUpHold()
        rampUpStep = 0
        fireRampUpTick()
        rampUpTimer = Timer.scheduledTimer(withTimeInterval: rampUpInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.fireRampUpTick()
            }
        }
    }

    func stopRampUpHold() {
        rampUpTimer?.invalidate()
        rampUpTimer = nil
    }

    private func fireRampUpTick() {
        let step = min(rampUpStep, rampUpStepsToMax)
        let stepNext = min(rampUpStep + 1, rampUpStepsToMax)
        let t0 = Float(step) / Float(rampUpStepsToMax)
        let t1 = Float(stepNext) / Float(rampUpStepsToMax)

        let intensityStart = rampUpMinIntensity + t0 * (rampUpMaxIntensity - rampUpMinIntensity)
        let intensityEnd = rampUpMinIntensity + t1 * (rampUpMaxIntensity - rampUpMinIntensity)
        let sharpnessStart = rampUpMinSharpness + t0 * (rampUpMaxSharpness - rampUpMinSharpness)
        let sharpnessEnd = rampUpMinSharpness + t1 * (rampUpMaxSharpness - rampUpMinSharpness)

        playRampUpContinuousSegment(
            duration: rampUpInterval,
            intensityStart: intensityStart,
            intensityEnd: intensityEnd,
            sharpnessStart: sharpnessStart,
            sharpnessEnd: sharpnessEnd
        )
        rampUpStep += 1
    }

    /// Один непрерывный сегмент вибрации с плавным изменением intensity и sharpness.
    private func playRampUpContinuousSegment(
        duration: TimeInterval,
        intensityStart: Float,
        intensityEnd: Float,
        sharpnessStart: Float,
        sharpnessEnd: Float
    ) {
        guard let engine = engine else { return }
        let intensityParam = CHHapticEventParameter(parameterID: .hapticIntensity, value: intensityStart)
        let sharpnessParam = CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpnessStart)
        let event = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [intensityParam, sharpnessParam],
            relativeTime: 0,
            duration: TimeInterval(Float(duration))
        )
        let intensityCurve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: intensityStart),
                CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: intensityEnd)
            ],
            relativeTime: 0
        )
        let sharpnessCurve = CHHapticParameterCurve(
            parameterID: .hapticSharpnessControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: sharpnessStart),
                CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: sharpnessEnd)
            ],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [intensityCurve, sharpnessCurve])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            statusText = "RampUp: \(error.localizedDescription)"
        }
    }

    /// Нарастающая вибрация одним паттерном (интенсивность 0 → 1 за duration сек).
    func playRampUp(duration: TimeInterval = 0.5) {
        guard supportsHaptics, let engine = engine else { return }
        let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
        let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 0)
        let event = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [sharpness, intensity],
            relativeTime: 0,
            duration: TimeInterval(Float(duration))
        )
        let start = CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 0)
        let end = CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: 1)
        let curve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [start, end],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [curve])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            statusText = "RampUp: \(error.localizedDescription)"
        }
    }

    /// Понижающая вибрация (интенсивность 1 → 0 за duration сек).
    func playRampDown(duration: TimeInterval = 0.5) {
        guard supportsHaptics, let engine = engine else { return }
        let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
        let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)
        let event = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [sharpness, intensity],
            relativeTime: 0,
            duration: TimeInterval(Float(duration))
        )
        let start = CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1)
        let end = CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: 0)
        let curve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [start, end],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [curve])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            statusText = "RampDown: \(error.localizedDescription)"
        }
    }

    /// Запуск ритмичной вибрации (повторяющиеся импульсы). Остановить через stopRhythmic().
    /// Используется один длинный паттерн, т.к. у CHHapticPatternPlayer нет completionHandler.
    func startRhythmic(interval: TimeInterval = 0.15) {
        guard supportsHaptics, let engine = engine else { return }
        rhythmicStopped = false
        var events: [CHHapticEvent] = []
        let count = 200
        for i in 0..<count {
            let t = Double(i) * interval
            let ev = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ],
                relativeTime: t
            )
            events.append(ev)
        }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: [])
            let player = try engine.makePlayer(with: pattern)
            rhythmicPlayer = player
            try player.start(atTime: 0)
        } catch {
            statusText = "Rhythmic: \(error.localizedDescription)"
        }
    }

    func stopRhythmic() {
        rhythmicStopped = true
        try? rhythmicPlayer?.stop(atTime: 0)
        rhythmicPlayer = nil
    }

    private func playEvents(_ events: [CHHapticEvent]) {
        guard let engine = engine else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            statusText = "Play: \(error.localizedDescription)"
        }
    }
}
