#!/bin/sh
# Crea a base de datos $1 e dálle permiso a MARIADB_USER, que só o ten na de clase. Execútao
# daw-code-pfc dentro de db. Se xa existe, non cambia nada.
MYSQL_PWD=$MARIADB_ROOT_PASSWORD exec mariadb --protocol=TCP -h 127.0.0.1 --skip-ssl-verify-server-cert -u root \
    -e "CREATE DATABASE IF NOT EXISTS \`$1\`; GRANT ALL PRIVILEGES ON \`$1\`.* TO '$MARIADB_USER'@'%'"
