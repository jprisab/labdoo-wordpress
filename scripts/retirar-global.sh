#!/bin/bash
# Despliega en www.labdoo.org la corrección de los problemas reportados por @rafael-minuesa y
# borra el sitio 9 (/global/). Se lanza una sola vez, como root, desde una copia de este
# repositorio en el servidor:
#   sudo bash scripts/retirar-global.sh
#
# Qué hace, parando al primer error:
#   1. Comprueba que el sitio 9 es /global/ y que los sitios 1 y 6 no enlazan a /global/.
#   2. Copia de seguridad en /root/backups-AAAAMMDD/retirar-global-HHMMSS/: tablas wp_9_*, sus
#      filas de red, uploads/sites/9 y los ficheros que se cambian.
#   3. Instala mu-plugins/labdoo-region-redirect.php de este repositorio y pone los enlaces
#      «Global» del menú del sitio 1 en /?region=global (docs/arquitectura.md).
#   4. functions.php del tema: el logo del chat pasa a los medios del sitio 1 y se quita el sitio 9.
#   5. .htaccess: añade las redirecciones de /global/ (bloque «Global retirado» de webroot/.htaccess).
#   6. Borra el sitio 9 (tablas y uploads/sites/9) con WP-CLI.
#   7. wp-cache-config.php y el test de salud del servidor dejan de usar /global/.
#   8. Recarga php8.3-fpm (OPcache no ve cambios en disco) y comprueba las URL.
#
# Para deshacerlo: restaurar los ficheros y el SQL de la copia (el SQL recrea las tablas y las
# filas de wp_blogs, wp_blogmeta y wp_usermeta) y descomprimir uploads-sites-9.tar.gz.
set -euo pipefail

W=/var/www/www.labdoo.org
REPO="$(cd "$(dirname "$0")/.." && pwd)"
B=/root/backups-$(date +%Y%m%d)/retirar-global-$(date +%H%M%S)
F=$W/wp-content/themes/rttheme17/functions.php
M=$W/wp-content/mu-plugins/labdoo-region-redirect.php
H=$W/.htaccess
C=$W/wp-content/wp-cache-config.php
T=/opt/labdoo-tests/labdoo_health_tests.py
GLOBAL_URL='https://www.labdoo.org/?region=global'
GLOBAL_MENU_ITEMS="398 1689 404 1792 2079 2193"   # «Global» en en, de, es, ca, fr, it (sitio 1)

