// Frame times and the frame-rate limit, through the Darwin notification states the xnu-nvg driver keeps at every
// present (metal/core/nvg_present_tick.h). Nothing here touches the GPU.
import AppKit
import notify

struct FrameStats: Equatable {
    var app: String
    var fps: Double
    var ms: Double        // mean frame time of the last second
    var lowMs: Double     // mean of the slowest 1 % of the last 1000 frames
}

@MainActor
final class Frames {
    static let shared = Frames()
    static let limits = [0, 30, 40, 60, 75, 90, 120, 144]
    private var tokens: [String: Int32] = [:]

    private func token(_ name: String) -> Int32? {
        if let t = tokens[name] { return t }
        if tokens.count > 64 { tokens.filter { $0.key.hasSuffix(".limit") == false }.forEach { notify_cancel($0.value); tokens[$0.key] = nil } }
        var t: Int32 = 0
        guard notify_register_check(name, &t) == 0 else { return nil }
        tokens[name] = t
        return t
    }

    private func state(_ name: String) -> UInt64 {
        var v: UInt64 = 0
        guard let t = token(name), notify_get_state(t, &v) == 0 else { return 0 }
        return v
    }

    private func stats(_ pid: pid_t) -> FrameStats? {
        let v = state("org.nvmetrics.nvg.fps.\(pid)")
        let now = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000_000) & 0xffff
        guard v & 0xffff != 0, (now &- (v >> 48)) & 0xffff <= 3 else { return nil }
        return FrameStats(app: NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)",
                          fps: Double(v & 0xffff) / 10, ms: Double(v >> 16 & 0xffff) / 100, lowMs: Double(v >> 32 & 0xffff) / 100)
    }

    /// the front app; when it does not present itself (a helper does), whoever presented last
    func read() -> FrameStats? {
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, let s = stats(pid) { return s }
        let last = state("org.nvmetrics.nvg.fps.last")
        return last > 0 && last < UInt64(Int32.max) ? stats(pid_t(last)) : nil
    }

    /// 0: no limit. It holds while NVMetrics runs; NVG_FPS_LIMIT in env.txt wins over it
    func setLimit(_ fps: Int) {
        guard let t = token("org.nvmetrics.nvg.limit") else { return }
        notify_set_state(t, UInt64(max(0, fps)))
    }
}
