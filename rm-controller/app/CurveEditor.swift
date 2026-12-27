// The user's fan curve. The root helper (nvg/nvmetrics_fan_guard.c) reads it from a root-owned file and checks it
// again with the same rules, so saving asks for the administrator password.
import SwiftUI
import AppKit

struct CurvePoint: Equatable { var c: Int; var pct: Int }

enum Curve {
    static let path = "/Library/PrivilegedHelperTools/org.nvmetrics.nvg.curve"
    static let helper = "/Library/PrivilegedHelperTools/org.nvmetrics.nvg/nvmetrics-fan-guard"
    /// the installed helper is new enough to read the file
    static var helperReadsCurve: Bool {
        FileManager.default.contents(atPath: helper)?.range(of: Data("org.nvmetrics.nvg.curve".utf8)) != nil
    }
    static let builtIn = [CurvePoint(c: 50, pct: 35), CurvePoint(c: 55, pct: 45), CurvePoint(c: 60, pct: 55),
                          CurvePoint(c: 65, pct: 70), CurvePoint(c: 70, pct: 85)]

    static func load() -> [CurvePoint] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return builtIn }
        let points = text.split(whereSeparator: \.isWhitespace).compactMap { pair -> CurvePoint? in
            let v = pair.split(separator: ":").compactMap { Int($0) }
            return v.count == 2 ? CurvePoint(c: v[0], pct: v[1]) : nil
        }
        return problem(points) == nil ? points : builtIn
    }

    /// the same rules as parse_curve in the helper
    static func problem(_ p: [CurvePoint]) -> String? {
        if p.isEmpty || p.count > 8 { return "Entre 1 y 8 puntos." }
        for (i, v) in p.enumerated() {
            if !(40...74).contains(v.c) || !(30...100).contains(v.pct) { return "Temperatura 40–74 °C y ventilador 30–100 %." }
            if i > 0 && (v.c <= p[i - 1].c || v.pct < p[i - 1].pct) { return "La temperatura sube y el porcentaje no baja." }
            if v.c >= 65 && v.pct < 45 || v.c >= 70 && v.pct < 55 { return "Mínimo 45 % desde 65 °C y 55 % desde 70 °C." }
        }
        return nil
    }

    /// nil: back to the built-in curve. Returns what went wrong, nil when done
    @MainActor static func save(_ points: [CurvePoint]?) -> String? {
        let command: String
        if let points {
            if let p = problem(points) { return p }
            let text = points.map { "\($0.c):\($0.pct)" }.joined(separator: " ")     // digits, ':' and ' ' only
            command = "mkdir -p /Library/PrivilegedHelperTools && echo '\(text)' > \(path) && chown root:wheel \(path) && chmod 644 \(path)"
        } else {
            command = "rm -f \(path)"
        }
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")?.executeAndReturnError(&error)
        return error?[NSAppleScript.errorMessage] as? String
    }
}

struct CurveEditorCard: View {
    @State private var points = Curve.load()
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Curva de ventiladores").font(.headline)
            ForEach(points.indices, id: \.self) { i in
                HStack {
                    Stepper("\(points[i].c) °C", value: $points[i].c, in: 40...74).frame(width: 110, alignment: .leading)
                    Stepper("\(points[i].pct) %", value: $points[i].pct, in: 30...100, step: 5).frame(width: 100, alignment: .leading)
                    Button("Quitar") { points.remove(at: i) }.disabled(points.count == 1)
                }
            }
            HStack {
                Button("Añadir punto") { if let l = points.last { points.append(CurvePoint(c: min(74, l.c + 2), pct: l.pct)) } }
                    .disabled(points.count >= 8 || (points.last?.c ?? 74) >= 74)
                Button("Guardar") { message = Curve.save(points) ?? "Guardada." }.disabled(Curve.problem(points) != nil)
                Button("La de siempre") { message = Curve.save(nil) ?? "Restaurada."; points = Curve.load() }
            }
            Text(Curve.problem(points) ?? message).foregroundStyle(Theme.warn)
            Text("Con 75 °C o más manda NVIDIA." + (Curve.helperReadsCurve ? ""
                 : " El ayudante instalado no lee esta curva todavía: reinstálalo con fan-install.command."))
                .foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
