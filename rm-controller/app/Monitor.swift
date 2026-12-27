// The on-screen panel, the CSV log and the "all readings" card. Everything here only reads what nvmetrics-agent
// already sends: no extra NVML session and no extra query, so the GPU rests as much as before.
import SwiftUI
import AppKit
import Combine

extension Sample {
    /// every reading the agent gave, (name, value); what nobody answers is left out
    var rows: [(String, String)] {
        var r: [(String, String)] = []
        func add(_ name: String, _ v: Double?, _ unit: String, _ digits: Int = 0) {
            if let v { r.append((name, "\(Fmt.num(v, digits)) \(unit)")) }
        }
        func num(_ name: String, _ v: Int?, _ unit: String) { if let v { r.append((name, "\(v) \(unit)")) } }
        func range(_ name: String, _ now: Int?, _ low: Int?, _ high: Int?) {
            if let now, let low, let high { r.append((name, "\(now) MHz (\(low) a \(high))")) }
        }
        add("Temperatura GPU", temp_gpu_c, "°C"); add("Temperatura VRAM", temp_mem_c, "°C")
        add("Temperatura placa", temp_board_c, "°C")
        num("Máxima de trabajo", temp_max_c, "°C"); num("Freno térmico", temp_slowdown_c, "°C")
        num("Apagado térmico", temp_shutdown_c, "°C")
        if let f = fan_rpm { r.append(("Ventiladores", f.isEmpty ? "parados" : f.map(String.init).joined(separator: " / ") + " RPM")) }
        num("Ventilador (mando)", fan_pct, "%")
        add("Consumo", power_w, "W", 1); add("Consumo medio", power_avg_w, "W", 1); add("Límite de potencia", power_limit_w, "W")
        if let a = power_min_w, let b = power_max_w { r.append(("Límite admitido", "\(Fmt.num(a)) a \(Fmt.num(b)) W")) }
        add("Límite de fábrica", power_default_w, "W"); add("Energía desde el arranque", energy_total_wh, "Wh", 1)
        num("Reloj GPU", clock_gpu_mhz, "MHz"); num("Reloj GPU máximo", clock_gpu_max_mhz, "MHz")
        num("Reloj SM", clock_sm_mhz, "MHz"); num("Reloj memoria", clock_mem_mhz, "MHz")
        num("Reloj memoria máximo", clock_mem_max_mhz, "MHz"); num("Reloj vídeo", clock_video_mhz, "MHz")
        range("Desfase GPU", offset_gpu_mhz, offset_gpu_min_mhz, offset_gpu_max_mhz)
        range("Desfase memoria", offset_mem_mhz, offset_mem_min_mhz, offset_mem_max_mhz)
        if let p = pstate { r.append(("Estado de energía", "P\(p)")) }
        num("Uso GPU", util_gpu_pct, "%"); num("Uso memoria", util_mem_pct, "%")
        num("Codificador", util_enc_pct, "%"); num("Decodificador", util_dec_pct, "%")
        if let u = vram_used_mib, let t = vram_total_mib { r.append(("VRAM", "\(u) de \(t) MiB")) }
        if let g = pcie_gen, let w = pcie_width { r.append(("PCIe", "Gen \(g) x\(w)")) }
        if throttle != nil { r.append(("Frenos", throttleText)) }
        num("Uso CPU", cpu_pct, "%")
        if let u = ram_used_mib, let t = ram_total_mib { r.append(("RAM", "\(u) de \(t) MiB")) }
        return r
    }

    var overlayLines: [String] {
        let rpm = fan_rpm.map { $0.max().map(String.init) ?? "0" } ?? "--"
        func gib(_ v: Int?) -> String { Fmt.num(v.map { Double($0) / 1024 }, 1) }
        return [
            "GPU \(Fmt.num(temp_gpu_c))°  VRAM \(Fmt.num(temp_mem_c))°  \(rpm) RPM",
            "\(Fmt.int(util_gpu_pct)) %  \(Fmt.int(clock_gpu_mhz))/\(Fmt.int(clock_mem_mhz)) MHz  \(Fmt.num(power_w)) W",
            "VRAM \(gib(vram_used_mib)) G  CPU \(Fmt.int(cpu_pct)) %  RAM \(gib(ram_used_mib)) G",
        ]
    }

