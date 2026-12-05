# Arquitectura de www.labdoo.org

## Stack

| Pieza | Producción (17-11-2026) | Configuración en este repo |
|---|---|---|
| Sistema | Ubuntu 24.04 LTS en AWS EC2 (1 vCPU, 1 GB RAM + 2 GB swap) | — |
| Web | Apache 2.4 (MPM event, HTTP/2) | `server/apache/` |
| PHP | 8.3 con php-fpm; OPcache con `validate_timestamps=0` | `server/php/` |
| Base de datos | MySQL 8.0 local, base `lbdwpdb`, prefijo `wp_` | `db/` |
| CMS | WordPress 7.1 multisite por subdirectorios | `config/wp-config.sample.php` |
| TLS | Certificado propio en Apache; DNS en Cloudflare sin proxy (nube gris) | — |
| Seguridad | fail2ban, bloqueos en vhost y `.htaccess`, mu-plugin `labdoo-security` | `server/fail2ban/`, `webroot/.htaccess`, `mu-plugins/` |

Con `validate_timestamps=0`, **después de editar cualquier PHP hay que hacer
`sudo systemctl reload php8.3-fpm`** o el cambio no se ve.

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
   ahí la raíz respeta esa elección. Usa la base Sypex Geo del plugin Country Redirect, que queda
   instalado pero desactivado: no borrarlo.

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
   `/global/` (ver «Los sitios»), cabeceras `Expires`, reglas estándar de multisite y bloqueo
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
- `webroot/hub-lookup.php`: buscador de hubs por ciudad para el chatbot.

## Chatbot

El widget (en `functions.php` del tema) abre un iframe a `/labdoo-agent/<id>/chat`. Apache
reenvía esa ruta a un n8n externo (`N8N_HOST.example` en `server/apache/www.labdoo.org.conf`;
el host real no está en el repositorio) y reescribe las URLs del HTML con `mod_substitute`.
Hay dos chats: uno internacional (`labdoo-chat`) y otro alemán (`N8N_WEBHOOK_ID_DEU`). Si n8n no
responde, solo falla el chat. Las conversaciones se guardan en n8n, no en WordPress.

## Monitorización

`monitoring/labdoo-tests/` corre en el servidor desde el crontab de `ubuntu` (ver
`server/cron/crontab-ubuntu.txt`): tiempos de respuesta, certificado, chatbot y «Latest
activities». Avisa por correo con msmtp; la contraseña va en `/opt/labdoo-tests/.gmail_app_pw`,
que no está en el repositorio.
