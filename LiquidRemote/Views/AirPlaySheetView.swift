import SwiftUI
import LiquidProtocol

struct AirPlaySheetView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Salidas de audio")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)

                Spacer()

                Button("Listo") {
                    dismiss()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            List {
                // On-demand AAC live stream to this iPhone
                Button {
                    viewModel.togglePhoneAudioStreaming()
                    if !viewModel.isStreamingToPhone {
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "iphone")
                            .font(.title3)
                            .foregroundStyle(viewModel.isStreamingToPhone ? Color.white : Color.white.opacity(0.8))
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Este iPhone")
                                .font(.body.weight(viewModel.isStreamingToPhone ? .semibold : .regular))
                                .foregroundStyle(.white)
                            Text(phoneSubtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.60))
                        }

                        Spacer()

                        if viewModel.isConnectingPhoneAudio {
                            ProgressView()
                                .tint(.white)
                        } else if viewModel.isStreamingToPhone {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .listRowBackground(viewModel.isStreamingToPhone ? Color.white.opacity(0.12) : Color.clear)
                .listRowSeparatorTint(Color.white.opacity(0.12))

                if viewModel.airPlayDevices.isEmpty {
                    ContentUnavailableView(
                        "Sin salidas AirPlay",
                        systemImage: "airplayaudio",
                        description: Text("Conecta con tu Mac o inicia Apple Music para ver las salidas disponibles.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(viewModel.airPlayDevices) { device in
                        let isSelected = device.selected && !viewModel.isStreamingToPhone
                        Button {
                            viewModel.selectAirPlayDevice(device)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: iconName(for: device.kind))
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.75))
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name)
                                        .font(.body.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(.white)
                                    if device.available == false {
                                        Text("No disponible")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.55))
                                    }
                                }

                                Spacer()

                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .disabled(device.available == false)
                        .listRowBackground(isSelected ? Color.white.opacity(0.10) : Color.clear)
                        .listRowSeparatorTint(Color.white.opacity(0.12))
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(Color.black.opacity(0.14))
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(28)
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
    }

    private var phoneSubtitle: String {
        if viewModel.isConnectingPhoneAudio {
            return "Conectando audio…"
        }
        if viewModel.isStreamingToPhone {
            return "Escuchando en vivo (AAC) — toca para detener"
        }
        return "Escuchar audio del Mac en este iPhone"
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
