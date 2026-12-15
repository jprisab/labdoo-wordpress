# Arquitectura de www.labdoo.org

## Stack

| Pieza | Producción (17-11-2026) | Configuración en este repo |
|---|---|---|
| Sistema | Ubuntu 24.04 LTS en AWS EC2 (1 vCPU, 1 GB RAM + 2 GB swap) | — |
| Web | Apache 2.4 (MPM event, HTTP/2) | `server/apache/` |
| PHP | 8.3 con php-fpm; OPcache con `validate_timestamps=0` | `server/php/` |
| Base de datos | MySQL 8.0 local, base `lbdwpdb`, prefijo `wp_` | `db/` |
| CMS | WordPress 7.1 multisite por subdirectorios | `config/wp-config.sample.php` |
| TLS y CDN | Cloudflare con proxy (nube naranja) y SSL «Full (strict)» desde 2026-12; en Apache, certificado de origen de Cloudflare (ver «Cloudflare») | `server/apache/remoteip-cloudflare.conf` |
| Seguridad | fail2ban, bloqueos en vhost y `.htaccess`, mu-plugin `labdoo-security` | `server/fail2ban/`, `webroot/.htaccess`, `mu-plugins/` |

Con `validate_timestamps=0`, **después de editar cualquier PHP hay que hacer
`sudo systemctl reload php8.3-fpm`** o el cambio no se ve. Tras las actualizaciones de WordPress
lo hace solo un cron (ver «Actualizaciones automáticas»).

### Actualizaciones automáticas

Desde 2026-12 WordPress se actualiza solo: el core, también las versiones mayores
(`WP_AUTO_UPDATE_CORE` a `true` en `wp-config.php`), los plugins y las traducciones
(`mu-plugins/labdoo-auto-updates.php`). Los temas no: RT-Theme 17 es de pago y lleva parches
propios. Las lanza el cron de WordPress (comprobación cada 12 h) y llega un correo al
administrador.

Entre julio y diciembre de 2026 el core estuvo en `false`: el auto-update del 10 y el 18 de
julio dejó PHP-FPM en un bucle de SIGSEGV durante horas. Con `validate_timestamps=0`, WordPress
solo invalida en OPcache `version.php` y `update-core.php`, y el resto del core nuevo convive con
el viejo hasta recargar PHP-FPM. Por eso el mu-plugin, al terminar cualquier actualización (las
automáticas o a mano, desde wp-admin o WP-CLI), deja `wp-content/.labdoo-reload-php`, y
`server/cron/labdoo-php-reload` (root, cada minuto) recarga `php8.3-fpm` cuando ese fichero lleva
un minuto sin cambiar; queda en `journalctl -t labdoo-php-reload`. Si aun así los workers caen,
`emergency_restart_threshold = 5` en `/etc/php/8.3/fpm/php-fpm.conf` reinicia PHP-FPM en un
minuto.

Instalado con `scripts/activar-auto-updates.sh`. Para volver a actualizar a mano: `false` en
`wp-config.php` y borrar el mu-plugin.

## Los sitios

| ID | URL | Idiomas (Polylang) | Para qué |
|---|---|---|---|
| 1 | `/` | en, de, es, ca, fr, it | Sitio internacional. `/` → `/en/` |
| 6 | `/deu/` | de, en | Labdoo.org e.V. (Alemania): Impressum, donantes, socios, premios, FAQ |

Cada sitio tiene sus tablas (`wp_`, `wp_6_`) y sus medios (`uploads/`, `uploads/sites/6/`).
Los dos usan RT-Theme 17 y la estructura de enlaces `/blog/%year%/%monthnum%/%day%/%postname%/`,
aunque casi todo son páginas.

Hubo un sitio 9, `/global/`: una copia del sitio 1 clonada en 2021 que solo servía para salir de
la redirección a `/deu/`. Con `labdoo-region-redirect.php` dejó de hacer falta y se borró en
2026-12 (`scripts/retirar-global.sh`). `webroot/.htaccess` manda `/global/` a
`/?region=global` y el resto de `/global/…` a la misma ruta sin `/global` (los dos sitios
tenían las mismas páginas; las dos de catalán con otro slug van aparte).

### Páginas

Por idioma se repite: **Home, Proyectos, Sobre nosotros, Colaborar, Eventos**. Las páginas de
cada idioma son páginas distintas enlazadas como traducciones por Polylang.

- **Home**: presentación, vídeo de YouTube, carrusel MetaSlider, columna «Latest activities»
  (de `tags_data.json`).
