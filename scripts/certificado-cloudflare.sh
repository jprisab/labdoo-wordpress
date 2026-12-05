#!/bin/bash
# Instala (o renueva) en Apache el certificado de origen de Cloudflare de labdoo.org.
# Se lanza como root desde una copia de este repositorio en el servidor:
#   sudo bash scripts/certificado-cloudflare.sh /ruta/cloudflare-origin.pem /ruta/cloudflare-origin.key
# El certificado se crea en Cloudflare: SSL/TLS → Origin Server → Create Certificate
# (labdoo.org y *.labdoo.org). Solo vale con la nube naranja y SSL «Full (strict)».
#
# Qué hace, parando al primer error:
#   1. Comprueba el certificado: lo firma Cloudflare Origin CA, cubre labdoo.org y *.labdoo.org,
#      está en vigor y la clave es la suya.
#   2. Copia de seguridad del vhost y del test de salud en /root/backups-AAAAMMDD/certificado-HHMMSS/.
#   3. Instala certificado y clave y cambia las rutas en el vhost activo; configtest y reload.
#   4. Comprueba que Apache sirve el certificado nuevo, que la web responde validándolo con las
#      raíces de Cloudflare y que data.json se sigue leyendo del disco; si no, vuelve atrás.
#   5. Test de salud: la versión del repo (con la URL del chat del servidor) y las raíces de Cloudflare.
# Que Cloudflare lo acepta hay que comprobarlo desde fuera (desde el servidor, /etc/hosts lleva
# www.labdoo.org a 127.0.0.1): curl -sI https://www.labdoo.org/en/ → 200; 526 = lo rechaza.
# El certificado anterior (GoDaddy) no se borra: sigue en /etc/ssl por si hay que volver a gris.
set -euo pipefail

CERT_IN="${1:?ruta del certificado (PEM)}"
KEY_IN="${2:?ruta de la clave privada (PEM)}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
CA="$REPO/monitoring/labdoo-tests/cloudflare-origin-ca.pem"
V=/etc/apache2/sites-enabled/www.labdoo.org.conf
CERT=/etc/ssl/certs/labdoo-cloudflare-origin.pem
KEY=/etc/ssl/private/labdoo-cloudflare-origin.key
T=/opt/labdoo-tests/labdoo_health_tests.py
W=/var/www/www.labdoo.org
B=/root/backups-$(date +%Y%m%d)/certificado-$(date +%H%M%S)

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK  $*"; }
[ "$(id -u)" = 0 ] || die "lanzar con sudo"
[ -f "$CERT_IN" ] && [ -f "$KEY_IN" ] && [ -f "$CA" ] && [ -f "$V" ] || die "falta algún fichero"
# Las llamadas del servidor a https://www.labdoo.org validan el certificado con CA públicas; la
# cabecera las hacía para data.json, y labdoo-local-json las sustituye por lecturas del disco.
[ -f "$W/wp-content/mu-plugins/labdoo-local-json.php" ] || die "falta el mu-plugin labdoo-local-json (sin él la cabecera se quedaría sin cifras)"

# 1. Comprobaciones
openssl x509 -in "$CERT_IN" -noout 2>/dev/null || die "$CERT_IN no es un certificado PEM"
openssl verify -CAfile "$CA" "$CERT_IN" >/dev/null 2>&1 || die "el certificado no lo firma Cloudflare Origin CA"
san=$(openssl x509 -in "$CERT_IN" -noout -ext subjectAltName 2>/dev/null)
grep -q 'DNS:labdoo.org' <<< "$san" && grep -q 'DNS:\*\.labdoo\.org' <<< "$san" \
  || die "el certificado no cubre labdoo.org y *.labdoo.org: $san"
openssl x509 -in "$CERT_IN" -noout -checkend 2592000 >/dev/null || die "el certificado caduca en menos de 30 días"
[ "$(openssl x509 -in "$CERT_IN" -noout -pubkey | sha256sum)" = "$(openssl pkey -in "$KEY_IN" -pubout 2>/dev/null | sha256sum)" ] \
  || die "la clave privada no corresponde al certificado"
[ "$(grep -cE '^\s*SSLCertificateFile\s' "$V")" = 1 ] && [ "$(grep -cE '^\s*SSLCertificateKeyFile\s' "$V")" = 1 ] \
  || die "el vhost no tiene exactamente un SSLCertificateFile y un SSLCertificateKeyFile"
