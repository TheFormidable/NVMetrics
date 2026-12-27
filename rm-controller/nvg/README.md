# NVMetrics con el driver xnu-nvg (solo lectura)

El driver xnu-nvg no publica el servicio `NVRM`, así que el agente de `agent/` no lee nada con él.
`nvmetrics_nvml.c` es un `nvmetrics-agent` alternativo que pide todo a la NVML de NVIDIA
(`libnvidia-ml.dylib` de xnu-nvg) y escribe el mismo JSON que ya lee la app. Sin cambios en el driver.

```bash
rm-controller/nvg/Build.command   # pasa test.sh, crea ~/Applications/NVMetrics NVG.app y la abre
```

- La temperatura de VRAM y de placa salen del bloque RUSD (`rusd_xnvg.c`), la misma fuente que el agente por RM.
- Lee: temperaturas, potencia y límite, relojes, P-state, uso, motivos de freno, RPM y VRAM.
- Lo que la NVML no conteste sale como `--`.
- Sin control de ventiladores, Eco, Reposo ni boost.
- `test.sh` prueba con una NVML falsa.

## Panel (rm-controller/app)

- Menú o pestaña «Panel»: panel en pantalla, perfiles, límite de FPS, gráficas de hasta 2 h y registro CSV en
  `~/Library/Logs/NVMetrics`. Atajos ⌃⌥⌘O, ⌃⌥⌘R y ⌃⌥⌘P.
- FPS y tiempos de cuadro necesitan un driver con `metal/core/nvg_present_tick.h` (rama claude/project-thread-3knjfz).
- Curva de ventiladores: pestaña «Ventiladores» (ver FAN-GUARD.md).
- `nvmetrics_tune.c` (potencia, temperatura, relojes): sin instalar ni activar. `test_tune.sh`.