- **Proyectos**: galería de escuelas, cada una enlazada a su ficha en la plataforma.
- **Colaborar**: formas de participar, con enlaces a los formularios de la plataforma.
- **Eventos**: calendario de Google (Simple Calendar).
- Además: términos y protección de datos, Creative Commons (sitio 1); en `/deu/`,
  Labdoo.org e.V., Projektpartner, Spender, Auszeichnungen, Impressum, FAQ, Labdoo in
  Deutschland, cada una en alemán e inglés.

Casi todo está hecho con el editor de bloques; solo la Home inglesa de `/deu/` usa Elementor.
Hay un menú principal por idioma asignado por Polylang a `rt-theme-main-navigation`.

## Idiomas y redirecciones

1. **Polylang** decide el idioma por la URL, con detección del navegador.
2. **`mu-plugins/labdoo-region-redirect.php`** (desde 2026-11, sustituye a Country Redirect):
   solo en la raíz `https://www.labdoo.org/`, los visitantes con IP de Alemania o Austria van a
   `/deu/`. Las páginas interiores nunca redirigen, y la raíz con parámetros tampoco
   (`/?s=…`, `/?feed=…`, `/?rest_route=…`, `/?p=…`), salvo `region` y los de campaña
   (`utm_*`, `gclid`, `fbclid`…). El menú «Location» guarda la elección en la
   cookie `labdoo_region` con los enlaces `/?region=deu` y `/?region=global`, y a partir de
   ahí la raíz respeta esa elección. El país sale de la cabecera `CF-IPCountry` de Cloudflare y,
   si no viene, de la base Sypex Geo del plugin Country Redirect, que queda instalado pero
   desactivado: no borrarlo.

   Los enlaces del menú «Location» son enlaces personalizados de los menús de cada idioma, en el
   sitio 1 y en `/deu/`: «Global» → `https://www.labdoo.org/?region=global` y
   «Germany/Deutschland/Alemania/Alemanya» → `https://www.labdoo.org/?region=deu`. Ninguno debe
   quedar en `#`: si «Global» no lleva `?region=global`, quien eligió Alemania vuelve a `/deu/`
   en su siguiente visita a `/`. En el sitio 1, los «Global» son los elementos 398 (en),
   1689 (de), 404 (es), 1792 (ca), 2079 (fr) y 2193 (it):

   ```bash
   for id in 398 1689 404 1792 2079 2193; do
     wp --url=https://www.labdoo.org/ post meta update $id _menu_item_url 'https://www.labdoo.org/?region=global'
   done
   ```
3. **`.htaccess`**: redirecciones a la plataforma (ver `integracion-drupal.md`), las del antiguo
   `/global/` (ver «Los sitios»), la del antiguo `/sitemap.xml` a `/sitemap_index.xml`, cabeceras `Expires`, reglas estándar de multisite y bloqueo
   de bots por User-Agent.

## Plugins

Ver `plugins/versions.txt` e `install-plugins.sh`. Los importantes:

- **Polylang**: idiomas.
- **JSON Content Importer**: pinta los JSON de Drupal (integración).
- **WP Super Cache**: caché de página completa en modo PHP, caducidad 300 s, más un cron
  (`server/cron/labdoo-supercache-expire`) que borra cada minuto lo que tenga más de 5 min.
- **Autoptimize**, **MetaSlider**, **Max Mega Menu**, **Simple Calendar**, **Rank Math SEO**.
- **Country Redirect**: instalado pero desactivado; solo se usa su base de datos de países (ver
  arriba).
- En `/deu/`: **Elementor** y complementos, **Permalink Manager**.

## Código propio fuera del tema

- `mu-plugins/labdoo-security.php`: oculta `/wp-json/wp/v2/users` a visitantes anónimos.
- `mu-plugins/labdoo-chatbot-mobile.php`: CSS para la ventana del chatbot de AI Engine en
  móvil (AI Engine está ahora inactivo).
- `mu-plugins/labdoo-seo-fixes.php`: corrige la URL canónica de las portadas de idioma, que
  Rank Math 1.0.282 rompe en su integración con Polylang (`/es/` declaraba `/es/es/`).
- `mu-plugins/labdoo-region-redirect.php`: redirección de Alemania y Austria a `/deu/` (ver
  «Idiomas y redirecciones»).
- `mu-plugins/labdoo-local-json.php`: JSON Content Importer lee `data.json` y `tags_data.json` del
  disco en vez de pedírselos al propio servidor por HTTPS (ver `integracion-drupal.md`).
