FROM node:26.15.1-bookworm
ARG ANGULAR_CLI_VERSION=22.3.0
# Sen preguntas a primeira vez, que deixarían parado o F5 de VS Code: o autocompletado xa vai posto.
ENV NG_CLI_ANALYTICS=false NG_FORCE_AUTOCOMPLETE=false
# Ademais do servidor SSH, as bibliotecas que precisa o Chromium de Playwright: node non ten sudo
# para instalalas. O navegador descárgao cada proxecto, con npx playwright install chromium.
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server \
        fonts-liberation libasound2 libatk-bridge2.0-0 libatk1.0-0 libatspi2.0-0 libcups2 libdbus-1-3 \
        libdrm2 libgbm1 libnspr4 libnss3 libxcomposite1 libxdamage1 libxfixes3 libxkbcommon0 libxrandr2 \
    && rm -rf /var/lib/apt/lists/* && rm -f /etc/ssh/ssh_host_* && mkdir -p /run/sshd
RUN npm install --global "@angular/cli@${ANGULAR_CLI_VERSION}" && npm cache clean --force \
    && ng completion script >> /etc/bash.bashrc
RUN mkdir -p /home/node/proxectos && chown node:node /home/node/proxectos
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
CMD ["sh", "/usr/local/bin/entrypoint.sh"]
