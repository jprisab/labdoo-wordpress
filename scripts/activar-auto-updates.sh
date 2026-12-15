#!/bin/bash
# Activa las actualizaciones automáticas de WordPress en www.labdoo.org: core (también versiones
# mayores), plugins y traducciones; los temas no. Se lanza una vez, como root, desde una copia de
# este repositorio en el servidor:
#   sudo bash scripts/activar-auto-updates.sh
#
# Qué hace, parando al primer error:
#   1. Copia de seguridad de wp-config.php en /root/backups-AAAAMMDD/auto-updates-HHMMSS/.
#   2. Instala mu-plugins/labdoo-auto-updates.php y server/cron/labdoo-php-reload (/etc/cron.d).
#   3. wp-config.php: WP_AUTO_UPDATE_CORE pasa de false a true.
#   4. Recarga php8.3-fpm y comprueba la web y los ajustes; si algo falla, vuelve atrás.
#   5. Prueba el aviso: deja el fichero de recarga y espera a que el cron recargue PHP-FPM.
#
# Para deshacerlo: copiar wp-config.php de la copia (cp -p), borrar
# wp-content/mu-plugins/labdoo-auto-updates.php y /etc/cron.d/labdoo-php-reload, y
# systemctl reload php8.3-fpm.
set -euo pipefail

W=/var/www/www.labdoo.org
REPO="$(cd "$(dirname "$0")/.." && pwd)"
C=$W/wp-config.php
M=$W/wp-content/mu-plugins/labdoo-auto-updates.php
CRON=/etc/cron.d/labdoo-php-reload
FLAG=$W/wp-content/.labdoo-reload-php
B=/root/backups-$(date +%Y%m%d)/auto-updates-$(date +%H%M%S)
OFF="define('WP_AUTO_UPDATE_CORE', false);"
ON="define('WP_AUTO_UPDATE_CORE', true);"

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK  $*"; }
get() { curl -sk --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' "$@"; }
wp_() { sudo -u www-data /usr/local/bin/wp --path="$W" "$@"; }

[ "$(id -u)" = 0 ] || die "lanzar con sudo"
for f in mu-plugins/labdoo-auto-updates.php server/cron/labdoo-php-reload; do
  [ -f "$REPO/$f" ] || die "falta $REPO/$f"
done
[ -x /usr/local/bin/wp ] || die "falta WP-CLI en /usr/local/bin/wp"
[ "$(grep -c 'WP_AUTO_UPDATE_CORE' "$C")" = 1 ] && grep -qF "$OFF" "$C" \
  || die "no encuentro una sola línea «$OFF» en $C (¿ya se aplicó?)"
php -l "$REPO/mu-plugins/labdoo-auto-updates.php" >/dev/null || die "el mu-plugin tiene errores de sintaxis"

# 1. Copia de seguridad
mkdir -p "$B"; chmod 700 "$(dirname "$B")" "$B"
cp -p "$C" "$B/wp-config.php"
ok "copia en $B"

restaurar() {
  cp -p "$B/wp-config.php" "$C"
  rm -f "$M" "$CRON" "$FLAG"
  systemctl reload php8.3-fpm
  echo "Restaurado: wp-config.php de $B, sin mu-plugin ni cron" >&2
}

# 2. mu-plugin y cron
install -o www-data -g www-data -m 644 "$REPO/mu-plugins/labdoo-auto-updates.php" "$M"
install -o root -g root -m 644 "$REPO/server/cron/labdoo-php-reload" "$CRON"
ok "mu-plugin y $CRON"

# 3. wp-config.php
python3 - "$C" "$OFF" "$ON" <<'PY'
import sys
p, off, on = sys.argv[1:]
s = open(p).read()
assert s.count(off) == 1
open(p + '.new', 'w').write(s.replace(off, on, 1))
PY
chown --reference="$C" "$C.new"; chmod --reference="$C" "$C.new"; mv "$C.new" "$C"
ok "wp-config.php: $ON"

# 4. Recarga y comprobaciones
systemctl reload php8.3-fpm
sleep 2
fail=0
for u in /en/ /deu/de/; do
  got=$(get -o /dev/null -w '%{http_code}' "https://www.labdoo.org$u") || true
  if [ "$got" = 200 ]; then ok "$u → 200"; else echo "MAL $u → $got"; fail=1; fi
done
res=$(wp_ eval 'echo ( true === WP_AUTO_UPDATE_CORE
  && apply_filters( "auto_update_plugin", false, (object) array() )
  && apply_filters( "auto_update_translation", false, (object) array() )
  && ! apply_filters( "auto_update_theme", true, (object) array() ) ) ? "si" : "no";' 2>&1) || true
if [ "$res" = si ]; then ok "core, plugins y traducciones automáticos; temas no"; else echo "MAL ajustes: $res"; fail=1; fi
if [ $fail != 0 ]; then restaurar; die "alguna comprobación ha fallado"; fi

# 5. Prueba del aviso → cron → recarga (el fichero se fecha 2 min atrás para no esperar de más)
sudo -u www-data touch -d '2 minutes ago' "$FLAG"
echo "..  esperando al cron (hasta 90 s)"
for _ in $(seq 18); do [ -e "$FLAG" ] || break; sleep 5; done
if [ -e "$FLAG" ]; then
  rm -f "$FLAG"
  echo "AVISO: el cron no ha recogido el aviso en 90 s; revisar $CRON y «journalctl -t labdoo-php-reload»"
else
  ok "el cron ha recargado php8.3-fpm ($(journalctl -t labdoo-php-reload -n 1 -o short-iso --no-pager | tail -1))"
fi

echo
echo "Hecho. WordPress $(wp_ core version); actualizaciones disponibles:"
wp_ core check-update --fields=version,update_type 2>/dev/null || true
echo "Se instalan solas en la próxima comprobación de WordPress (cada 12 h); llega un correo al administrador."
