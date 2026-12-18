import SwiftUI
import AppKit

struct MenuBarView: View {
    @ObservedObject var controller: MusicController
    @ObservedObject var network: NetworkEngine
    @State private var copiedIP = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Clean header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(network.isRunning ? Color.accentColor.opacity(0.18) : Color.orange.opacity(0.18))
                    Image(systemName: "music.note")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(network.isRunning ? Color.accentColor : Color.orange)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text("metoo")
                        .font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(network.isRunning ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(statusSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }

            // Friendly basic info card
            VStack(spacing: 8) {
                HStack {
                    Label("Dispositivos", systemImage: "iphone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(connectedDevicesLabel)
                        .font(.caption.weight(.medium))
                }

                Divider()
                    .opacity(0.5)

                HStack {
                    Label("Apple Music", systemImage: "play.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(controller.isMusicRunning ? LocalizedStringKey("Abierto") : LocalizedStringKey("En espera"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(controller.isMusicRunning ? .primary : .secondary)
                }

                Divider()
                    .opacity(0.5)

                HStack {
                    Label("Dirección", systemImage: "network")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(network.localIPAddress, forType: .string)
                        copiedIP = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedIP = false
                        }
                    } label: {
                        Text(copiedIP ? String(localized: "Copiada") : network.localIPAddress)
                            .font(.caption.monospaced().weight(.medium))
                            .foregroundStyle(copiedIP ? .green : .primary)
                    }
                    .buttonStyle(.plain)
                    .help("Haz clic para copiar la IP local")
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Minimal actions
            HStack {
                Button {
                    network.stop()
                    network.start()
                    controller.refreshState(forceFullRefresh: true)
                } label: {
                    Label("Reiniciar", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Salir") {
                    network.stop()
                    NSApplication.shared.terminate(nil)
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 240)
    }

    private var statusSummary: String {
        if !network.isRunning {
            return String(localized: "Sin conexión")
        }
        if network.connectedClientsCount > 0 {
            return String(localized: "Conectado")
        }
        return String(localized: "Listo para conectar")
    }

    private var connectedDevicesLabel: String {
        switch network.connectedClientsCount {
        case 0: return String(localized: "Ninguno")
        case 1: return String(localized: "1 iPhone")
        default: return String(localized: "\(network.connectedClientsCount) dispositivos")
        }
    }
}
