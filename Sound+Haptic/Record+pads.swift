//
//  Record+pads.swift
//  Sound+Haptic
//
//  Created by Mixon on 30.01.2026.
//

import Foundation
import AVFoundation

enum SoundPad: Int, CaseIterable, Identifiable {
    case pad1, pad2, pad3, pad4
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .pad1: return "PAD 1"
        case .pad2: return "PAD 2"
        case .pad3: return "PAD 3"
        case .pad4: return "PAD 4"
        }
    }

    var userDefaultsKey: String { "pad_recording_\(rawValue)" }
}

@MainActor
final class RecordAndPadsManager: NSObject, ObservableObject {

    // MARK: Published UI state
    @Published var statusText: String = "Ready"
    @Published var isEngineRunning: Bool = false

    @Published var isRecording: Bool = false
    @Published var hasTake: Bool = false

    @Published var selectedPad: SoundPad = .pad1
    
    @Published var inputLevel: Float = 0.0
    

    // MARK: Audio
    private let session = AVAudioSession.sharedInstance()
    private let engine = AVAudioEngine()
    private var playerNodes: [SoundPad: AVAudioPlayerNode] = [:]

    private var recorder: AVAudioRecorder?
    private var recordedURL: URL?

    // assigned recordings (pad -> url)
    private var assignedURLs: [SoundPad: URL] = [:]
    private var levelTimer: Timer?

    /// Формат входа (48 kHz mono). До запуска движка outputFormat(forBus: 0) невалиден → краш IsFormatSampleRateAndChannelCountValid.
    private static var inputFormat: AVAudioFormat? {
        AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)
    }
    private var inputConnected = false

    override init() {
        super.init()
        setupSession()
        setupEngine()
        loadAssignments()
    }

    // MARK: Setup

    private func installInputTap() {
        guard let format = Self.inputFormat else { return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.processInput(buffer: buffer)
        }
    }

    private func processInput(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let channelDataArray = Array(UnsafeBufferPointer(
            start: channelData,
            count: Int(buffer.frameLength)
        ))

        let rms = sqrt(channelDataArray.map { $0 * $0 }.reduce(0, +) / Float(buffer.frameLength))
        DispatchQueue.main.async {
            self.inputLevel = min(max(rms * 20, 0), 1)
        }
    }

    // MARK: - Meter
    private func startMetering() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in }
    }

    private func stopMetering() {
        levelTimer?.invalidate()
        levelTimer = nil
        inputLevel = 0
    }

    private func setupSession() {
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            statusText = "Audio session ready"
        } catch {
            statusText = "Session error: \(error.localizedDescription)"
        }
    }

    private func setupEngine() {
        for pad in SoundPad.allCases {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: nil)
            playerNodes[pad] = node
        }
    }

    func startEngine() {
        guard !engine.isRunning else { return }
        guard let format = Self.inputFormat else {
            statusText = "Invalid input format"
            return
        }
        do {
            engine.connect(engine.inputNode, to: engine.mainMixerNode, format: format)
            inputConnected = true
            engine.prepare()
            installInputTap()
            startMetering()
            try engine.start()
            isEngineRunning = true
            statusText = "Engine running"
        } catch {
            inputConnected = false
            statusText = "Engine start error: \(error.localizedDescription)"
        }
    }

    func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        if inputConnected {
            engine.disconnectNodeInput(engine.mainMixerNode, bus: 0)
            inputConnected = false
        }
        stopMetering()
        engine.stop()
        isEngineRunning = false
        statusText = "Engine stopped"
    }

    // MARK: Recording

    func requestMicPermissionAndToggleRecord() {
        session.requestRecordPermission { granted in
            DispatchQueue.main.async {
                if !granted {
                    self.statusText = "Microphone permission denied"
                    return
                }
                self.toggleRecord()
            }
        }
    }


    private func toggleRecord() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        do {
            let url = makeNewRecordingURL()
            recordedURL = url

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder?.isMeteringEnabled = true
            recorder?.prepareToRecord()
            recorder?.record()

            isRecording = true
            hasTake = false
            statusText = "Recording…"
        } catch {
            statusText = "Record start error: \(error.localizedDescription)"
            isRecording = false
        }
    }

    private func stopRecording() {
        recorder?.stop()
        recorder = nil
        isRecording = false
        hasTake = (recordedURL != nil)
        statusText = hasTake ? "Recorded (not assigned)" : "No take"
    }

    func deleteCurrentTake() {
        guard let url = recordedURL else { return }
        try? FileManager.default.removeItem(at: url)
        recordedURL = nil
        hasTake = false
        statusText = "Take deleted"
    }

    // MARK: Assign / Persist

    func assignCurrentTakeToSelectedPad() {
        guard let url = recordedURL else {
            statusText = "No recording to assign"
            return
        }

        // копируем файл в постоянное имя для этого пада
        do {
            let dest = padRecordingURL(pad: selectedPad)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: url, to: dest)

            assignedURLs[selectedPad] = dest
            UserDefaults.standard.set(dest.path, forKey: selectedPad.userDefaultsKey)

            statusText = "Assigned to \(selectedPad.title)"
        } catch {
            statusText = "Assign error: \(error.localizedDescription)"
        }
    }

    private func loadAssignments() {
        for pad in SoundPad.allCases {
            if let path = UserDefaults.standard.string(forKey: pad.userDefaultsKey) {
                let url = URL(fileURLWithPath: path)
                if FileManager.default.fileExists(atPath: url.path) {
                    assignedURLs[pad] = url
                }
            }
        }
    }

    func clearPad(_ pad: SoundPad) {
        if let url = assignedURLs[pad] {
            try? FileManager.default.removeItem(at: url)
        }
        assignedURLs[pad] = nil
        UserDefaults.standard.removeObject(forKey: pad.userDefaultsKey)
        statusText = "\(pad.title) cleared"
    }

    func hasAssigned(_ pad: SoundPad) -> Bool {
        assignedURLs[pad] != nil
    }

    // MARK: Play pads (AVAudioEngine)

    func playPad(_ pad: SoundPad) {
        guard isEngineRunning else {
            statusText = "Start engine first"
            return
        }
        guard let url = assignedURLs[pad] else {
            statusText = "No sound on \(pad.title)"
            return
        }
        guard let node = playerNodes[pad] else { return }

        do {
            let file = try AVAudioFile(forReading: url)

            node.stop()
            node.scheduleFile(file, at: nil)
            node.play()

            statusText = "Playing \(pad.title)"
        } catch {
            statusText = "Play error: \(error.localizedDescription)"
        }
    }

    func playCurrentTake() {
        guard isEngineRunning else {
            statusText = "Start engine first"
            return
        }
        guard let url = recordedURL else {
            statusText = "No take to play"
            return
        }

        // временно используем отдельный node (или reuse pad1 node)
        let tempNode = AVAudioPlayerNode()
        engine.attach(tempNode)
        engine.connect(tempNode, to: engine.mainMixerNode, format: nil)

        do {
            let file = try AVAudioFile(forReading: url)
            tempNode.scheduleFile(file, at: nil) {
                // cleanup после проигрывания
                DispatchQueue.main.async {
                    tempNode.stop()
                    self.engine.detach(tempNode)
                }
            }
            tempNode.play()
            statusText = "Playing take"
        } catch {
            statusText = "Take play error: \(error.localizedDescription)"
            engine.detach(tempNode)
        }
    }

    // MARK: Files

    private func documentsDir() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func makeNewRecordingURL() -> URL {
        let name = "take_\(UUID().uuidString).m4a"
        return documentsDir().appendingPathComponent(name)
    }

    private func padRecordingURL(pad: SoundPad) -> URL {
        documentsDir().appendingPathComponent("pad_\(pad.rawValue).m4a")
    }
}


