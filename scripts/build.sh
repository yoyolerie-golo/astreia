#!/usr/bin/env bash
# ==============================================================================
# ASTREIA - Build Standalone Roblox Place (.rbxl) via Rojo
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
OUTPUT_FILE="${1:-${ROOT_DIR}/build/ASTREIA.rbxl}"

export PATH="${HOME}/.rokit/bin:${HOME}/.cargo/bin:${PATH}"

if ! command -v rojo >/dev/null 2>&1; then
  echo "[ERROR] Rojo introuvable dans le PATH." >&2
  echo "Exécute d'abord : ./scripts/setup-arch-rojo.sh" >&2
  exit 1
fi

mkdir -p "$(dirname -- "${OUTPUT_FILE}")"

echo "[ASTREIA] Compilation de default.project.json -> ${OUTPUT_FILE}"
rojo build "${ROOT_DIR}/default.project.json" -o "${OUTPUT_FILE}"

SIZE="$(du -h "${OUTPUT_FILE}" | cut -f1)"
SERVER_COUNT="$(find "${ROOT_DIR}/src/server" -maxdepth 2 -name '*.luau' | wc -l)"
SHARED_COUNT="$(find "${ROOT_DIR}/src/shared" -maxdepth 2 -name '*.luau' | wc -l)"
CLIENT_COUNT="$(find "${ROOT_DIR}/src/client" -maxdepth 3 -name '*.luau' 2>/dev/null | wc -l)"

echo "[OK] Build terminé : ${OUTPUT_FILE} (${SIZE})"
echo "     Scripts : ${SERVER_COUNT} serveur | ${SHARED_COUNT} partagés | ${CLIENT_COUNT} client"
