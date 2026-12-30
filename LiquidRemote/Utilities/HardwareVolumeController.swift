import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Intercepts iPhone hardware volume button presses when the app is in foreground
/// and NOT streaming audio to the iPhone, routing ±6% volume steps to Mac Apple Music.
@MainActor
final class HardwareVolumeController: NSObject, ObservableObject {
    var onVolumeStep: ((Double) -> Void)?

    private var observation: NSKeyValueObservation?
    private weak var hiddenSlider: UISlider?
    private var isMonitoring = false
    private var savedOriginalVolume: Float?
    private var lastKnownVolume: Float = 0.5
    private var ignoreVolumeEventsUntil: Date = .distantPast

    func attachHiddenSlider(_ slider: UISlider?) {
        guard hiddenSlider !== slider else { return }
        hiddenSlider = slider
        if isMonitoring, let slider {
            nudgeOffExtremesIfNeeded(slider, current: AVAudioSession.sharedInstance().outputVolume)
        }
    }

    func setActive(_ active: Bool, restoreSystemVolume: Bool = true) {
        if active {
            startMonitoring()
        } else {
            stopMonitoring(restoreSystemVolume: restoreSystemVolume)
        }
    }

    private func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)

        let current = session.outputVolume
        savedOriginalVolume = current
        lastKnownVolume = current

        if let slider = hiddenSlider {
            nudgeOffExtremesIfNeeded(slider, current: current)
        }

        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newVal = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.handleSystemVolumeChange(newVal)
            }
        }
    }

    private func stopMonitoring(restoreSystemVolume: Bool) {
        guard isMonitoring else { return }
        isMonitoring = false
        observation?.invalidate()
        observation = nil

        if restoreSystemVolume, let original = savedOriginalVolume, let slider = hiddenSlider {
            ignoreVolumeEventsUntil = Date().addingTimeInterval(0.25)
            slider.setValue(original, animated: false)
        }
        savedOriginalVolume = nil
    }

    private func handleSystemVolumeChange(_ newValue: Float) {
        guard isMonitoring else { return }
        if Date() < ignoreVolumeEventsUntil {
            lastKnownVolume = newValue
            return
        }

        let delta = newValue - lastKnownVolume
        guard abs(delta) >= 0.005 else { return }

        let step: Double = delta > 0 ? 6.0 : -6.0
        lastKnownVolume = newValue
        onVolumeStep?(step)

        // Only recenter at the extremes so normal mid-range presses NEVER lock out rapid taps
        if let slider = hiddenSlider, (newValue <= 0.12 || newValue >= 0.88) {
            nudgeOffExtremesIfNeeded(slider, current: newValue)
        }
    }

    private func nudgeOffExtremesIfNeeded(_ slider: UISlider, current: Float) {
        guard current <= 0.12 || current >= 0.88 else { return }
        let target: Float = current <= 0.12 ? 0.25 : 0.75
        ignoreVolumeEventsUntil = Date().addingTimeInterval(0.18)
        lastKnownVolume = target
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak slider] in
            guard let self, self.isMonitoring, let slider else { return }
            self.ignoreVolumeEventsUntil = Date().addingTimeInterval(0.18)
            slider.setValue(target, animated: false)
            self.lastKnownVolume = target
        }
    }
}

/// On-screen invisible MPVolumeView (alpha 0.01) mounted ONLY while hardware volume interception is active,
/// suppressing iOS's system volume HUD during Mac volume control without breaking HUD when inactive.
struct HardwareVolumeHUDBlocker: UIViewRepresentable {
    let controller: HardwareVolumeController
    let isActive: Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        container.backgroundColor = .clear
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        syncVolumeView(in: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        syncVolumeView(in: uiView)
    }

    private func syncVolumeView(in container: UIView) {
        if isActive {
            let volumeView: MPVolumeView
            if let existing = container.subviews.first(where: { $0 is MPVolumeView }) as? MPVolumeView {
                volumeView = existing
            } else {
                let created = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
                created.alpha = 0.01
                container.addSubview(created)
                volumeView = created
            }
            let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider
            controller.attachHiddenSlider(slider)
            controller.setActive(true)
        } else {
            controller.setActive(false, restoreSystemVolume: true)
            for sub in container.subviews {
                sub.removeFromSuperview()
            }
            controller.attachHiddenSlider(nil)
        }
    }
}
