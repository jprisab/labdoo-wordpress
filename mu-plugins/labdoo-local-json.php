<?php
/**
 * Plugin Name: Labdoo – data.json y tags_data.json desde el disco
 * Description: JSON Content Importer lee data.json y tags_data.json del disco en vez de pedírselos al propio servidor por HTTPS.
 * Version: 1.0.0
 *
 * Las cifras de la cabecera («Global Progress») y «Latest activities» salen de dos ficheros que
 * Drupal sube por scp a /home/wpsyncjson/ y que están enlazados en wp-content/themes/rttheme17/
 * (ver docs/integracion-drupal.md). Los shortcodes [jsoncontentimporter url="https://www.labdoo.org/…"]
 * los pedían por HTTPS al propio servidor: tres peticiones por página solo para la cabecera, y
 * cada una dependía del certificado, de /etc/hosts y, detrás de Cloudflare, de que no le pusiera
 * un desafío a la IP del servidor.
 *
 * Este filtro responde esas peticiones con el contenido del fichero, sin red. Los shortcodes, el
 * tema y las páginas no cambian. Si el fichero no se puede leer o no es JSON válido (por ejemplo,
 * a medio subir), se reintenta una vez; si sigue mal, la petición sigue por HTTP como antes.
 */

defined( 'ABSPATH' ) || exit;

// https://www.labdoo.org[/deu]/wp-content/themes/rttheme17/(data|tags_data).json[?…]
const LABDOO_LOCAL_JSON_RE = '#^https?://(?:www\.)?labdoo\.org(?:/[_0-9a-zA-Z-]+)?/wp-content/themes/rttheme17/(data|tags_data)\.json(?:\?.*)?$#';

/** Fichero local que corresponde a la URL, o null si no es uno de los nuestros. */
function labdoo_local_json_file( $url ) {
	if ( ! preg_match( LABDOO_LOCAL_JSON_RE, (string) $url, $m ) ) {
		return null;
	}
	return WP_CONTENT_DIR . '/themes/rttheme17/' . $m[1] . '.json';
}

/** Contenido del fichero si es JSON válido (un reintento a los 0,2 s), o null. */
function labdoo_local_json_read( $file ) {
	for ( $try = 0; $try < 2; $try++ ) {
		$body = @file_get_contents( $file );
		if ( false !== $body && null !== json_decode( $body ) ) {
			return $body;
		}
		usleep( 200000 );
	}
	return null;
}

add_filter( 'pre_http_request', function ( $pre, $args, $url ) {
	if ( false !== $pre || ! empty( $args['stream'] ) || 'GET' !== strtoupper( $args['method'] ?? 'GET' ) ) {
		return $pre;
	}
	$file = labdoo_local_json_file( $url );
	if ( null === $file ) {
		return $pre;
	}
	$body = labdoo_local_json_read( $file );
	if ( null === $body ) {
		return $pre;
	}
	return array(
		'headers'  => array( 'content-type' => 'application/json; charset=utf-8', 'x-labdoo-local-json' => '1' ),
		'body'     => $body,
		'response' => array( 'code' => 200, 'message' => 'OK' ),
		'cookies'  => array(),
		'filename' => null,
	);
}, 10, 3 );
