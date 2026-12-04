#!/bin/sh
# Coolify variant: no certificates here, Coolify's proxy handles HTTPS.
export NGINX_CONF="/nginx.coolify.conf"

./refresh-bangs.sh &
./refresh-dicts.sh &

echo -n "waiting for all hosts to come up"
while ! nginx -c "$NGINX_CONF" -t >/dev/null 2>&1; do
    echo -n .
    sleep 0.5
done
echo " ready!"

exec nginx -c "$NGINX_CONF"
