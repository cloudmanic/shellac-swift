//
// VolumeKeys.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AVFoundation
import MediaPlayer
import UIKit

/// Lets the volume buttons step through what the person sent, while the person types in a
/// chat box or a terminal. A phone has no arrow keys, and these two buttons are always
/// under a finger.
///
/// iOS has no event for the volume buttons. This watches the volume itself: a press moves
/// it, the move says which button it was, and the volume is put back at once. Other things
/// move the volume too, such as a dictation keyboard that opens the microphone, and they
/// cannot be told from a press. So the buttons do this only for a person who asks for it.
@MainActor
final class VolumeKeys: NSObject {
    static let shared = VolumeKeys()

    /// Where the person's choice to use the buttons this way is kept.
    static let settingKey = "volumeKeysRecall"

    /// True when the person turned the buttons on in Settings.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    /// What each place that takes the buttons does with a press: `-1` for Volume Up, which
    /// is one step back, and `1` for Volume Down.
    private var handlers: [UUID: (Int) -> Void] = [:]
    /// The places that take the buttons, the newest last. The newest gets the presses.
    private var takers: [UUID] = []
    /// The system's own volume control. While it is in a window the system shows no
    /// volume display.
    private let control = MPVolumeView(frame: CGRect(x: -400, y: -400, width: 120, height: 40))
    private var watch: NSKeyValueObservation?
    /// The volume that is put back after every press, so the buttons never reach the end
    /// of the range, where a press moves nothing and is not seen.
    private var rest: Float = 0.5
    /// The volume as last reported. A press is a move away from it.
    private var last: Float = 0.5
    /// True for a moment after the volume was put back, when the next report is that
    /// put-back and not a press.
    private var puttingBack = false
    /// The person's own volume, when it had to be moved away from the end of its range.
    private var moved: Float?
    private var running = false
    private var removal: DispatchWorkItem?

    /// Starts to follow the app going to the background and coming back.
    override private init() {
        super.init()
        control.alpha = 0.01
        control.isUserInteractionEnabled = false
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appChanged), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appChanged), name: UIApplication.willResignActiveNotification, object: nil)
    }

    /// Gives the buttons to a place where the person types.
    func take(_ id: UUID, handler: @escaping (Int) -> Void) {
        handlers[id] = handler
        takers.removeAll { $0 == id }
        takers.append(id)
        update()
    }

    /// Takes the buttons back from a place. They change the volume again when no place has them.
    func release(_ id: UUID) {
        guard handlers[id] != nil else { return }
        handlers[id] = nil
        takers.removeAll { $0 == id }
        update()
    }

    /// The person changed the choice in Settings.
    func settingChanged() {
        update()
    }

    /// Acts as if a button was pressed, for tests.
    func press(_ by: Int) {
        guard let id = takers.last else { return }
        handlers[id]?(by)
    }

    /// What the watch sees now, for tests.
    var state: String {
        "running=\(running) takers=\(takers.count) rest=\(rest) volume=\(AVAudioSession.sharedInstance().outputVolume) slider=\(slider != nil)"
    }

    /// The app left the screen or came back.
    @objc private func appChanged() {
        update()
    }

    /// Watches the buttons only while a place has them, the app is in front, and the
    /// person has not turned this off.
    private func update() {
        let wanted = Self.enabled && !takers.isEmpty && UIApplication.shared.applicationState == .active
        if wanted, !running { start() } else if !wanted, running { stop() }
    }

    /// Starts to watch the volume.
    private func start() {
        guard let window = Self.window else { return }
        let session = AVAudioSession.sharedInstance()
        // The volume is only reported to an app with a live audio session. This kind does
        // not stop music that plays in another app.
        try? session.setCategory(.ambient, options: .mixWithOthers)
        try? session.setActive(true)
        removal?.cancel()
        if control.superview !== window { window.addSubview(control) }
        control.layoutIfNeeded()
        running = true
        let now = session.outputVolume
        rest = min(max(now, 0.125), 0.875)
        last = now
        if rest != now, slider != nil {
            moved = now
            putBack()
        }
        watch = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(to: volume) } }
        }
    }

    /// Stops watching and gives the person's own volume back.
    private func stop() {
        running = false
        watch = nil
        if let moved { set(moved) }
        moved = nil
        puttingBack = false
        // The control stays a moment longer, so that giving the volume back shows no display.
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.running else { return }
            self.control.removeFromSuperview()
        }
        removal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// The volume moved. A move that the app did not make is a press.
    private func changed(to volume: Float) {
        guard running, abs(volume - last) > 0.001 else { return }
        let ours = puttingBack && abs(volume - rest) < 0.001
        let by = volume > last ? -1 : 1
        last = volume
        if ours {
            puttingBack = false
            return
        }
        press(by)
        putBack()
    }

    /// Returns the volume to its resting place. Without the system's slider the volume
    /// stays where the press left it, and the buttons still work until the end of the range.
    private func putBack() {
        guard slider != nil, abs(last - rest) > 0.001 else { return }
        puttingBack = true
        set(rest)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.puttingBack = false }
    }

    /// Sets the system volume through the system's own slider.
    private func set(_ volume: Float) {
        slider?.setValue(volume, animated: false)
        slider?.sendActions(for: .valueChanged)
    }

    /// The slider inside the system's volume control, which is the one way an app can set
    /// the volume. Nil where the system draws no slider, such as in the simulator.
    private var slider: UISlider? {
        var queue: [UIView] = [control]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let found = view as? UISlider { return found }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// The window the app shows now.
    private static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        return windows.first { $0.isKeyWindow } ?? windows.first
    }
}
