// Power limit and temperature target (Isaac approved 110–150 W and 65–87 °C on 31-dic). The app never writes to the
// card: it saves a root-owned file, asking for the administrator password, and the root helper
// (nvg/nvmetrics_fan_guard.c) checks it again and applies it. Clocks and offsets are read only.
import SwiftUI
import AppKit

enum Tune {
    static let path = "/Library/PrivilegedHelperTools/org.nvmetrics.nvg.power"
    static let watts = 110...150, degrees = 65...87
    /// the installed helper is new enough to apply the file
    static var helperAppliesPower: Bool {
        FileManager.default.contents(atPath: Curve.helper)?.range(of: Data("org.nvmetrics.nvg.power".utf8)) != nil
    }

    static func load() -> (watts: Int?, degrees: Int?) {
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        var found: [String: Int] = [:]
        for pair in text.split(whereSeparator: \.isWhitespace) {
            let v = pair.split(separator: "=")
            if v.count == 2 { found[String(v[0])] = Int(v[1]) }
        }
        return (found["power"].flatMap { watts.contains($0) ? $0 : nil },
                found["temp"].flatMap { degrees.contains($0) ? $0 : nil })
    }

    /// both nil: factory values. Returns what went wrong, nil when done
    @MainActor static func save(watts w: Int?, degrees d: Int?) -> String? {
        var parts: [String] = []
        if let w { parts.append("power=\(min(max(w, watts.lowerBound), watts.upperBound))") }
        if let d { parts.append("temp=\(min(max(d, degrees.lowerBound), degrees.upperBound))") }
        let text = parts.joined(separator: " ")                              // letters, digits, '=' and ' ' only
        let command = parts.isEmpty ? "rm -f \(path)"
            : "mkdir -p /Library/PrivilegedHelperTools && echo '\(text)' > \(path) && chown root:wheel \(path) && chmod 644 \(path)"
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")?.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }
}

struct TuneCard: View {
    let sample: Sample?
    @State private var watts = Tune.load().watts ?? 130
    @State private var degrees = Tune.load().degrees ?? 83
    @State private var limitTemp = Tune.load().degrees != nil
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(sample?.temp_target_c == nil ? "Potencia" : "Potencia y temperatura").font(.headline)
            Text("Ahora: límite \(Fmt.num(sample?.power_limit_w)) W (de fábrica \(Fmt.num(sample?.power_default_w)) W)"
                 + (sample?.temp_target_c.map { ", objetivo \($0) °C" } ?? ""))
            Stepper("Límite de potencia: \(watts) W", value: $watts, in: Tune.watts, step: 5)
            if sample?.temp_target_c != nil {           // only where the card offers a temperature target
                HStack {
                    Toggle("Objetivo de temperatura", isOn: $limitTemp)
                    Stepper("\(degrees) °C", value: $degrees, in: Tune.degrees).disabled(!limitTemp)
                }
            }
            HStack {
                Button("Aplicar") {
                    message = Tune.save(watts: watts, degrees: limitTemp && sample?.temp_target_c != nil ? degrees : nil) ?? "Guardado; se aplica en 2 s."
                }.disabled(!Tune.helperAppliesPower)
                Button("De fábrica") {
                    message = Tune.save(watts: nil, degrees: nil) ?? "De fábrica."
                    watts = 130; limitTemp = false
                }
            }
            Text(message).foregroundStyle(Theme.warn)
            if !Tune.helperAppliesPower {
                Text("El ayudante instalado no aplica potencia todavía: reinstálalo con fan-install.command.")
                    .foregroundStyle(.secondary)
            }
            Text("Desfase del núcleo \(Fmt.int(sample?.offset_gpu_mhz)) MHz, memoria \(Fmt.int(sample?.offset_mem_mhz)) MHz (solo lectura).")
                .foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
