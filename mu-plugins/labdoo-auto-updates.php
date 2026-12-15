<?php
/**
 * Plugin Name: Labdoo – actualizaciones automáticas
 * Description: Plugins y traducciones se actualizan solos (el core, con WP_AUTO_UPDATE_CORE en wp-config.php); los temas no. Tras cada actualización pide recargar PHP-FPM para vaciar OPcache.
 * Version: 1.0.0
 *
 * Por qué hace falta la recarga: OPcache va con validate_timestamps=0 (server/php/10-opcache.ini),
 * así que PHP no mira si los ficheros han cambiado. Al actualizar el core, WordPress solo invalida
 * en OPcache version.php y update-core.php; el resto de ficheros nuevos no se ven hasta recargar
 * PHP-FPM, y mientras tanto conviven código viejo y nuevo. Es lo más probable detrás de las caídas
 * del 10 y el 18 de julio de 2026 (SIGSEGV en bucle tras el auto-update del core).
 *
 * Este plugin no recarga nada él mismo: deja el fichero wp-content/.labdoo-reload-php y el cron
 * server/cron/labdoo-php-reload (root, cada minuto) hace «systemctl reload php8.3-fpm» cuando el
 * fichero lleva al menos un minuto sin cambiar. Un opcache_reset() desde PHP no se usa: con JIT
 * (opcache.jit=tracing) es más delicado que reiniciar los workers.
 *
 * Temas: no se actualizan solos. RT-Theme 17 es de pago (no viene de wordpress.org) y lleva
 * parches de Labdoo (theme/rttheme17/); una actualización los borraría.
 */

defined( 'ABSPATH' ) || exit;

add_filter( 'auto_update_plugin', '__return_true' );
add_filter( 'auto_update_translation', '__return_true' );
add_filter( 'auto_update_theme', '__return_false' );

const LABDOO_RELOAD_FLAG = WP_CONTENT_DIR . '/.labdoo-reload-php';

/** Pide al cron de root que recargue PHP-FPM. */
function labdoo_request_php_reload() {
	if ( ! @touch( LABDOO_RELOAD_FLAG ) ) {
		error_log( 'labdoo-auto-updates: no se pudo crear ' . LABDOO_RELOAD_FLAG . '; recargar php8.3-fpm a mano' );
	}
}

// Actualizaciones automáticas: una sola vez, al terminar todas (core, plugins y traducciones).
add_action( 'automatic_updates_complete', 'labdoo_request_php_reload' );

// Actualizaciones a mano (wp-admin o WP-CLI). Durante las automáticas no: el cron podría recargar
// PHP-FPM con el resto de actualizaciones aún en marcha y cortarlas.
add_action(
	'upgrader_process_complete',
	static function () {
		if ( ! doing_action( 'wp_maybe_auto_update' ) ) {
			labdoo_request_php_reload();
		}
	},
	99
);
