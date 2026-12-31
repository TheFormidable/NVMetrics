#!/bin/bash
# Quita el ayudante de ventiladores: al pararse devuelve los ventiladores al automático de NVIDIA y la potencia y la
# temperatura a los valores de fábrica.
D=/Library/PrivilegedHelperTools/org.nvmetrics.nvg
P=/Library/LaunchDaemons/org.nvmetrics.nvg.fan.plist
LOG=/Library/Logs/org.nvmetrics.nvg.fan.log
echo "quitando (contraseña de administrador):"
sudo /bin/sh -c "launchctl bootout system/org.nvmetrics.nvg.fan 2>/dev/null; sleep 3; rm -f '$P'; rm -rf '$D' '$D.curve' '$D.power'"
tail -3 "$LOG" 2>/dev/null
if tail -3 "$LOG" 2>/dev/null | grep -q "automatico de NVIDIA confirmado"; then echo "OK: quitado, ventiladores en automático"
else echo "Quitado. No consta en el registro que volviera al automático: apaga y enciende el Mac para asegurarlo."; fi
