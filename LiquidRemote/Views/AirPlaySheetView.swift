import SwiftUI
import LiquidProtocol

struct AirPlaySheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var isDraggingPhoneVolume = false
    @State private var localPhoneVolume: Double = 50
    @State private var draggingDeviceNames = Set<String>()
    @State private var localDeviceVolumes: [String: Double] = [:]

    var body: some View {
        VStack(spacing: 16) {
            // Apple Music iOS 26 Now Playing Mini-Header
            HStack(spacing: 13) {
                Group {
                    if let artwork = viewModel.currentArtwork {
                        Image(uiImage: artwork)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color.white.opacity(0.12)
                            Image(systemName: "music.note")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(0.28), radius: 8, y: 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.trackName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(subtitleText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)

            // Interactive Apple Music Multi-Room Output Pills (Each selected pill controls its own volume)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    // On-demand AAC live stream to this iPhone
                    AirPlayVolumePill(
                        title: String(localized: "Este iPhone"),
                        systemImage: "iphone",
                        isSelected: viewModel.isStreamingToPhone,
                        isConnecting: viewModel.isConnectingPhoneAudio,
                        isAvailable: true,
                        volume: Binding(
                            get: { isDraggingPhoneVolume ? localPhoneVolume : viewModel.volume },
                            set: { newVal in
                                localPhoneVolume = newVal
                                viewModel.updateVolume(newVal, isFinal: false)
                            }
                        ),
                        isDragging: $isDraggingPhoneVolume,
                        onDragStarted: {
                            viewModel.beginVolumeDrag()
                        },
                        onDragEnded: { finalVal in
                            localPhoneVolume = finalVal
                            viewModel.updateVolume(finalVal, isFinal: true)
                        },
                        onTap: {
                            viewModel.togglePhoneAudioStreaming()
                        }
                    )

                    // AirPlay outputs from Mac (Multi-room + Independent volume per device)
                    ForEach(viewModel.airPlayDevices) { device in
                        let isSelected = device.selected && !viewModel.isStreamingToPhone
                        let isDeviceDragging = Binding<Bool>(
                            get: { draggingDeviceNames.contains(device.name) },
                            set: { active in
                                if active {
                                    draggingDeviceNames.insert(device.name)
                                } else {
                                    draggingDeviceNames.remove(device.name)
                                }
                            }
                        )
                        let deviceVolumeBinding = Binding<Double>(
                            get: {
                                if draggingDeviceNames.contains(device.name),
                                   let local = localDeviceVolumes[device.name] {
                                    return local
                                }
                                return viewModel.displayedVolume(for: device)
                            },
                            set: { newVal in
                                localDeviceVolumes[device.name] = newVal
                                if device.volume != nil {
                                    viewModel.updateAirPlayDeviceVolume(deviceName: device.name, volume: newVal, isFinal: false)
                                } else {
                                    viewModel.updateVolume(newVal, isFinal: false)
                                }
                            }
                        )

                        AirPlayVolumePill(
                            title: device.name,
                            systemImage: iconName(for: device.kind),
                            isSelected: isSelected,
                            isConnecting: false,
                            isAvailable: device.available != false,
                            volume: deviceVolumeBinding,
                            isDragging: isDeviceDragging,
                            onDragStarted: {
                                if device.volume != nil {
                                    viewModel.beginDeviceVolumeDrag(deviceName: device.name)
                                } else {
                                    viewModel.beginVolumeDrag()
                                }
                            },
                            onDragEnded: { finalVal in
                                localDeviceVolumes[device.name] = finalVal
                                if device.volume != nil {
                                    viewModel.updateAirPlayDeviceVolume(deviceName: device.name, volume: finalVal, isFinal: true)
                                } else {
                                    viewModel.updateVolume(finalVal, isFinal: true)
                                }
                            },
                            onTap: {
                                viewModel.toggleAirPlayDevice(device)
                            }
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 22)
            }
        }
        .onAppear {
            localPhoneVolume = viewModel.volume
        }
        .onDisappear {
            isDraggingPhoneVolume = false
            draggingDeviceNames.removeAll()
            viewModel.cancelVolumeDrag()
            viewModel.cancelAllDeviceVolumeDrags()
        }
        .onChange(of: viewModel.volume) { _, newValue in
            if !isDraggingPhoneVolume {
                localPhoneVolume = newValue
            }
        }
        .liquidGlassSheet(detents: [.fraction(0.50), .medium])
    }

    private var subtitleText: String {
        if viewModel.isStreamingToPhone {
            return String(localized: "Audio en vivo en este iPhone")
        }
        let count = viewModel.selectedAirPlayCount
        if count > 1 {
            return String(localized: "\(count) altavoces activos · Desliza para volumen")
        }
        return viewModel.artistName
    }

    private func iconName(for kind: String?) -> String {
        switch kind {
        case "computer":
            return "macbook"
        case "homepod":
            return "homepodmini.fill"
        case "appletv":
            return "appletv.fill"
        case "bluetooth":
            return "headphones"
        case "tv":
            return "tv"
        default:
            return "airplayaudio"
        }
    }
}

// MARK: - Apple Music Interactive Device / Volume Pill

private struct AirPlayVolumePill: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let isConnecting: Bool
    let isAvailable: Bool
    @Binding var volume: Double
    @Binding var isDragging: Bool
    let onDragStarted: () -> Void
    let onDragEnded: (Double) -> Void
    let onTap: () -> Void

    @State private var dragStartVolume: Double = 50
    @State private var didDragHorizontally = false

    private let pillHeight: CGFloat = 54

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let progress = max(0, min(1, volume / 100.0))

            ZStack(alignment: .leading) {
                // Base capsule track
                Capsule()
                    .fill(isSelected ? Color.white.opacity(0.30) : Color.white.opacity(0.14))

                // Active volume fill inside the selected pill (Apple Music iOS 26 style)
                if isSelected {
                    Rectangle()
                        .fill(Color.white.opacity(0.86))
                        .frame(width: max(0, width * progress))
                }

                // Device icon, label & status checkmark
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 24)

                    Text(title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)

                    Spacer()

                    if isConnecting {
                        ProgressView()
                            .tint(isSelected ? .black : .white)
                    } else if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                    } else if !isAvailable {
                        Text("No disp.")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .foregroundStyle(isSelected ? Color.black.opacity(0.88) : Color.white.opacity(isAvailable ? 0.96 : 0.42))
                .padding(.horizontal, 18)
            }
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(isSelected ? 0.24 : 0.14), lineWidth: 0.7)
            )
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isAvailable else { return }
                        if isSelected {
                            if !isDragging && !didDragHorizontally {
                                dragStartVolume = volume
                            }
                            let dx = abs(value.translation.width)
                            let dy = abs(value.translation.height)
                            if didDragHorizontally || (dx > 6 && dx > dy * 1.3) {
                                if !didDragHorizontally {
                                    onDragStarted()
                                }
                                didDragHorizontally = true
                                isDragging = true
                                let delta = (value.translation.width / width) * 100.0
                                volume = max(0, min(100, dragStartVolume + delta))
                            }
                        }
                    }
                    .onEnded { value in
                        guard isAvailable else { return }
                        if isSelected {
                            if didDragHorizontally {
                                let delta = (value.translation.width / width) * 100.0
                                let finalVol = max(0, min(100, dragStartVolume + delta))
                                isDragging = false
                                didDragHorizontally = false
                                onDragEnded(finalVol)
                            } else if abs(value.translation.width) <= 6 && abs(value.translation.height) <= 10 {
                                onTap()
                            }
                        } else if abs(value.translation.width) <= 10 && abs(value.translation.height) <= 10 {
                            onTap()
                        }
                    }
            )
            .scaleEffect(isSelected && isDragging ? 1.015 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isSelected)
            .animation(.spring(response: 0.2, dampingFraction: 0.8), value: isDragging)
        }
        .frame(height: pillHeight)
        .opacity(isAvailable ? 1.0 : 0.55)
    }
}
