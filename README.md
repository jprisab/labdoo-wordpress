# labdoo-wordpress

Código propio, configuración y base de datos anonimizada de **www.labdoo.org**, el
WordPress público de Labdoo. Con este repositorio, una copia de RT-Theme 17 y los
medios (`wp-content/uploads`) se puede reconstruir el sitio desde cero.

Estado tomado del servidor de producción el **17-11-2026** (WordPress 7.1.x
multisite, PHP 8.3, MySQL 8.0, Apache 2.4, Ubuntu 24.04).

## Qué hay aquí

| Carpeta | Contenido |
|---|---|
| `docs/` | Arquitectura, integración con Drupal, instalación del tema y reconstrucción paso a paso |
| `theme/rttheme17/` | **Solo lo que Labdoo ha cambiado** del tema comercial: parches, fragmentos de código e iconos propios. El tema en sí no está (es de pago). |
| `mu-plugins/` | Plugins «must-use» propios (`labdoo-security.php`, `labdoo-chatbot-mobile.php`, `labdoo-seo-fixes.php`, `labdoo-region-redirect.php`, `labdoo-local-json.php`, `labdoo-auto-updates.php`) |
| `webroot/` | `.htaccess` (redirecciones a la plataforma, multisite, bloqueo de bots), `hub-lookup.php`, `robots.txt` |
| `config/` | `wp-config.sample.php` (constantes de multisite, secretos como `CHANGE_ME`) y configuración de WP Super Cache |
| `plugins/` | Versiones en producción e `install-plugins.sh` (WP-CLI) con la activación por sitio |
| `db/` | Volcado anonimizado de la base de datos `lbdwpdb` (ver `db/README.md`) |
| `server/` | Vhost de Apache, módulos activos, PHP-FPM/OPcache, fail2ban, cron |
| `monitoring/labdoo-tests/` | Tests de salud que corren en el servidor y avisan por correo |
| `scripts/backup.sh` | Copia de seguridad diaria recomendada |
| `scripts/preparar-cloudflare.sh` | Despliegue único (2026-12): deja el servidor listo para la nube naranja de Cloudflare |
| `scripts/certificado-cloudflare.sh` | Instala o renueva el certificado de origen de Cloudflare en Apache |
| `scripts/activar-auto-updates.sh` | Despliegue único (2026-12): actualizaciones automáticas de WordPress y recarga de PHP-FPM tras ellas |
| `scripts/retirar-global.sh` | Despliegue único (2026-12): corrección de la redirección por región y borrado del sitio `/global/` |
| `labdoo_FTP_scripts/` | **No es del WordPress**: scripts que corren en la máquina de apoyo ftp.labdoo.org (ver [abajo](#scripts-de-la-máquina-de-apoyo-ftplabdooorg)) |

## Qué NO hay (a propósito)

- **RT-Theme 17**: tema comercial de ThemeForest. Cómo conseguirlo e instalarlo: [docs/rt-theme.md](docs/rt-theme.md).
- **`wp-content/uploads/`** (~240 MB de fotos y documentos). Sale del backup del servidor.
- **Código de los plugins**: se instalan desde wordpress.org (`plugins/install-plugins.sh`).
- **Secretos**: contraseñas, claves y sales de `wp-config.php`, certificados TLS, claves SSH,
  claves de API, la contraseña de aplicación del correo de los tests, el host y los IDs de los
  webhooks de n8n del chatbot. Donde hacían falta aparecen como `CHANGE_ME`,
  `N8N_HOST.example`, `N8N_WEBHOOK_ID_DEU` o direcciones `@example.org`.
- **Datos personales**: usuarios, emails, IPs, logs y conversaciones de IA (ver `db/README.md`).

## Reconstruir el sitio

Resumen; el detalle está en [docs/reconstruccion.md](docs/reconstruccion.md).

1. Servidor Ubuntu 24.04 con Apache, PHP 8.3-FPM y MySQL 8 (`server/`).
2. WordPress core + `config/wp-config.sample.php` → `wp-config.php` con secretos nuevos.
3. Base de datos: `db/lbdwpdb-anon.sql.gz` (o un backup real si lo hay).
4. Tema: RT-Theme 17 v2.9.9 + `theme/rttheme17/apply-patches.sh`.
5. Plugins: `plugins/install-plugins.sh`; mu-plugins y `webroot/`.
6. Medios: restaurar `wp-content/uploads/` desde el backup.
7. Puente con Drupal: usuario `wpsyncjson` y su clave ([docs/integracion-drupal.md](docs/integracion-drupal.md)).
8. Comprobaciones y cambio de DNS.

## Scripts de la máquina de apoyo (ftp.labdoo.org)

La carpeta `labdoo_FTP_scripts/` no forma parte del WordPress ni se despliega en él. Guarda
scripts que corren en la **máquina de apoyo ftp.labdoo.org** (`asis-labdoo2023`, Ubuntu 22.04,
fuera de AWS), que es la que gestiona las copias de seguridad de las máquinas de Labdoo.

- **`labdoo-snap-image.sh`**: copias de seguridad (AMI) de las máquinas EC2 de Labdoo. Corre
  una vez al día desde el crontab de root, a las 02:20 UTC:

  ```
  20 2 * * * /root/cron-alert.sh labdoo_image_snap /root/labdoo-snap-image.sh
  ```

  Qué se copia, cada cuánto y cuántas copias se guardan se ve y se cambia en la tabla
  `BACKUP SCHEDULE` del principio del script:

  | Máquina | Cada | Copias guardadas (en cada cuenta) | Copia a la cuenta de respaldo |
  |---|---|---|---|
  | Drupal (platform.labdoo.org) | 2 días | 3 | sí |
  | WordPress (www.labdoo.org) | 14 días | 2 | sí |

  En cada ejecución, para cada máquina:
  1. Si la copia más reciente tiene al menos los días indicados, crea una AMI nueva en
     eu-central-1 sin reiniciar la máquina (`<PREFIJO>-AAAAMMDD`).
  2. La copia a la cuenta de respaldo en us-east-1 (`Backup-<PREFIJO>-AAAAMMDD`): la comparte,
     espera a que termine la copia y deja de compartirla.
  3. En cada cuenta guarda las N copias más recientes y borra el resto (AMI y snapshots).
     Si ha fallado la creación o la copia, ese día no borra nada en la cuenta afectada.

  Solo toca AMIs con el nombre exacto `<PREFIJO>-AAAAMMDD`: las que se hagan a mano con
  otro nombre no se borran nunca. Con `--dry-run` muestra lo que haría sin cambiar nada.
  Necesita la AWS CLI y los perfiles `labdooEU` y `labdooUSA` en el `~/.aws/` de root de esa
  máquina. Log: `journalctl -t labdoo_image_snap`.

- **`cron-alert.sh`**: envoltorio para tareas de cron. Ejecuta el comando, manda su salida al
  journal (`journalctl -t <etiqueta>`) y, si termina con error, la envía por correo. Se usa para
  el backup: `/root/cron-alert.sh labdoo_image_snap /root/labdoo-snap-image.sh`. El correo sale
  por Gmail con msmtp (`apt install msmtp`); configuración en `/root/.msmtprc` (ver
  `msmtprc.example`), `/root/.cron-alert.conf` (ver `.cron-alert.conf.example`) y la contraseña
  de aplicación en `/root/.gmail_app_pw`, todo con `chmod 600` y fuera de git. Log de los envíos:
  `journalctl -t msmtp`.

- **`.aws_profiles`** (no está en git): los IDs de las instancias, los perfiles, el ID de la
  cuenta AWS de respaldo y las regiones. Se crea a partir de `.aws_profiles.example`, junto al
  script (`/root/.aws_profiles`, con `chmod 600`). Sin ese fichero el script no hace nada y
  termina con error. Las credenciales de AWS tampoco están en el repositorio.

## Documentación

- [docs/arquitectura.md](docs/arquitectura.md): cómo está montado el sitio, sus tres subsitios, idiomas y plugins.
- [docs/integracion-drupal.md](docs/integracion-drupal.md): `data.json`, `tags_data.json`, enlaces y redirecciones con platform.labdoo.org.
- [docs/rt-theme.md](docs/rt-theme.md): instalación del tema comercial y de los cambios de Labdoo.
- [docs/reconstruccion.md](docs/reconstruccion.md): procedimiento completo desde cero.
- [db/README.md](db/README.md): qué contiene y qué se ha quitado del volcado.
