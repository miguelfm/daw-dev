#!/bin/sh
# A base de datos $1 dun proxecto de fin de ciclo, dentro de db. daw-code-pfc créaa e dálle permiso a
# MARIADB_USER, que só o ten na de clase: se xa existe, non cambia nada. daw-remove-pfc ($2 = drop)
# bórraa e quita o permiso; dáo antes, porque REVOKE falla se non o hai.
grant="GRANT ALL PRIVILEGES ON \`$1\`.* TO '$MARIADB_USER'@'%'"
if [ "$2" = drop ]; then
    sql="$grant; REVOKE ALL PRIVILEGES ON \`$1\`.* FROM '$MARIADB_USER'@'%'; DROP DATABASE IF EXISTS \`$1\`"
else
    sql="CREATE DATABASE IF NOT EXISTS \`$1\`; $grant"
fi
MYSQL_PWD=$MARIADB_ROOT_PASSWORD exec mariadb --protocol=TCP -h 127.0.0.1 --skip-ssl-verify-server-cert -u root -e "$sql"