    static let csvHeader = "t_ms,temp_gpu_c,temp_mem_c,temp_board_c,fan_rpm,fan_pct,power_w,power_limit_w,clock_gpu_mhz,"
        + "clock_mem_mhz,pstate,util_gpu_pct,util_mem_pct,vram_used_mib,cpu_pct,ram_used_mib"
    var csvLine: String {
        func d(_ v: Double?) -> String { v.map { String($0) } ?? "" }
        func i(_ v: Int?) -> String { v.map { String($0) } ?? "" }
        return [String(format: "%.0f", t), d(temp_gpu_c), d(temp_mem_c), d(temp_board_c), i(fan_rpm.map { $0.max() ?? 0 }),
                i(fan_pct), d(power_w), d(power_limit_w), i(clock_gpu_mhz), i(clock_mem_mhz), i(pstate), i(util_gpu_pct),
                i(util_mem_pct), i(vram_used_mib), i(cpu_pct), i(ram_used_mib)].joined(separator: ",")
    }
}

/// Publishes only when a switch changes, never per reading, so the menu that observes it is not rebuilt under the pointer.
@MainActor
final class Monitor: ObservableObject {
    static let shared = Monitor()
    static let corners = ["Arriba izquierda", "Arriba derecha", "Abajo izquierda", "Abajo derecha"]
    @Published var overlay = UserDefaults.standard.bool(forKey: "nvmetrics.overlay") {
        didSet { UserDefaults.standard.set(overlay, forKey: "nvmetrics.overlay"); show(last) }
    }
    @Published var corner = UserDefaults.standard.integer(forKey: "nvmetrics.overlay.corner") {
        didSet { UserDefaults.standard.set(corner, forKey: "nvmetrics.overlay.corner"); show(last) }
    }
    @Published private(set) var logFile: URL?
    private var log: FileHandle?
    private var panel: NSPanel?
    private var last: Sample?
    private var subscription: AnyCancellable?

    func start(agent: Agent) {
        guard subscription == nil else { return }
        subscription = agent.$latest.sink { [weak self] s in MainActor.assumeIsolated { self?.take(s) } }
    }

    private func take(_ s: Sample?) {
        last = s
        show(s)
        if let s, let log {
            do { try log.write(contentsOf: Data((s.csvLine + "\n").utf8)) } catch { toggleLog() }
        }
    }

    /// starts a new file in ~/Library/Logs/NVMetrics, or closes the open one
    func toggleLog() {
        if let h = log { try? h.close(); log = nil; logFile = nil; return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/NVMetrics")
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("registro-\(stamp.string(from: Date())).csv")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: Data((Sample.csvHeader + "\n").utf8)),
              let h = try? FileHandle(forWritingTo: url), (try? h.seekToEnd()) != nil else { return }
        log = h; logFile = url
    }

    /// a click-through panel over every space, full screen ones included; drawn again only when a reading arrives
    private func show(_ s: Sample?) {
        guard overlay, let s else { panel?.orderOut(nil); return }
        let p = panel ?? makePanel()
        panel = p
        let view = NSHostingView(rootView: OverlayView(lines: s.overlayLines))
        let size = view.fittingSize
        p.contentView = view
        guard let area = NSScreen.main?.visibleFrame else { return }
        let x = corner % 2 == 0 ? area.minX + 12 : area.maxX - size.width - 12
        let y = corner < 2 ? area.maxY - size.height - 12 : area.minY + 12
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .screenSaver; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }
}

private struct OverlayView: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { ForEach(lines, id: \.self) { Text($0) } }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.green)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.65)))
            .fixedSize()
    }
}

/// the switches, for the Ajustes page
struct MonitorCard: View {
    @ObservedObject private var monitor = Monitor.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Panel en pantalla", isOn: $monitor.overlay)
            Picker("Esquina", selection: $monitor.corner) {
                ForEach(Monitor.corners.indices, id: \.self) { Text(Monitor.corners[$0]).tag($0) }
            }
            HStack {
                Button(monitor.logFile == nil ? "Empezar registro CSV" : "Parar registro") { monitor.toggleLog() }
                if let url = monitor.logFile {
                    Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AllReadingsCard: View {
    let sample: Sample?
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
            ForEach(sample?.rows ?? [], id: \.0) { row in
                GridRow { Text(row.0).foregroundStyle(.secondary); Text(row.1).monospacedDigit() }
            }
        }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
    }
}