ok "certificado de Cloudflare Origin CA para labdoo.org y *.labdoo.org, hasta $(openssl x509 -in "$CERT_IN" -noout -enddate | cut -d= -f2)"

# 2. Copia de seguridad
mkdir -p "$B"; chmod 700 "$(dirname "$B")" "$B"
cp -p "$V" "$B/www.labdoo.org.conf"
[ -f "$T" ] && cp -p "$T" "$B/labdoo_health_tests.py"
ok "copia en $B"

# 3. Instalar y cambiar el vhost
install -m 644 -o root -g root "$CERT_IN" "$CERT"
install -m 600 -o root -g root "$KEY_IN" "$KEY"
sed -i -E \
  -e "s|^(\s*)SSLCertificateFile\s.*|\1SSLCertificateFile $CERT|" \
  -e "s|^(\s*)SSLCertificateKeyFile\s.*|\1SSLCertificateKeyFile $KEY|" \
  -e 's|^(\s*)(SSLCertificateChainFile\s.*)|\1# \2   # sin cadena con el certificado de origen de Cloudflare|' \
  "$V"
restore() { cp -p "$B/www.labdoo.org.conf" "$V"; apachectl configtest >/dev/null 2>&1 && systemctl reload apache2; }
apachectl configtest 2>/dev/null || { restore; die "apachectl configtest falla; vhost restaurado"; }
systemctl reload apache2
sleep 2
ok "vhost con el certificado nuevo"

# 4. Comprobar
served=$(openssl s_client -connect 127.0.0.1:443 -servername www.labdoo.org </dev/null 2>/dev/null \
         | openssl x509 -noout -fingerprint -sha256 2>/dev/null) || true
[ "$served" = "$(openssl x509 -in "$CERT" -noout -fingerprint -sha256)" ] \
  || { restore; die "Apache no sirve el certificado nuevo; vhost restaurado"; }
ok "Apache sirve el certificado de origen de Cloudflare"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 --cacert "$CA" --resolve www.labdoo.org:443:127.0.0.1 \
       -A 'Mozilla/5.0' https://www.labdoo.org/en/) || true
[ "$code" = 200 ] || { restore; die "/en/ validando con las raíces de Cloudflare da «$code»; vhost restaurado"; }
ok "/en/ → 200 validando el certificado con las raíces de Cloudflare Origin CA"
local_json=$(sudo -u www-data wp --path="$W" eval '$r = wp_remote_get("https://www.labdoo.org/wp-content/themes/rttheme17/data.json"); echo wp_remote_retrieve_response_code($r), "/", wp_remote_retrieve_header($r, "x-labdoo-local-json");' 2>/dev/null) || true
[ "$local_json" = "200/1" ] || { restore; die "data.json no se lee del disco («$local_json»); vhost restaurado"; }
ok "data.json se lee del disco (labdoo-local-json)"

# 5. Test de salud: versión del repo conservando la URL del chat del servidor, y raíces de Cloudflare
if [ -f "$T" ]; then
  own="$(stat -c %U "$T"):$(stat -c %G "$T")"
  tmp=$(mktemp)
  python3 - "$REPO/monitoring/labdoo-tests/labdoo_health_tests.py" "$T" "$tmp" <<'PY' || { rm -f "$tmp"; die "no se pudo preparar el test de salud nuevo"; }
import re, sys
new, cur, out = sys.argv[1:4]
src, old = open(new, encoding="utf-8").read(), open(cur, encoding="utf-8").read()
m = re.search(r"^CHATBOT_URL = .*$", old, re.M)
if m:
    src = re.sub(r"^CHATBOT_URL = .*$", lambda _: m.group(0), src, count=1, flags=re.M)
compile(src, out, "exec")
open(out, "w", encoding="utf-8").write(src)
PY
  install -m 755 -o "${own%:*}" -g "${own#*:}" "$tmp" "$T"; rm -f "$tmp"
  install -m 644 -o "${own%:*}" -g "${own#*:}" "$CA" "$(dirname "$T")/cloudflare-origin-ca.pem"
  (cd "$(dirname "$T")" && sudo -u "${own%:*}" python3 -B "$T" --only tls_cert,response_time 2>&1 | grep -E "tls_cert|response_time") || true
fi
echo "Certificado de origen de Cloudflare instalado. Comprueba desde fuera: curl -sI https://www.labdoo.org/en/ (200; 526 = Cloudflare lo rechaza)."
echo "Para volver atrás: cp -p $B/www.labdoo.org.conf $V && systemctl reload apache2"