import SwiftUI

struct RecordAssignPadsView: View {

    @StateObject private var audio = RecordAndPadsManager()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {

                    // статус
                    Text(audio.statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // engine start/stop
                    Button {
                        audio.isEngineRunning ? audio.stopEngine() : audio.startEngine()
                    } label: {
                        Label(audio.isEngineRunning ? "Stop Engine" : "Start Engine",
                              systemImage: audio.isEngineRunning ? "stop.circle.fill" : "play.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    // запись + прослушка
                    VStack(spacing: 12) {
                        
                        // Level meter
                       
                            Text("Input level")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.gray.opacity(0.2))

                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.green)
                                        .frame(width: geo.size.width * CGFloat(audio.inputLevel))
                                        .animation(.easeOut(duration: 0.1), value: audio.inputLevel)
                                }
                            }
                            .frame(height: 16)
                        
                        
                        Button {
                            Task { await audio.requestMicPermissionAndToggleRecord() }
                        } label: {
                            Label(audio.isRecording ? "Stop Recording" : "Record",
                                  systemImage: audio.isRecording ? "stop.fill" : "mic.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!audio.isEngineRunning)

                        HStack(spacing: 12) {
                            Button {
                                audio.playCurrentTake()
                            } label: {
                                Label("Play Take", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!audio.hasTake || !audio.isEngineRunning)

                            Button(role: .destructive) {
                                audio.deleteCurrentTake()
                            } label: {
                                Label("Delete", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!audio.hasTake || audio.isRecording)
                        }
                    }
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // выбор пада + присвоить
                    VStack(spacing: 12) {
                        Picker("Pad", selection: $audio.selectedPad) {
                            ForEach(SoundPad.allCases) { pad in
                                Text(pad.title).tag(pad)
                            }
                        }
                        .pickerStyle(.segmented)

                        Button {
                            audio.assignCurrentTakeToSelectedPad()
                        } label: {
                            Label("Assign to selected pad", systemImage: "arrow.down.to.line.compact")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!audio.hasTake || audio.isRecording)
                    }
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // 4 пада
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(SoundPad.allCases) { pad in
                            PadCell(
                                title: pad.title,
                                hasSound: audio.hasAssigned(pad),
                                enabled: audio.isEngineRunning
                            ) {
                                audio.playPad(pad)
                            } onClear: {
                                audio.clearPad(pad)
                            }
                        }
                    }

                    Spacer(minLength: 10)
                }
                .padding()
            }
            .navigationTitle("Record → Assign Pads")
        }
    }
}

private struct PadCell: View {
    let title: String
    let hasSound: Bool
    let enabled: Bool
    let onTap: () -> Void
    let onClear: () -> Void

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.thinMaterial)

            VStack(spacing: 10) {
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    Image(systemName: hasSound ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(hasSound ? .green : .secondary)
                }

                Button(action: onTap) {
                    Label("Play", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!enabled || !hasSound)

                Button(role: .destructive, action: onClear) {
                    Text("Clear")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!hasSound)
            }
            .padding(12)
        }
        .frame(height: 170)
        .opacity(enabled ? 1 : 0.65)
    }
}
