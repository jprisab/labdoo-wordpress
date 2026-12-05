#!/bin/bash
# Sitemaps: robots.txt pasa a anunciar los índices que genera Rank Math y el /sitemap.xml estático
# de 2022 (43 URL, 7 redirecciones y un 404) deja de servirse: redirige con 301 a /sitemap_index.xml.
# Se lanza una sola vez, como root, en el servidor (no necesita una copia del repositorio):
#   sudo bash arreglar-sitemap.sh
#
# Qué hace, parando al primer error:
#   1. Copia de seguridad de .htaccess, robots.txt y sitemap.xml en /root/backups-AAAAMMDD/sitemap-HHMMSS/.
#   2. .htaccess: añade el bloque «Sitemap antiguo» de webroot/.htaccess tras «# END Global retirado».
#   3. robots.txt: quita las líneas Sitemap: (también las comentadas) y añade las de
#      /sitemap_index.xml y /deu/sitemap_index.xml, sin tocar el resto de reglas.
#   4. Saca sitemap.xml de la raíz web (queda en la copia).
#   5. Comprueba las URL contra el Apache local; si algo falla, restaura la copia.
#
# Para deshacerlo: copiar de vuelta .htaccess, robots.txt y sitemap.xml desde la copia
# (cp -p, conservan propietario y permisos).
set -euo pipefail

W=/var/www/www.labdoo.org
H=$W/.htaccess
R=$W/robots.txt
S=$W/sitemap.xml
B=/root/backups-$(date +%Y%m%d)/sitemap-$(date +%H%M%S)

die() { echo "ERROR: $*" >&2; exit 1; }
get() { curl -sk --resolve www.labdoo.org:443:127.0.0.1 -A 'Mozilla/5.0' "$@"; }

[ "$(id -u)" = 0 ] || die "lanzar con sudo"
[ -f "$H" ] && [ -f "$R" ] || die "no encuentro $H o $R"
grep -q '^# END Global retirado$' "$H" || die "no encuentro «# END Global retirado» en $H"
! grep -q 'BEGIN Sitemap antiguo' "$H" || die "el bloque «Sitemap antiguo» ya está en $H (¿ya se aplicó?)"

# 1. Copia de seguridad
mkdir -p "$B"; chmod 700 "$(dirname "$B")" "$B"
cp -p "$H" "$B/htaccess"
cp -p "$R" "$B/robots.txt"
[ -f "$S" ] && cp -p "$S" "$B/sitemap.xml"
echo "OK  copia en $B"

restaurar() {
  cp -p "$B/htaccess" "$H"
  cp -p "$B/robots.txt" "$R"
  [ -f "$B/sitemap.xml" ] && [ ! -f "$S" ] && cp -p "$B/sitemap.xml" "$S"
  echo "Restaurada la copia de $B" >&2
}

# 2. .htaccess
python3 - "$H" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
m = '# END Global retirado\n'
block = ('# BEGIN Sitemap antiguo (2026-12-05): /sitemap.xml era un fichero estático de 2022; los sitemaps los genera Rank Math.\n'
         '<IfModule mod_rewrite.c>\n'
         'RewriteRule ^sitemap\\.xml$ /sitemap_index.xml [R=301,L]\n'
         '</IfModule>\n'
         '# END Sitemap antiguo\n')
assert s.count(m) == 1
open(p + '.new', 'w').write(s.replace(m, m + block, 1))
PY
chown --reference="$H" "$H.new"; chmod --reference="$H" "$H.new"; mv "$H.new" "$H"
echo "OK  .htaccess"

# 3. robots.txt
python3 - "$R" <<'PY'
import re, sys
p = sys.argv[1]
lines = [l for l in open(p).read().splitlines() if not re.match(r'^\s*#?\s*sitemap\s*:', l, re.I)]
while lines and not lines[-1].strip():
    lines.pop()
lines += ['', 'Sitemap: https://www.labdoo.org/sitemap_index.xml', 'Sitemap: https://www.labdoo.org/deu/sitemap_index.xml']
open(p + '.new', 'w').write('\n'.join(lines) + '\n')
PY
chown --reference="$R" "$R.new"; chmod --reference="$R" "$R.new"; mv "$R.new" "$R"
echo "OK  robots.txt"

# 4. Sitemap estático fuera de la raíz web (la copia ya está en $B)
if [ -f "$S" ]; then rm -f "$S"; echo "OK  sitemap.xml retirado"; else echo "--  no había sitemap.xml"; fi

# 5. Comprobaciones
fail=0
for check in "/sitemap.xml|301 https://www.labdoo.org/sitemap_index.xml" "/sitemap_index.xml|200 " \
             "/deu/sitemap_index.xml|200 " "/robots.txt|200 " "/en/|200 " "/deu/de/|200 " \
             "/global/en/|301 https://www.labdoo.org/en/"; do
  u=${check%%|*}; want=${check#*|}
  got=$(get -o /dev/null -w '%{http_code} %{redirect_url}' "https://www.labdoo.org$u") || true
  if [ "$got" = "$want" ]; then echo "OK  $u → $got"; else echo "MAL $u → $got (esperado $want)"; fail=1; fi
done
n=$(get https://www.labdoo.org/robots.txt | grep -c '^Sitemap: https://www.labdoo.org/\(deu/\)\?sitemap_index.xml$') || true
if [ "$n" = 2 ]; then echo "OK  robots.txt anuncia los 2 índices"; else echo "MAL robots.txt anuncia $n índices (esperado 2)"; fail=1; fi

if [ $fail != 0 ]; then restaurar; die "alguna comprobación ha fallado"; fi
echo
echo "Hecho. robots.txt lo cachea Cloudflare (max-age=14400): para verlo ya, purgar"
echo "https://www.labdoo.org/robots.txt y https://www.labdoo.org/sitemap.xml en Caching → Purge Cache → Custom Purge."
