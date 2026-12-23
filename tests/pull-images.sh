#!/usr/bin/env bash
# Descarga as imaxes indicadas, con reintentos. Docker Hub limita as descargas anónimas, e na CI
# un 429 pasaxeiro parecía un fallo das probas. As que xa están no equipo non se descargan.
set -euo pipefail
for image in "$@"; do
    for delay in 5 20 60 0; do
        if docker image inspect "$image" >/dev/null 2>&1 || docker pull --quiet "$image"; then break; fi
        ((delay)) || { echo "Non se puido descargar $image." >&2; exit 1; }
        sleep "$delay"
    done
done
