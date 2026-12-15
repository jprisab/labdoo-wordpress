<?php

/**

 * The base configuration for WordPress

 *

 * The wp-config.php creation script uses this file during the

 * installation. You don't have to use the web site, you can

 * copy this file to "wp-config.php" and fill in the values.

 *

 * This file contains the following configurations:

 *

 * * MySQL settings

 * * Secret keys

 * * Database table prefix

 * * ABSPATH

 *

 * @link https://wordpress.org/support/article/editing-wp-config-php/

 *

 * @package WordPress

 */


// ** MySQL settings - You can get this info from your web host ** //

/** The name of the database for WordPress */

define( 'DB_NAME', "lbdwpdb" );


/** MySQL database username */

define( 'DB_USER', 'CHANGE_ME' );


/** MySQL database password */

define( 'DB_PASSWORD', 'CHANGE_ME' );


/** MySQL hostname */

define( 'DB_HOST', "localhost" );


/** Database Charset to use in creating database tables. */

define( 'DB_CHARSET', 'utf8' );


/** The Database Collate type. Don't change this if in doubt. */

define( 'DB_COLLATE', '' );


/**#@+

 * Authentication Unique Keys and Salts.

 *

 * Change these to different unique phrases!

 * You can generate these using the {@link https://api.wordpress.org/secret-key/1.1/salt/ WordPress.org secret-key service}

 * You can change these at any point in time to invalidate all existing cookies. This will force all users to have to log in again.

 *

 * @since 2.6.0

 */

define('AUTH_KEY',         'CHANGE_ME');

define('SECURE_AUTH_KEY',  'CHANGE_ME');

define('LOGGED_IN_KEY',    'CHANGE_ME');

define('NONCE_KEY',        'CHANGE_ME');

define('AUTH_SALT',        'CHANGE_ME');

define('SECURE_AUTH_SALT', 'CHANGE_ME');

define('LOGGED_IN_SALT',   'CHANGE_ME');

define('NONCE_SALT',       'CHANGE_ME');



/**#@-*/


/**

 * WordPress Database Table prefix.

 *

 * You can have multiple installations in one database if you give each

 * a unique prefix. Only numbers, letters, and underscores please!

 */

$table_prefix = 'wp_';


/**

 * For developers: WordPress debugging mode.

 *

 * Change this to true to enable the display of notices during development.

 * It is strongly recommended that plugin and theme developers use WP_DEBUG

 * in their development environments.

 *

 * For information on other constants that can be used for debugging,

 * visit the documentation.

 *

 * @link https://wordpress.org/support/article/debugging-in-wordpress/

 */

define( 'WP_CACHE', true );
define( 'WPCACHEHOME', '/var/www/www.labdoo.org/wp-content/plugins/wp-super-cache/' );
define( 'WP_DEBUG', false );


define( 'MULTISITE', true );

define('SUBDOMAIN_INSTALL', false);

define( 'DOMAIN_CURRENT_SITE', 'www.labdoo.org' );

define( 'PATH_CURRENT_SITE', '/' );

define('SITE_ID_CURRENT_SITE', 1);

define('BLOG_ID_CURRENT_SITE', 1);


// Actualizaciones automáticas del core, también las versiones mayores (2026-12). Plugins y
// traducciones: mu-plugins/labdoo-auto-updates.php, que además hace recargar PHP-FPM después.
define('WP_AUTO_UPDATE_CORE', true);

define( 'DUPLICATOR_AUTH_KEY', 'CHANGE_ME' );
/* That's all, stop editing! Happy publishing. */


/** Absolute path to the WordPress directory. */

if ( ! defined( 'ABSPATH' ) ) {

	define( 'ABSPATH', __DIR__ . '/' );

}


/** Sets up WordPress vars and included files. */

require_once ABSPATH . 'wp-settings.php';

