# Ayudante de ventiladores de NVMetrics NVG

Curva propia desde 50 °C por la NVML de NVIDIA (`SetFanSpeed_v2`); `nvmetrics_fan_guard.c --curve`, como servicio
de arranque. Aún **sin probar en tarjeta**.

| Temperatura | Ventiladores |
|---|---|
| < 50 °C (o baja hasta 45) | automático de NVIDIA (se paran solos hacia 43) |
| 50 / 55 / 60 / 65 / 70 °C | 35 / 45 / 55 / 70 / 85 % (cada escalón se suelta 5 °C más abajo) |
| ≥ 75 °C (hasta volver a 70) | automático de NVIDIA |

Vuelve a automático si se para, falla una llamada, no da temperatura, se cuelga 5 s o muere uno de sus dos procesos.
Si mueren los dos a la vez o la GPU no responde, la velocidad queda puesta hasta apagar.

    ./fan-install.command                    # instalar (pide contraseña)
    ./fan-uninstall.command                  # quitar y volver al automático
    ./fan-install.command --solo-construir   # solo comprobar que construye y lee

Ya instalado: `./fan-test.command` comprueba la orden de velocidad, el reposo sin y con servicio y dormir/despertar
(`test_fan_test.sh` lo prueba con sustitutos). Registro: `/Library/Logs/org.nvmetrics.nvg.fan.log`.

## Curva propia

La app (Ajustes → Curva de ventiladores) la guarda en `/Library/PrivilegedHelperTools/org.nvmetrics.nvg.curve`
(pide contraseña; fichero de root). Hasta 8 puntos `C:%` (40–74 °C, 30–100 %, nunca bajando; mínimo 45 % desde 65 °C
y 55 % desde 70 °C). Con 75 °C o más manda NVIDIA. Si falta o está mal, la curva de la tabla. Se relee cada 2 s.

## Potencia y temperatura

La app (Panel → Potencia y temperatura) las guarda en `/Library/PrivilegedHelperTools/org.nvmetrics.nvg.power`
(pide contraseña; fichero de root): `power=110..150` (W) y `temp=65..87` (°C), una o las dos (la app solo ofrece la
temperatura si la tarjeta da el objetivo; la RTX 5050 de Isaac no lo da por NVML). El ayudante las aplica,
comprueba cada 30 s que sigan puestas (el reposo las borra) y al quitar el fichero, pararse o desinstalarse vuelve a
los valores de fábrica. Si el fichero está mal o lo puede escribir otro, no cambia nada. Sin relojes ni desfases.

## Root

Excepción aprobada por Isaac el 27-dic, en `xnu-nvg/native/nvg_root.h` (commit c2c4825): solo el ejecutable
`/Library/PrivilegedHelperTools/org.nvmetrics.nvg/nvmetrics-fan-guard`, con firma válida y él y sus carpetas de root
sin escritura para nadie más. Es espacio de usuario: no toca los kexts ni pide reiniciar. El 31-dic Isaac la amplió
al límite de potencia (110–150 W) y al objetivo de temperatura (65–87 °C). El binario solo llama a ventiladores,
temperatura y potencia (la NVML de NVIDIA hace además sus consultas internas al abrirse).

Pruebas: `test_fan_guard.sh` (NVML falsa, 69/69) y `xnu-nvg/native/tests/test_root_fan.sh` (36/36).
En la RTX 5050 (27-dic): acepta la escritura, 35 % a 50 °C (~1050-1180 RPM), suelta a 45; reposo con servicio 11,9 W de
mediana, 89 % en P8. Sin comprobar: dormir/despertar.
