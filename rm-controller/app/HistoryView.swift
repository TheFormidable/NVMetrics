// Long graphs: the last 5 minutes, 30 minutes or 2 hours of one reading, averaged into at most 300 points.
import SwiftUI
import Charts

struct HistoryView: View {
    private static let metrics: [(name: String, value: (Reading) -> Double?)] = [
        ("Temperatura GPU (°C)", { $0.sample.temp_gpu_c }), ("Temperatura VRAM (°C)", { $0.sample.temp_mem_c }),
        ("Ventiladores (RPM)", { $0.sample.fan_rpm.map { Double($0.max() ?? 0) } }), ("Consumo (W)", { $0.sample.power_w }),
        ("Reloj GPU (MHz)", { $0.sample.clock_gpu_mhz.map(Double.init) }),
        ("Reloj memoria (MHz)", { $0.sample.clock_mem_mhz.map(Double.init) }),
        ("Uso GPU (%)", { $0.sample.util_gpu_pct.map(Double.init) }),
        ("VRAM usada (MiB)", { $0.sample.vram_used_mib.map(Double.init) }),
        ("Uso CPU (%)", { $0.sample.cpu_pct.map(Double.init) }), ("RAM usada (MiB)", { $0.sample.ram_used_mib.map(Double.init) }),
        ("FPS", { $0.frames?.fps }), ("Tiempo de cuadro (ms)", { $0.frames?.ms }), ("1 % peor (ms)", { $0.frames?.lowMs }),
    ]
    @State private var metric = 0
    @State private var minutes = 5
    @State private var points: [(date: Date, value: Double)] = []

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("Lectura", selection: $metric) { ForEach(Self.metrics.indices, id: \.self) { Text(Self.metrics[$0].name).tag($0) } }
                Picker("Tramo", selection: $minutes) { Text("5 min").tag(5); Text("30 min").tag(30); Text("2 h").tag(120) }
                    .pickerStyle(.segmented).frame(width: 220)
            }
            Chart(points, id: \.date) { LineMark(x: .value("Hora", $0.date), y: .value("Valor", $0.value)).foregroundStyle(Theme.green) }
            if let low = points.map(\.value).min(), let high = points.map(\.value).max() {
                Text("Mínimo \(Fmt.num(low, 1)) · máximo \(Fmt.num(high, 1))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14).frame(minWidth: 560, minHeight: 320)
        .task(id: "\(metric)-\(minutes)") {        // redraws while the window is open, not once per reading
            while !Task.isCancelled {
                points = load()
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { break }
            }
        }
    }

    @MainActor private func load() -> [(date: Date, value: Double)] {
        let all = Monitor.shared.history
        guard let end = all.last?.sample.t else { return [] }
        let start = end - Double(minutes) * 60_000, width = Double(minutes) * 200   // ms per point
        var sums: [Int: (Double, Int)] = [:]
        for r in all where r.sample.t >= start {
            guard let v = Self.metrics[metric].value(r) else { continue }
            let k = Int((r.sample.t - start) / width)
            sums[k] = ((sums[k]?.0 ?? 0) + v, (sums[k]?.1 ?? 0) + 1)
        }
        return sums.keys.sorted().map { (Date(timeIntervalSince1970: (start + Double($0) * width) / 1000), sums[$0]!.0 / Double(sums[$0]!.1)) }
    }
}
