// Three saved set-ups of the panel: what it shows, where, the frame-rate limit and how often the card is read.
import SwiftUI

struct PanelProfile: Codable {
    var overlay: Bool
    var corner: Int
    var items: [String]
    var fpsLimit: Int
    var intervalMs: Int
}

@MainActor
final class Profiles: ObservableObject {
    static let shared = Profiles()
    static let names = ["Escritorio", "Juego", "Prueba"]
    @Published private(set) var current = UserDefaults.standard.integer(forKey: "nvmetrics.profile.current")
    private var saved: [Int: PanelProfile] = {
        guard let d = UserDefaults.standard.data(forKey: "nvmetrics.profiles"),
              let p = try? JSONDecoder().decode([Int: PanelProfile].self, from: d) else { return [:] }
        return p
    }()

    func has(_ i: Int) -> Bool { saved[i] != nil }

    func save(_ i: Int) {
        let m = Monitor.shared
        saved[i] = PanelProfile(overlay: m.overlay, corner: m.corner, items: m.items.sorted(), fpsLimit: m.fpsLimit,
                                intervalMs: m.agent?.intervalMs ?? 1000)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "nvmetrics.profiles")
        select(i)
    }

    func apply(_ i: Int) {
        guard let p = saved[i] else { return }
        let m = Monitor.shared
        m.items = Set(p.items); m.corner = p.corner; m.fpsLimit = p.fpsLimit; m.overlay = p.overlay
        m.agent?.intervalMs = p.intervalMs
        select(i)
    }

    /// the next saved one
    func next() {
        for step in 1...Self.names.count {
            let i = (current + step) % Self.names.count
            if has(i) { apply(i); return }
        }
    }

    private func select(_ i: Int) {
        current = i
        UserDefaults.standard.set(i, forKey: "nvmetrics.profile.current")
    }
}

struct ProfilesCard: View {
    @ObservedObject private var profiles = Profiles.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Perfiles del panel").font(.headline)
            ForEach(Profiles.names.indices, id: \.self) { i in
                HStack {
                    Text(Profiles.names[i] + (profiles.current == i && profiles.has(i) ? " ✓" : "")).frame(width: 100, alignment: .leading)
                    Button("Usar") { profiles.apply(i) }.disabled(!profiles.has(i))
                    Button("Guardar lo actual") { profiles.save(i) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
