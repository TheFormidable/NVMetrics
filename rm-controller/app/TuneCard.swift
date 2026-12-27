// Power, temperature and clocks: the ranges, read from the card. Writing stays off until the limits are approved
// (nvg/nvmetrics_tune.c is the writer; nothing installs or runs it).
import SwiftUI

struct TuneCard: View {
    let sample: Sample?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Potencia y relojes").font(.headline)
            Text("Límite de potencia: \(Fmt.num(sample?.power_limit_w)) W (la tarjeta admite \(Fmt.num(sample?.power_min_w))–\(Fmt.num(sample?.power_max_w)))")
            Text("Temperatura máxima de trabajo: \(Fmt.int(sample?.temp_max_c)) °C (ajuste previsto 65–87)")
            Text("Desfase del núcleo: \(Fmt.int(sample?.offset_gpu_mhz)) MHz (previsto −500 a +200)")
            Text("Desfase de la memoria: \(Fmt.int(sample?.offset_mem_mhz)) MHz (previsto −500 a +1000)")
            Text("Solo lectura: falta tu permiso para escribir en la tarjeta.").foregroundStyle(Theme.warn)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