- `mu-plugins/labdoo-auto-updates.php`: plugins y traducciones se actualizan solos y, tras cada
  actualización, pide recargar PHP-FPM (ver «Actualizaciones automáticas»).
- `webroot/hub-lookup.php`: buscador de hubs por ciudad para el chatbot.

## Chatbot

El widget (en `functions.php` del tema) abre un iframe a `/labdoo-agent/<id>/chat`. Apache
reenvía esa ruta a un n8n externo (`N8N_HOST.example` en `server/apache/www.labdoo.org.conf`;
el host real no está en el repositorio) y reescribe las URLs del HTML con `mod_substitute`.
Hay dos chats: uno internacional (`labdoo-chat`) y otro alemán (`N8N_WEBHOOK_ID_DEU`). Si n8n no
responde, solo falla el chat. Las conversaciones se guardan en n8n, no en WordPress.

## Cloudflare

`www.labdoo.org` y `labdoo.org` pasan por el proxy de Cloudflare (nube naranja). Lo que eso
cambia en el servidor lo instala `scripts/preparar-cloudflare.sh`, antes de pasar a naranja:

- **IP del visitante.** Las conexiones llegan desde Cloudflare. `server/apache/remoteip-cloudflare.conf`
  (mod_remoteip) toma la IP real de `CF-Connecting-IP`, solo si la conexión viene de un rango de
  Cloudflare, y `access.log` la registra con `%a`. Sin esto, fail2ban, los `Require not ip` del
  vhost y la redirección por región verían IP de Cloudflare.
- **fail2ban.** Los rangos de Cloudflare están en el `ignoreip` de `jail.local`: banear uno
  cortaría a todos los que entran por él. Banear en nftables ya no corta lo que llega por
  Cloudflare, así que `wp-login` y `apache-too-many-requests` banean además como regla «IP
  Access» de la zona (`jail.d/cloudflare.local.sample`; el token de la API no está en el repo).
- **País.** La redirección a `/deu/` usa `CF-IPCountry`, que también cubre a los visitantes con
  IPv6 (Cloudflare acepta IPv6; Sypex Geo solo IPv4).
- **Certificado.** El público lo pone Cloudflare. El del servidor es un certificado de origen
  de Cloudflare (Origin CA, `labdoo.org` y `*.labdoo.org`, 15 años) en
  `/etc/ssl/certs/labdoo-cloudflare-origin.pem` y `/etc/ssl/private/labdoo-cloudflare-origin.key`,
  instalado con `scripts/certificado-cloudflare.sh`. Solo lo acepta Cloudflare: si algún día se
  pasa a gris, hay que volver a un certificado público (el de GoDaddy sigue en el servidor hasta
  que caduque el 2027-04-16, o uno de Let's Encrypt). El test de salud lo valida en `127.0.0.1`
  con las raíces de `monitoring/labdoo-tests/cloudflare-origin-ca.pem`, que caducan en 2029.
  En el servidor, `/etc/hosts` lleva `www.labdoo.org` a `127.0.0.1`, así que lo que el servidor
  se pide a sí mismo por HTTPS llega a Apache con ese certificado: `data.json` ya no se pide
  (`labdoo-local-json` lo lee del disco), las llamadas internas de WordPress (cron) no validan
  el certificado y los tests de salud añaden las raíces de Cloudflare. Algo nuevo que llame a
  `https://www.labdoo.org` desde el servidor validando el certificado tendrá que hacer lo mismo.

En el panel de Cloudflare: SSL/TLS en «Full (strict)» (con «Flexible» la web entra en bucle de
redirecciones); Bot Fight Mode desactivado, porque bloquearía al propio servidor cuando lee
`https://www.labdoo.org/…/data.json` para la barra de cifras; nada de «Cache Everything» para el
HTML, porque la raíz redirige según cookie y país; Rocket Loader desactivado.

Los rangos de Cloudflare cambian muy poco. Si cambian, hay que actualizar
`remoteip-cloudflare.conf` y el `ignoreip` de `jail.local`; el script avisa.

SSH no pasa por el proxy: el `scp` de Drupal (`integracion-drupal.md`) y el acceso de
administración necesitan un nombre en gris o la IP (pendiente).

## Monitorización

`monitoring/labdoo-tests/` corre en el servidor desde el crontab de `ubuntu` (ver
`server/cron/crontab-ubuntu.txt`): tiempos de respuesta, certificado, chatbot y «Latest
activities». Avisa por correo con msmtp; la contraseña va en `/opt/labdoo-tests/.gmail_app_pw`,
que no está en el repositorio.
