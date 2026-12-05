#!/bin/bash
# Prepara www.labdoo.org para la nube naranja de Cloudflare. Se lanza una vez, como root, desde
# una copia de este repositorio en el servidor, ANTES de cambiar a naranja en Cloudflare:
#   sudo bash scripts/preparar-cloudflare.sh
# Pide el Zone ID de labdoo.org y un token de la API (ver server/fail2ban/jail.d/cloudflare.local.sample);
# también se pueden pasar en CF_ZONE_ID y CF_API_TOKEN.
#
# Mientras siga en gris no cambia nada para los visitantes: mod_remoteip solo hace caso a
# CF-Connecting-IP si la conexión viene de Cloudflare.
#
# Qué hace, parando al primer error:
#   1. Comprueba el token y la zona contra la API de Cloudflare, y avisa si los rangos de IP de
#      Cloudflare han cambiado respecto a los del repositorio.
#   2. Copia de seguridad en /root/backups-AAAAMMDD/cloudflare-HHMMSS/.
#   3. Apache: mod_remoteip + server/apache/remoteip-cloudflare.conf (IP real en logs y PHP).
#   4. fail2ban: rangos de Cloudflare en ignoreip y baneo también en Cloudflare para los jails web.
#   5. mu-plugin labdoo-region-redirect.php (país por CF-IPCountry) y test de certificado de origen.
#   6. Recarga php8.3-fpm y comprueba.
# Al final enumera lo que hay que tocar en el panel de Cloudflare.
#
# Para deshacerlo: a2disconf remoteip-cloudflare && a2dismod remoteip && systemctl reload apache2;
# borrar /etc/fail2ban/jail.d/cloudflare.local, restaurar jail.local de la copia y
# fail2ban-client reload; restaurar el mu-plugin y el test de la copia.
set -euo pipefail

