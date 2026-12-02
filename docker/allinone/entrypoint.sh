#!/usr/bin/env bash
#
# Boots the all-in-one container: start MySQL (initialised by the official image
# entrypoint on first boot), apply migrations, seed on first boot, seed agent
# binaries, then run the web console and the C2. If any of the three exits, the
# container exits so the restart policy can bring it back.
set -euo pipefail

mkdir -p "${C2_PAYLOAD_DIR}" "${C2_EXFIL_DIR}"

# First boot is detected by an uninitialised data directory. On a persisted
# volume this is false on later starts, so we migrate but never re-seed.
FIRST_INIT=0
[ -d /var/lib/mysql/mysql ] || FIRST_INIT=1

# The official entrypoint creates the root password and MYSQL_DATABASE on first
# boot (using a socket-only temporary server), then starts mysqld for real.
echo "[init] starting MySQL"
docker-entrypoint.sh mysqld --bind-address=127.0.0.1 &
DB_PID=$!

echo "[init] waiting for MySQL to accept TCP connections"
for _ in $(seq 1 180); do
  kill -0 "${DB_PID}" 2>/dev/null || { echo "[init] MySQL exited"; exit 1; }
  if mysqladmin --protocol=tcp -h127.0.0.1 -uroot -p"${MYSQL_ROOT_PASSWORD}" ping >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

PRISMA_DIR=/app/packages/prisma
export PATH="${PRISMA_DIR}/node_modules/.bin:${PATH}"

echo "[init] applying database migrations"
( cd "${PRISMA_DIR}" && prisma migrate deploy )

if [ "${FIRST_INIT}" = "1" ]; then
  echo "[init] seeding database (first boot)"
  ( cd "${PRISMA_DIR}" && prisma db seed )
fi

# Seed agent binaries into the payload dir without clobbering operator payloads.
for src in /opt/agent-binaries/*; do
  [ -e "${src}" ] || continue
  dest="${C2_PAYLOAD_DIR}/$(basename "${src}")"
  if [ ! -e "${dest}" ]; then
    cp "${src}" "${dest}"
    echo "[init] seeded agent binary $(basename "${src}")"
  fi
done

echo "[init] database ready — starting web + c2"
( cd /app/apps/web && exec ./node_modules/.bin/next start -p 4200 ) &
WEB_PID=$!
( cd /app/apps/c2 && exec ./node_modules/.bin/tsx src/server.ts ) &
C2_PID=$!

shutdown() {
  kill -TERM "${WEB_PID}" "${C2_PID}" 2>/dev/null || true
  wait "${WEB_PID}" "${C2_PID}" 2>/dev/null || true
  kill -TERM "${DB_PID}" 2>/dev/null || true
  wait "${DB_PID}" 2>/dev/null || true
}
trap 'shutdown; exit 0' TERM INT

# Exit (and stop the rest) as soon as any of the three processes dies.
set +e
wait -n "${DB_PID}" "${WEB_PID}" "${C2_PID}"
status=$?
echo "[bas] a service exited (status ${status}); stopping the container"
shutdown
exit "${status:-1}"
