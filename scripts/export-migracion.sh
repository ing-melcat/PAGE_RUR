#!/bin/bash
# Empaqueta los datos persistentes de PAGE_RUR (dump de Postgres + uploads/) en
# una carpeta EXTERNA al repositorio para trasladar el sistema a otra PC.
#
# Uso:
#   ./scripts/export-migracion.sh [ruta_destino]
#
# Por seguridad este script NO copia archivos .env ni imprime secretos: las
# variables y llaves deben transferirse por canal seguro o regenerarse según
# docs/MIGRACION_SERVIDOR.md.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

TS="$(date +%Y%m%d_%H%M%S)"
DEST="${1:-$HOME/migracion-rur-${TS}}"

# Evitar exportar datos de respaldo dentro del repositorio Git.
DEST_ABS="$(mkdir -p "$DEST" && cd "$DEST" && pwd)"
case "$DEST_ABS" in
  "$REPO_ROOT"|"$REPO_ROOT"/*)
    echo "ERROR: La ruta de destino ($DEST_ABS) no puede estar dentro del repositorio." >&2
    rmdir "$DEST_ABS" 2>/dev/null || true
    exit 1
    ;;
esac

chmod 700 "$DEST_ABS"

DB_CONTAINER="${DB_CONTAINER:-page_rur_db}"
PGUSER="${PGUSER:-postgres}"
POSTGRES_DB="${POSTGRES_DB:-}"
if [ -z "$POSTGRES_DB" ] && [ -f .env ]; then
  POSTGRES_DB="$(awk -F= '/^POSTGRES_DB=/{gsub(/\r|["'\'']/, "", $2); print $2; exit}' .env || true)"
fi
POSTGRES_DB="${POSTGRES_DB:-rur}"

echo "==> Destino de exportación: $DEST_ABS"

if ! docker inspect -f '{{.State.Running}}' "$DB_CONTAINER" 2>/dev/null | grep -q '^true$'; then
  echo "ERROR: El contenedor '$DB_CONTAINER' no está en ejecución." >&2
  exit 1
fi

DUMP_FILE="${DEST_ABS}/rur_${TS}.dump"
echo "==> Generando dump de Postgres (base '$POSTGRES_DB' en '$DB_CONTAINER')..."
docker exec "$DB_CONTAINER" pg_dump -Fc -U "$PGUSER" -d "$POSTGRES_DB" > "$DUMP_FILE"
chmod 600 "$DUMP_FILE"

if [ ! -s "$DUMP_FILE" ]; then
  echo "ERROR: El dump generado está vacío." >&2
  rm -f "$DUMP_FILE"
  exit 1
fi

UPLOADS_ARCHIVE="${DEST_ABS}/uploads_${TS}.tar.gz"
if [ -d "${REPO_ROOT}/uploads" ]; then
  echo "==> Empaquetando uploads/..."
  tar -czf "$UPLOADS_ARCHIVE" -C "$REPO_ROOT" uploads
  chmod 600 "$UPLOADS_ARCHIVE"
else
  echo "AVISO: No existe uploads/ en $REPO_ROOT; se omite el archivo tar." >&2
fi

cat > "${DEST_ABS}/CHECKLIST.txt" <<EOF
Paquete de migración PAGE_RUR — ${TS}
========================================

Contenido generado:
  - $(basename "$DUMP_FILE") (dump comprimido de Postgres '${POSTGRES_DB}')
  - $([ -f "$UPLOADS_ARCHIVE" ] && basename "$UPLOADS_ARCHIVE" || echo "(sin uploads)")

NO incluido a propósito (manejar por separado):
  1. .env (raíz) y robot_receiver/.env / robot_receiver/.env.prueba
     -> En la nueva PC copia .env.example a .env (chmod 600 .env).
     -> Si tras limpiar el historial de Git vas a rotar credenciales, genera valores
        nuevos con 'openssl rand -base64 32' para:
          * JWT_SECRET
          * POSTGRES_SUPERUSER_PASSWORD
          * IDENTITY_DB_PASSWORD
          * CONTENT_DB_PASSWORD
          * ROBOTS_DB_PASSWORD
          * CROWDSEC_API_KEY / CROWDSEC_BOUNCER_API_KEY (emitidas por CrowdSec)
          * DISCORD_WEBHOOK_URL (si usas notificaciones de contacto)
     -> IMPORTANTE sobre ROBOTS_SECRET_KEY:
        'robots.livekit_api_secret_encrypted' en el dump está cifrado con la
        ROBOTS_SECRET_KEY actual. Si mantienes la misma ROBOTS_SECRET_KEY en la
        nueva PC, las credenciales LiveKit de tus robots seguirán descifrándose
        de inmediato; si la rotas, reingresa el LiveKit API Secret de cada robot
        desde el panel de administración (y rótalos también en LiveKit Cloud).

Consulta docs/MIGRACION_SERVIDOR.md para el paso a paso completo de restauración.
EOF
chmod 600 "${DEST_ABS}/CHECKLIST.txt"

echo ""
echo "Listo. Archivos en ${DEST_ABS}:"
ls -lh "$DEST_ABS"
