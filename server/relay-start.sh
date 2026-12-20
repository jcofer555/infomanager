#!/bin/sh
# Start script for the InfoManager relay container (Unraid template: php:8.3-apache).
# /srv = this server folder (read-only), /data = where friend locations and Highwind times live.
set -e
cp /srv/im_friends.php /var/www/html/im_friends.php
mkdir -p /data
chown -R www-data:www-data /data
exec apache2-foreground
