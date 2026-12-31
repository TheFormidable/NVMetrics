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
(`dormir` hace solo lo de dormir; el Mac despierta solo; `test_fan_test.sh` lo prueba con sustitutos). Registro: `/Library/Logs/org.nvmetrics.nvg.fan.log`.

## Root

Excepción aprobada por Isaac el 27-dic, en `xnu-nvg/native/nvg_root.h` (commit c2c4825): solo el ejecutable
`/Library/PrivilegedHelperTools/org.nvmetrics.nvg/nvmetrics-fan-guard`, con firma válida y él y sus carpetas de root
sin escritura para nadie más. Es espacio de usuario: no toca los kexts ni pide reiniciar. El binario solo llama a
ventiladores y temperatura (la NVML de NVIDIA hace además sus consultas internas al abrirse).

Pruebas: `test_fan_guard.sh` (NVML falsa, 37/37) y `xnu-nvg/native/tests/test_root_fan.sh` (36/36).
En la RTX 5050 (27-dic): acepta la escritura, 35 % a 50 °C (~1050-1180 RPM), suelta a 45; reposo con servicio 11,9 W de
mediana, 89 % en P8. Sin comprobar: dormir/despertar.
