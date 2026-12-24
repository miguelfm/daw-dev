# Imaxe de desenvolvemento PHP para DAW Dev
# Inclúe: Apache + mod_php, Xdebug, Composer, Node.js/npm (Vite/Laravel), Angular CLI
# (daw-code-pfc), clientes MariaDB/SQLite, Hurl, git e ferramentas básicas de shell.
ARG PHP_VERSION=8.6

# Imaxes das que só se copian ferramentas. Van en liñas FROM, e non en COPY --from=imaxe:versión,
# porque Dependabot só vixía as liñas FROM.
FROM node:26.15.1-bookworm AS node
FROM ghcr.io/mlocati/install-php-extensions:0.14.1 AS instalador

FROM php:${PHP_VERSION}-apache

# UID/GID do usuario do anfitrión (Linux). Así os ficheiros que crea PHP
# (subidas, cachés, vendor/...) pertencen ao teu usuario e non a root.
ARG USER_UID=1000
ARG USER_GID=1000

# Apache executa PHP co usuario ad e o grupo www-data de Apache
ENV APACHE_RUN_USER=ad \
    APACHE_RUN_GROUP=www-data

# Configuración de Apache: ServerName, AllowOverride (.htaccess) e mod_rewrite
COPY docker/apache/daw-dev.conf /etc/apache2/conf-available/daw-dev.conf
RUN a2enconf daw-dev && a2enmod rewrite headers \
    && echo "umask 002" >> /etc/apache2/envvars

# Instalador de extensións: compila, activa e limpa as dependencias de compilación nun só paso.
COPY --from=instalador /usr/bin/install-php-extensions /usr/local/bin/

# Node.js 26 + npm (mesma versión fixada ca docker/angular/Dockerfile, para Vite/Tailwind en Laravel)
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

# Angular CLI para o proxecto de fin de ciclo, con Laravel e Angular no mesmo contedor: a mesma
# versión ca docker/angular/Dockerfile. daw.sh sabe por NG_CLI_ANALYTICS que a imaxe o trae.
ARG ANGULAR_CLI_VERSION=22.3.0
# Sen preguntas a primeira vez, que deixarían parado o F5 de VS Code: o autocompletado xa vai posto.
ENV NG_CLI_ANALYTICS=false NG_FORCE_AUTOCOMPLETE=false
RUN npm install --global "@angular/cli@${ANGULAR_CLI_VERSION}" && npm cache clean --force \
    && ng completion script >> /etc/bash.bashrc

# Ferramentas de shell, clientes MariaDB (`mysql`) e SQLite, e Hurl (probas HTTP/API)
# Editores: nano, vi (vim-tiny) e vis (estilo vim, ~1,5 MB; lua-lpeg é
# necesario para o resaltado de sintaxe).
ARG HURL_VERSION=8.1.0
ARG HURL_SHA256_AMD64=c56222c8923d3940533ac3d7085f66cb6fa6c05639f33aaeef8d857ab70622f9
ARG HURL_SHA256_ARM64=74dce80fd6d9d6a8f70ec4af963c811184d35232798e1fe263897ecc4cf061dc
RUN set -eu; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
        amd64) hurl_sha="$HURL_SHA256_AMD64" ;; \
        arm64) hurl_sha="$HURL_SHA256_ARM64" ;; \
        *) echo "Arquitectura non soportada para hurl: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/Orange-OpenSource/hurl/releases/download/${HURL_VERSION}/hurl_${HURL_VERSION}_${arch}.deb" -o /tmp/hurl.deb; \
    echo "${hurl_sha}  /tmp/hurl.deb" | sha256sum -c -; \
    apt-get update && apt-get install -y --no-install-recommends \
        bash-completion \
        git \
        less \
        mariadb-client \
        nano \
        sqlite3 \
        sudo \
        unzip \
        vim-tiny \
        vis \
        lua-lpeg \
        /tmp/hurl.deb \
    && rm -rf /tmp/hurl.deb /var/lib/apt/lists/*

# Extensións de PHP habituais no módulo (incluído Laravel) + Xdebug + Composer
# Xdebug 3.6.0alpha1 publica o código en GitHub: compílase desde a súa etiqueta, sen PECL, que
# a imaxe oficial de PHP 8.6 xa non trae.
# mbstring (mb_strlen() e as demais funcións mb_) viña compilada na
# imaxe oficial de PHP 8.5, pero a de PHP 8.6 xa non a trae.
RUN install-php-extensions --install-composer \
        bcmath \
        mbstring \
        pcntl \
        pdo_mysql \
        mysqli \
        intl \
        zip \
        gd \
        exif \
        gh:xdebug/xdebug@3.6.0alpha1

# php.ini de desenvolvemento (display_errors=On, E_ALL...) como base
RUN cp "$PHP_INI_DIR/php.ini-development" "$PHP_INI_DIR/php.ini"

# A conta do contedor usa o UID/GID do anfitrión para conservar os permisos.
RUN (getent group "$USER_GID" || groupadd --gid "$USER_GID" ad) \
    && useradd --uid "$USER_UID" --gid "$USER_GID" -m -s /bin/bash -G www-data ad \
    && primary_group=$(id -gn ad) \
    && if [ "$primary_group" != www-data ]; then usermod -aG "$primary_group" www-data; fi \
    && echo "ad ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/ad \
    && chmod 0440 /etc/sudoers.d/ad \
    && chmod 0755 /home/ad \
    && echo "umask 002" >> /home/ad/.bashrc \
    && install -d -o ad -g "$primary_group" /home/ad/.vscode-server /home/ad/.vscode-server/extensions \
    && chown -R ad:www-data /var/www/html \
    && chmod -R 2775 /var/www/html

# UTF-8 na shell (acentos no cliente mysql, nano...)
ENV LANG=C.UTF-8

# Configuración de PHP e Xdebug
COPY docker/php/conf.d/ "$PHP_INI_DIR/conf.d/"

# Configuración do cliente mariadb/mysql (servidor por defecto: db)
COPY docker/mariadb/client/daw-dev.cnf /etc/mysql/conf.d/daw-dev.cnf
RUN chmod 0644 /etc/mysql/conf.d/daw-dev.cnf

WORKDIR /var/www/html
