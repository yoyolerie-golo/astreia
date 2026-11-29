#!/usr/bin/env bash
# ==============================================================================
# ASTREIA - Démarrage du serveur Rojo (dev)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
PROJECT_FILE="${ROOT_DIR}/default.project.json"

export PATH="${HOME}/.rokit/bin:${HOME}/.cargo/bin:${PATH}"

if ! command -v rojo >/dev/null 2>&1; then
  printf '\033[1;31m[ERROR]\033[0m Rojo est introuvable dans le PATH.\n' >&2
  printf 'Lance d'\''abord : ./scripts/setup-arch-rojo.sh\n' >&2
  exit 1
fi

if [[ ! -f "${PROJECT_FILE}" ]]; then
  printf '\033[1;31m[ERROR]\033[0m Fichier projet introuvable : %s\n' "${PROJECT_FILE}" >&2
  exit 1
fi

printf '\033[1;34m[ASTREIA]\033[0m Rojo détecté : %s\n' "$(rojo --version)"
printf '\033[1;34m[ASTREIA]\033[0m Démarrage de la synchronisation sur %s\n' "${PROJECT_FILE}"
printf '\033[1;32m[INFO]\033[0m Dans Roblox Studio (Vinegar), ouvre le plugin Rojo puis clique sur Connect (localhost:34872).\n\n'

exec rojo serve "${PROJECT_FILE}" "$@"