wp() { sudo -u www-data /usr/local/bin/wp --path="$W" "$@"; }
q()  { wp db query --skip-column-names "$1"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "lanzar con sudo"

# 1. Comprobaciones
[ "$(q "SELECT path FROM wp_blogs WHERE blog_id=9")" = /global/ ] || die "el sitio 9 no es /global/ o ya no existe"
links=$(q "SELECT CONCAT('wp_postmeta ', post_id) FROM wp_postmeta WHERE (meta_value LIKE '%labdoo.org/global%' OR meta_value LIKE '%uploads/sites/9/%') AND post_id NOT IN (${GLOBAL_MENU_ITEMS// /,})
  UNION ALL SELECT CONCAT('wp_6_postmeta ', post_id) FROM wp_6_postmeta WHERE meta_value LIKE '%labdoo.org/global%' OR meta_value LIKE '%uploads/sites/9/%'
  UNION ALL SELECT CONCAT('wp_posts ', ID) FROM wp_posts WHERE post_status='publish' AND (post_content LIKE '%labdoo.org/global%' OR post_content LIKE '%uploads/sites/9/%')
  UNION ALL SELECT CONCAT('wp_6_posts ', ID) FROM wp_6_posts WHERE post_status='publish' AND (post_content LIKE '%labdoo.org/global%' OR post_content LIKE '%uploads/sites/9/%')
  UNION ALL SELECT CONCAT('wp_options ', option_name) FROM wp_options WHERE option_name NOT LIKE '%transient%' AND (option_value LIKE '%labdoo.org/global%' OR option_value LIKE '%uploads/sites/9/%')
  UNION ALL SELECT CONCAT('wp_6_options ', option_name) FROM wp_6_options WHERE option_name NOT LIKE '%transient%' AND (option_value LIKE '%labdoo.org/global%' OR option_value LIKE '%uploads/sites/9/%')")
[ -z "$links" ] || die "todavía hay enlaces a /global/ o a uploads/sites/9 (corregirlos antes):
$links"
grep -q '^# END Drupal-legacy' "$H" || die "no encuentro «# END Drupal-legacy» en $H para insertar las redirecciones"
grep -q 'BEGIN Global retirado' "$REPO/webroot/.htaccess" || die "el repositorio no tiene el bloque «Global retirado»"
[ -f "$M" ] || die "falta $M (la elección «Global» depende de él)"

for id in $GLOBAL_MENU_ITEMS; do
  [ "$(q "SELECT post_title FROM wp_posts WHERE ID=$id AND post_type='nav_menu_item'")" = Global ] \
    || die "el elemento de menú $id no es «Global»"
done

# 2. Copia de seguridad
mkdir -p "$B"; chmod 700 "$(dirname "$B")" "$B"
tables=$(q "SHOW TABLES LIKE 'wp\\_9\\_%'")
[ -n "$tables" ] || die "no hay tablas wp_9_*"
# mysqldump con las credenciales de wp-config.php (en producción root no entra en MySQL sin
# contraseña, y «wp db export» estropea las opciones --no-*). Fichero temporal, solo root.
dbcnf="$B/.my.cnf"; trap 'rm -f "$dbcnf"' EXIT
esc() { sed 's/\\/\\\\/g; s/"/\\"/g'; }
( umask 077; printf '[client]\nuser="%s"\npassword="%s"\nhost="%s"\n' \
    "$(wp config get DB_USER | esc)" "$(wp config get DB_PASSWORD | esc)" "$(wp config get DB_HOST | esc)" > "$dbcnf" )
db=$(wp config get DB_NAME)
dump() { mysqldump --defaults-extra-file="$dbcnf" --single-transaction --no-tablespaces --default-character-set=utf8mb4 "$db" "$@"; }
{
  dump $tables
  dump --no-create-info --replace wp_blogs wp_blogmeta --where="blog_id=9"
  dump --no-create-info --replace wp_usermeta --where="meta_key LIKE 'wp\\_9\\_%'"
} | gzip > "$B/global-sitio9.sql.gz"
rm -f "$dbcnf"
zgrep -q '^CREATE TABLE `wp_9_posts`' "$B/global-sitio9.sql.gz" || die "la copia SQL del sitio 9 no ha salido bien"
tar -czf "$B/uploads-sites-9.tar.gz" -C "$W/wp-content/uploads/sites" 9
cp -p "$F" "$B/functions.php.antes-retirar-global"
cp -p "$M" "$B/labdoo-region-redirect.php.antes-retirar-global"
cp -p "$H" "$B/htaccess.antes-retirar-global"
cp -p "$C" "$B/wp-cache-config.php.antes-retirar-global"
[ -f "$T" ] && cp -p "$T" "$B/labdoo_health_tests.py.antes-retirar-global"
echo "OK  copia en $B"

# 3. Corrección de los problemas reportados por @rafael-minuesa: mu-plugin (parámetros en la
#    raíz) y enlaces «Global» del menú. cp sobre el fichero existente conserva propietario y modo.
cp "$REPO/mu-plugins/labdoo-region-redirect.php" "$M"
php -l "$M" >/dev/null || { cp -p "$B/labdoo-region-redirect.php.antes-retirar-global" "$M"; die "mu-plugin con errores; restaurado"; }
for id in $GLOBAL_MENU_ITEMS; do
  wp --url=https://www.labdoo.org/ post meta update "$id" _menu_item_url "$GLOBAL_URL" >/dev/null
done
echo "OK  mu-plugin $(grep -m1 -o 'Version: .*' "$M") y enlaces «Global» → $GLOBAL_URL"

# 4. functions.php: logo del chat desde los medios del sitio 1 (mismo fichero) y sin el sitio 9
sed -i \
  -e 's#https://www\.labdoo\.org/global/wp-content/uploads/sites/9/2021/02/logo\.jpg#https://www.labdoo.org/wp-content/uploads/2021/02/logo.jpg#' \
  -e "/^[[:space:]]*9 => \[ 'src' => /d" \
  -e 's@^# Chat widget for /global/ (blog_id=1,9)@# Chat widget for the main site (blog_id=1)@' \
  "$F"
if ! php -l "$F" >/dev/null || grep -q 'sites/9' "$F"; then
  cp -p "$B/functions.php.antes-retirar-global" "$F"; die "functions.php no ha quedado bien; restaurado"
fi
echo "OK  functions.php"

# 5. .htaccess: redirecciones de /global/ justo después del bloque Drupal-legacy
if ! grep -q 'BEGIN Global retirado' "$H"; then
  sed -n '/^# BEGIN Global retirado/,/^# END Global retirado/p' "$REPO/webroot/.htaccess" > "$B/bloque-global.txt"
  sed -i "/^# END Drupal-legacy/r $B/bloque-global.txt" "$H"
fi
code=$(curl -sk --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' -o /dev/null -w '%{http_code} %{redirect_url}' https://www.labdoo.org/global/en/) || true
if [ "$code" != "301 https://www.labdoo.org/en/" ]; then
  cp -p "$B/htaccess.antes-retirar-global" "$H"; die ".htaccess: /global/en/ da «$code»; restaurado"
fi
echo "OK  .htaccess"

# 6. Borrar el sitio 9
wp site delete 9 --yes
rmdir "$W/wp-content/uploads/sites/9" 2>/dev/null || true   # WordPress deja la carpeta vacía
echo "OK  sitio 9 borrado"

# 7. Restos de /global/ en la configuración
sed -i "s#^\$wp_cache_home_path = '/global/';#\$wp_cache_home_path = '/';#" "$C"
[ -f "$T" ] && sed -i 's#"global-en": "https://www\.labdoo\.org/global/en/",#"en":        "https://www.labdoo.org/en/",#' "$T"
echo "OK  wp-cache-config.php y test de salud"

# 8. Recargar y comprobar
systemctl reload php8.3-fpm
sleep 2
fail=0
for check in "/global/|301 https://www.labdoo.org/?region=global" "/global/en/|301 https://www.labdoo.org/en/" \
             "/en/|200 " "/deu/de/|200 " "/wp-content/uploads/2021/02/logo.jpg|200 "; do
  u=${check%%|*}; want=${check#*|}
  got=$(curl -sk --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' -o /dev/null -w '%{http_code} %{redirect_url}' "https://www.labdoo.org$u") || true
  if [ "$got" = "$want" ]; then echo "OK  $u → $got"; else echo "MAL $u → $got (esperado $want)"; fail=1; fi
done
got=$(curl -sk --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' -b labdoo_region=deu -o /dev/null -w '%{http_code}' 'https://www.labdoo.org/?s=education') || true
if [ "$got" = 200 ]; then echo "OK  /?s=education con labdoo_region=deu → 200"; else echo "MAL /?s=education con labdoo_region=deu → $got (esperado 200)"; fail=1; fi
[ $fail = 0 ] && echo "Sitio /global/ retirado." || die "alguna comprobación ha fallado"
