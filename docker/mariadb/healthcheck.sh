#!/bin/sh
# Comprobación de saúde de MariaDB (healthcheck de compose.yaml).
#
# Os contrasinais de MariaDB son os do .env: abc123.. por defecto, o da MV da
# aula, e o usuario por defecto é ad. MariaDB só le MARIADB_USER e os
# contrasinais do .env ao crear o volume baleiro. A primeira vez que o servidor
# responde en cada contedor:
# - se root ou MARIADB_USER aínda levan o contrasinal anterior (abc123.), pasan aos do .env;
# - se MARIADB_USER (p. ex. ad nun volume anterior con dwcs) aínda non existe, créao con
#   permisos sobre MARIADB_DATABASE sen tocar outros usuarios nin contrasinais postos a man.
# Vale para calquera arranque: daw-start-db, daw-start-all, docker compose up ou Dev Containers.

# Script incluído na imaxe oficial: só dá "ok" cando rematou a inicialización
healthcheck.sh --connect --innodb_initialized || exit 1

feito=/tmp/daw-contrasinais
[ -e "$feito" ] && exit 0
anterior='abc123.'
# Por TCP: polo socket, root entra sen contrasinal (unix_socket)
entra() {
    MYSQL_PWD=$2 mariadb --protocol=TCP -h 127.0.0.1 -u "$1" -e 'SELECT 1' >/dev/null 2>&1
}
literal() {
    printf "'%s'" "$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/''/g")"
}
ident() {
    printf '`%s`' "$(printf '%s' "$1" | sed 's/`/``/g')"
}
existe_usuario() {
    res=$(MYSQL_PWD=$root mariadb --protocol=TCP -h 127.0.0.1 --skip-ssl-verify-server-cert \
        -N -B -u root -e "SELECT 1 FROM mysql.user WHERE User=$(literal "$1") LIMIT 1" 2>/dev/null)
    [ "$res" = 1 ]
}

if entra root "$MARIADB_ROOT_PASSWORD"; then
    root=$MARIADB_ROOT_PASSWORD
elif entra root "$anterior"; then
    root=$anterior
else
    # root ten outro contrasinal, posto a man: non se cambia nada
    touch "$feito"
    exit 0
fi
ordes=''
if [ "$root" != "$MARIADB_ROOT_PASSWORD" ]; then
    novo=$(literal "$MARIADB_ROOT_PASSWORD")
    ordes="ALTER USER IF EXISTS 'root'@'%' IDENTIFIED BY $novo;"
    ordes="$ordes ALTER USER IF EXISTS 'root'@'localhost' IDENTIFIED BY $novo;"
fi
if [ -n "${MARIADB_USER:-}" ] && ! entra "$MARIADB_USER" "$MARIADB_PASSWORD"; then
    u_lit=$(literal "$MARIADB_USER")
    p_lit=$(literal "$MARIADB_PASSWORD")
    if entra "$MARIADB_USER" "$anterior"; then
        ordes="$ordes ALTER USER $u_lit@'%' IDENTIFIED BY $p_lit;"
    elif ! existe_usuario "$MARIADB_USER"; then
        ordes="$ordes CREATE USER IF NOT EXISTS $u_lit@'%' IDENTIFIED BY $p_lit;"
        if [ -n "${MARIADB_DATABASE:-}" ]; then
            db_id=$(ident "$MARIADB_DATABASE")
            ordes="$ordes GRANT ALL PRIVILEGES ON $db_id.* TO $u_lit@'%';"
        fi
        ordes="$ordes FLUSH PRIVILEGES;"
    fi
fi
if [ -n "$ordes" ]; then
    MYSQL_PWD=$root mariadb --protocol=TCP -h 127.0.0.1 --skip-ssl-verify-server-cert \
        -u root -e "$ordes" >/dev/null 2>&1 || exit 1
fi
touch "$feito"
