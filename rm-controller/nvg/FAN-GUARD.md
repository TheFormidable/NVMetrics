# Ayudante de ventiladores para xnu-nvg (sin instalar, sin probar en tarjeta)

`nvmetrics_fan_guard.c` pone una velocidad manual por la NVML de NVIDIA (`SetFanSpeed_v2`) y vuelve a AUTO
(`SetDefaultFanSpeed_v2`, comprobado con `GetFanControlPolicy_v2`) si la app se cierra o calla 5 s, la GPU llega a
75 °C o no da la temperatura, una llamada falla o se cuelga 5 s, llega una señal o muere cualquiera de sus dos
procesos. `test_fan_guard.sh` lo prueba con una NVML falsa (14/14).

Límite: si mueren los dos procesos a la vez, o la GPU no responde, el manual queda puesto hasta apagar.

## Falta para poder usarlo (nada de esto está hecho)

1. **Excepción a la norma del 17-dic (decide Isaac).** Escribir ventiladores pide root, y nuestro runtime rechaza
   todo root que no sea de Apple (`xnu-nvg/native/nvg_root.h`, `nvg_root_refused()`, usada por `rmt_xnvg.c` y
   `nvrm_backend.c`). El cambio: admitir además un único ejecutable,
   `/Library/PrivilegedHelperTools/org.nvmetrics.nvg/nvmetrics-fan-guard`, solo si `proc_pidpath` da esa ruta
   exacta, el fichero y sus carpetas son de root y nadie más puede escribirlos, y su firma es válida (`CS_VALID`).
2. Instalar en esa carpeta, propiedad de root, el ayudante y copias de `libnvidia-ml.dylib` y `libnvg_vulkan.dylib`
   (un proceso root nunca debe cargar librerías desde una carpeta del usuario).
3. Un servicio launchd a demanda y el botón en la app.
4. Primera prueba con Isaac delante: comprobar que la RTX 5050 acepta la escritura y la vuelta a AUTO.
