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
#   4. Comprueba que Apache sirve el certificado nuevo y que la web responde a través de Cloudflare;
#      si no, vuelve al vhost anterior.
#   5. Test de salud: raíces de Cloudflare Origin CA para validar el certificado del servidor.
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
B=/root/backups-$(date +%Y%m%d)/certificado-$(date +%H%M%S)

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK  $*"; }
[ "$(id -u)" = 0 ] || die "lanzar con sudo"
[ -f "$CERT_IN" ] && [ -f "$KEY_IN" ] && [ -f "$CA" ] && [ -f "$V" ] || die "falta algún fichero"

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
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 -A 'Mozilla/5.0' https://www.labdoo.org/en/) || true
case "$code" in
  200) ok "a través de Cloudflare /en/ → 200" ;;
  5*|000) restore; die "a través de Cloudflare /en/ da «$code» (526 = Cloudflare rechaza el certificado); vhost restaurado" ;;
  *) echo "AVISO: a través de Cloudflare /en/ da «$code» (¿desafío de Cloudflare a esta IP?); no es un fallo del certificado, compruébalo desde fuera" ;;
esac

# 5. Test de salud: raíces de Cloudflare Origin CA y validación con ellas
if [ -f "$T" ]; then
  install -m 644 -o "$(stat -c %U "$T")" -g "$(stat -c %G "$T")" "$CA" "$(dirname "$T")/cloudflare-origin-ca.pem"
  python3 - "$REPO/monitoring/labdoo-tests/labdoo_health_tests.py" "$T" <<'PY' || echo "AVISO: no se pudo actualizar el test de certificado en $T (hazlo a mano)"
import re, sys
src, dst = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
fn = re.compile(r"^def test_tls_cert\(\):\n.*?(?=^# -{10,})", re.S | re.M)
new_fn = fn.search(src)
# Bloque de configuración del repo: desde «# El propio servidor» hasta el final de ORIGIN_CAFILE.
conf = re.search(r"^# El propio servidor.*?^ORIGIN_CAFILE = .*?\)\)\n", src, re.S | re.M)
if not (new_fn and conf and fn.search(dst) and re.search(r"^HOST = .*\n", dst, re.M)):
    sys.exit(1)
if "ORIGIN_CAFILE = " not in dst:
    # Quita el bloque ORIGIN antiguo si lo hay y pone el del repo detrás de HOST.
    dst = re.sub(r"^# El propio servidor.*?^ORIGIN = .*?\n", "", dst, count=1, flags=re.S | re.M)
    dst = re.sub(r"^(HOST = .*\n)", lambda m: m.group(1) + conf.group(0), dst, count=1, flags=re.M)
dst = fn.sub(lambda m: new_fn.group(0), dst, count=1)
compile(dst, sys.argv[2], "exec")
open(sys.argv[2], "w", encoding="utf-8").write(dst)
PY
  (cd "$(dirname "$T")" && sudo -u "$(stat -c %U "$T")" python3 "$T" --only tls_cert 2>&1 | grep tls_cert) || true
fi
echo "Certificado de origen de Cloudflare instalado."