W=/var/www/www.labdoo.org
REPO="$(cd "$(dirname "$0")/.." && pwd)"
B=/root/backups-$(date +%Y%m%d)/cloudflare-$(date +%H%M%S)
CONF=remoteip-cloudflare.conf
J=/etc/fail2ban/jail.local
JCF=/etc/fail2ban/jail.d/cloudflare.local
M=$W/wp-content/mu-plugins/labdoo-region-redirect.php
T=/opt/labdoo-tests/labdoo_health_tests.py
API=${CF_API_URL:-https://api.cloudflare.com/client/v4}   # CF_API_URL: solo para pruebas

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK  $*"; }
[ "$(id -u)" = 0 ] || die "lanzar con sudo"
for f in "server/apache/$CONF" server/fail2ban/jail.d/cloudflare.local.sample mu-plugins/labdoo-region-redirect.php; do
  [ -f "$REPO/$f" ] || die "falta $REPO/$f"
done

# 1. Token, zona y rangos
[ -n "${CF_ZONE_ID:-}" ] || read -rp "Zone ID de labdoo.org: " CF_ZONE_ID
[ -n "${CF_API_TOKEN:-}" ] || { read -rsp "Token de la API de Cloudflare: " CF_API_TOKEN; echo; }
[[ "$CF_ZONE_ID" =~ ^[0-9a-f]{32}$ ]] || die "el Zone ID debe tener 32 caracteres hexadecimales"
[[ "$CF_API_TOKEN" =~ ^[A-Za-z0-9_-]{20,}$ ]] || die "el token no tiene el formato esperado"
# Cloudflare devuelve unas respuestas compactas y otras con espacios ("success": true): los grep admiten las dos.
cf() { curl -s --max-time 20 -H "Authorization: Bearer $CF_API_TOKEN" "$API/$1"; }
cf user/tokens/verify | grep -qE '"status": *"active"' || die "Cloudflare no acepta el token"
cf "zones/$CF_ZONE_ID" | grep -qE '"name": *"labdoo\.org"' || die "el token no ve la zona $CF_ZONE_ID o no es labdoo.org"
cf "zones/$CF_ZONE_ID/firewall/access_rules/rules?per_page=1" | grep -qE '"success": *true' \
  || die "el token no puede leer las reglas IP Access (permiso Zone · Firewall Services · Edit)"
ok "token y zona labdoo.org"

live=$(curl -s --max-time 20 "$API/ips" | grep -oE '[0-9a-f.:]+/[0-9]+' | sort)
mine=$(grep -oE '^\s*RemoteIPTrustedProxy .*' "$REPO/server/apache/$CONF" | grep -oE '[0-9a-f.:]+/[0-9]+' | sort)
if [ -z "$live" ]; then echo "AVISO: no se pudo descargar la lista de IP de Cloudflare para compararla"
elif [ "$live" != "$mine" ]; then
  echo "AVISO: los rangos de Cloudflare han cambiado. Actualiza $CONF y el ignoreip de jail.local:"
  diff <(echo "$mine") <(echo "$live") || true
else ok "rangos de IP de Cloudflare al día"; fi

# 2. Copia de seguridad
mkdir -p "$B"; chmod 700 "$(dirname "$B")" "$B"
cp -p "$J" "$B/jail.local"
[ -f "$JCF" ] && cp -p "$JCF" "$B/cloudflare.local"
cp -p "$M" "$B/labdoo-region-redirect.php"
[ -f "$T" ] && cp -p "$T" "$B/labdoo_health_tests.py"
ok "copia en $B"

# 3. Apache
cp "$REPO/server/apache/$CONF" "/etc/apache2/conf-available/$CONF"
a2enmod -q remoteip >/dev/null
a2enconf -q "${CONF%.conf}" >/dev/null
if ! apachectl configtest 2>/dev/null; then
  a2disconf -q "${CONF%.conf}" >/dev/null; a2dismod -q remoteip >/dev/null
  die "apachectl configtest falla con mod_remoteip; desactivado otra vez"
fi
systemctl reload apache2
sleep 2
mark="labdoo-cf-check-$$"
curl -sk -o /dev/null --resolve www.labdoo.org:443:127.0.0.1 -A "$mark" -H "CF-Connecting-IP: 203.0.113.9" https://www.labdoo.org/en/
sleep 1
first=$(grep -F "$mark" /var/log/apache2/access.log | tail -1 | cut -d' ' -f1)
[ "$first" = 127.0.0.1 ] || die "access.log registra «$first» para una petición local con CF-Connecting-IP falso (esperado 127.0.0.1)"
ok "Apache: mod_remoteip activo y no se fía de CF-Connecting-IP fuera de Cloudflare"

# 4. fail2ban
ranges=$(grep -oE '[0-9a-f.:]+/[0-9]+' <<< "$mine" | tr '\n' ' ')
if ! grep -q '173\.245\.48\.0/20' "$J"; then
  grep -q '^ignoreip *=' "$J" || die "no encuentro la línea ignoreip en $J"
  sed -i "0,/^ignoreip *=.*/s||&\n           $ranges|" "$J"
fi
sed -e "s|CHANGE_ME_ZONE_ID|$CF_ZONE_ID|" -e "s|CHANGE_ME_API_TOKEN|$CF_API_TOKEN|" \
  "$REPO/server/fail2ban/jail.d/cloudflare.local.sample" > "$JCF"
chown root:root "$JCF"; chmod 640 "$JCF"
if ! fail2ban-client -t >/dev/null 2>&1; then
  cp -p "$B/jail.local" "$J"; rm -f "$JCF"; [ -f "$B/cloudflare.local" ] && cp -p "$B/cloudflare.local" "$JCF"
  die "la configuración de fail2ban no es válida; restaurada"
fi
# Un «reload» normal no añade acciones nuevas a un jail en marcha: hay que reiniciar esos jails.
# Los baneos vigentes se restauran de la base de datos de fail2ban (y se mandan a Cloudflare).
fail2ban-client reload >/dev/null
for jail in wp-login apache-too-many-requests; do fail2ban-client reload --restart "$jail" >/dev/null; done
sleep 3
for jail in wp-login apache-too-many-requests; do
  fail2ban-client get "$jail" actions | grep -q cloudflare-token || die "el jail $jail no tiene la acción cloudflare-token"
  fail2ban-client get "$jail" ignoreip | grep -q '173.245.48.0/20' || die "el jail $jail no ignora los rangos de Cloudflare"
done
ok "fail2ban: ignora a Cloudflare y banea también en Cloudflare (wp-login, apache-too-many-requests)"

# 5. mu-plugin y test de salud. cp sobre el fichero existente conserva propietario y modo.
cp "$REPO/mu-plugins/labdoo-region-redirect.php" "$M"
php -l "$M" >/dev/null || { cp -p "$B/labdoo-region-redirect.php" "$M"; die "mu-plugin con errores; restaurado"; }
ok "mu-plugin $(grep -m1 -o 'Version: .*' "$M")"
if [ -f "$T" ]; then
  # Sustituye solo test_tls_cert() y añade ORIGIN: la copia del servidor tiene su propia URL del chat.
  python3 - "$REPO/monitoring/labdoo-tests/labdoo_health_tests.py" "$T" <<'PY' || echo "AVISO: no se pudo actualizar el test de certificado en $T (hazlo a mano)"
import re, sys
src, dst = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
fn = re.compile(r"^def test_tls_cert\(\):\n.*?(?=^# -{10,})", re.S | re.M)
new_fn, origin = fn.search(src), re.search(r"^# El propio servidor.*?\nORIGIN = .*?\n", src, re.S | re.M)
if not (new_fn and origin and fn.search(dst) and re.search(r'^HOST = .*\n', dst, re.M)):
    sys.exit(1)
if "ORIGIN = " not in dst:
    dst = re.sub(r'^(HOST = .*\n)', lambda m: m.group(1) + origin.group(0), dst, count=1, flags=re.M)
dst = fn.sub(lambda m: new_fn.group(0), dst, count=1)
compile(dst, sys.argv[2], "exec")
open(sys.argv[2], "w", encoding="utf-8").write(dst)
PY
  grep -q 'ORIGIN = ' "$T" && ok "test de salud: también mira el certificado del servidor"
fi

# 6. Recargar y comprobar
systemctl reload php8.3-fpm
sleep 2
got=$(curl -sk -o /dev/null -w '%{http_code} %{redirect_url}' --resolve www.labdoo.org:443:127.0.0.1 \
      -A 'Mozilla/5.0' -H 'CF-IPCountry: AT' https://www.labdoo.org/)
[ "$got" = "302 https://www.labdoo.org/deu/" ] || die "/ con CF-IPCountry: AT da «$got» (esperado 302 a /deu/)"
ok "redirección por país con CF-IPCountry"
got=$(curl -sk -o /dev/null -w '%{http_code}' --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' https://www.labdoo.org/en/)
[ "$got" = 200 ] || die "/en/ da $got"
ok "/en/ → 200"

cat <<'EOF'

Servidor listo. En el panel de Cloudflare (zona labdoo.org), en este orden:
  1. SSL/TLS → modo «Full (strict)». Antes de pasar a naranja: con «Flexible» la web entra en
     bucle de redirecciones.
  2. Security → Bots: «Bot Fight Mode» desactivado (bloquearía al propio servidor cuando lee
     https://www.labdoo.org/…/data.json para la barra «Global Progress»).
  3. Sin reglas de caché «Cache Everything» para el HTML, y Rocket Loader desactivado.
  4. DNS → www y labdoo.org en naranja (Proxied).
Después: curl -sI https://www.labdoo.org/en/ | grep -i cf-ray, y en access.log tienen que verse
IP de visitantes, no de Cloudflare.
EOF
