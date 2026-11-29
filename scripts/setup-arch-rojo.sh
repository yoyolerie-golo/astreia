#!/usr/bin/env bash
# ==============================================================================
# ASTREIA - Setup Rojo & Roblox Studio Plugin for Arch Linux + Vinegar
# ==============================================================================
set -euo pipefail

ROJO_VERSION="7.4.4"
ROJO_PLUGIN_URL="https://github.com/rojo-rbx/rojo/releases/download/v${ROJO_VERSION}/Rojo.rbxm"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

export PATH="${HOME}/.rokit/bin:${HOME}/.cargo/bin:${PATH}"

info()    { printf '\033[1;34m[ASTREIA]\033[0m %s\n' "$*"; }
success() { printf '\033[1;32m[OK]\033[0m %s\n' "$*"; }
warn()    { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
error()   { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; }

check_dependencies() {
  local missing=()
  for cmd in curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      missing+=("$cmd")
    fi
  done

  if (( ${#missing[@]} > 0 )); then
    error "Dépendances manquantes : ${missing[*]}"
    error "Installe-les sur Arch Linux avec : sudo pacman -S ${missing[*]}"
    exit 1
  fi
}

install_rojo() {
  if command -v rojo >/dev/null 2>&1; then
    success "Rojo est déjà installé : $(rojo --version)"
    return 0
  fi

  info "Installation de Rojo ${ROJO_VERSION} via Rokit..."

  if ! command -v rokit >/dev/null 2>&1; then
    info "Rokit introuvable. Installation de Rokit dans ~/.rokit/bin..."
    if curl -sSf https://raw.githubusercontent.com/rojo-rbx/rokit/main/scripts/install.sh | bash; then
      export PATH="${HOME}/.rokit/bin:${PATH}"
      success "Rokit installé : $(rokit --version || true)"
    else
      warn "L'installation de Rokit a échoué. Tentative de fallback via Cargo..."
      install_rojo_cargo
      return
    fi
  fi

  info "Exécution de 'rokit install' depuis ${ROOT_DIR}..."
  if (cd "${ROOT_DIR}" && rokit install); then
    if command -v rojo >/dev/null 2>&1; then
      success "Rojo installé via Rokit : $(rojo --version)"
      return 0
    fi
  fi

  warn "Rokit n'a pas pu fournir 'rojo'. Tentative de fallback via Cargo..."
  install_rojo_cargo
}

install_rojo_cargo() {
  if ! command -v cargo >/dev/null 2>&1; then
    error "Cargo introuvable pour le fallback."
    error "Installe Rust sur Arch Linux (sudo pacman -S rustup && rustup default stable) ou installe Rokit manuellement."
    exit 1
  fi

  info "Installation de rojo v${ROJO_VERSION} via cargo install..."
  cargo install rojo --version "${ROJO_VERSION}" --locked
  success "Rojo installé via Cargo : $(rojo --version)"
}

detect_vinegar_plugins_dirs() {
  local candidates=()
  local prefix_bases=(
    "${HOME}/.var/app/org.vinegarhq.Vinegar/data/vinegar/prefixes"
    "${HOME}/.local/share/vinegar/prefixes"
  )

  for base in "${prefix_bases[@]}"; do
    [[ -d "$base" ]] || continue
    for prefix_dir in "$base"/*; do
      [[ -d "${prefix_dir}/drive_c/users" ]] || continue
      for user_dir in "${prefix_dir}/drive_c/users"/*; do
        [[ -d "$user_dir" ]] || continue
        local user_name
        user_name="$(basename "$user_dir")"
        case "$user_name" in
          Public|Default|"Default User"|"All Users") continue ;;
        esac
        local roblox_local="${user_dir}/AppData/Local/Roblox"
        if [[ -d "$roblox_local" ]]; then
          candidates+=("${roblox_local}/Plugins")
        fi
      done
    done
  done

  if (( ${#candidates[@]} > 0 )); then
    printf '%s\n' "${candidates[@]}"
  fi
}

install_studio_plugin() {
  info "Recherche du dossier Plugins de Roblox Studio sous Vinegar..."

  local plugin_dirs=()
  while IFS= read -r dir; do
    [[ -n "$dir" ]] && plugin_dirs+=("$dir")
  done < <(detect_vinegar_plugins_dirs)

  if (( ${#plugin_dirs[@]} == 0 )); then
    warn "Aucun préfixe Roblox Studio (Vinegar) détecté automatiquement."
    cat <<EOF

Guide manuel pour installer le plugin Rojo ${ROJO_VERSION} sous Vinegar :
  1. Lance Roblox Studio au moins une fois via Vinegar afin de créer le préfixe Wine.
  2. Relance ce script : ./scripts/setup-arch-rojo.sh
  3. OU télécharge manuellement :
       ${ROJO_PLUGIN_URL}
     et place Rojo.rbxm dans :
       - Flatpak : ~/.var/app/org.vinegarhq.Vinegar/data/vinegar/prefixes/studio/drive_c/users/<USER>/AppData/Local/Roblox/Plugins/
       - Natif   : ~/.local/share/vinegar/prefixes/studio/drive_c/users/<USER>/AppData/Local/Roblox/Plugins/

EOF
    return 0
  fi

  local tmp_plugin
  tmp_plugin="$(mktemp --suffix=.rbxm)"
  trap 'rm -f "${tmp_plugin:-}"' RETURN

  info "Téléchargement de Rojo.rbxm (v${ROJO_VERSION})..."
  if ! curl -fsSL "${ROJO_PLUGIN_URL}" -o "${tmp_plugin}"; then
    warn "Impossible de télécharger Rojo.rbxm depuis GitHub (${ROJO_PLUGIN_URL})."
    warn "Tu peux l'installer directement depuis le Creator Store dans Roblox Studio (Rojo ${ROJO_VERSION})."
    return 0
  fi

  for plugins_dir in "${plugin_dirs[@]}"; do
    mkdir -p "${plugins_dir}"
    cp -f "${tmp_plugin}" "${plugins_dir}/Rojo.rbxm"
    success "Plugin Rojo installé dans : ${plugins_dir}/Rojo.rbxm"
  done
}

main() {
  info "Configuration de l'environnement ASTREIA (Arch Linux + Vinegar + Rojo)"
  check_dependencies
  install_rojo
  install_studio_plugin

  echo ""
  success "Configuration terminée !"
  info "Pour démarrer la synchronisation Rojo, lance : ./scripts/dev.sh"
  info "Assure-toi que ~/.rokit/bin est présent dans ton PATH shell (~/.bashrc ou ~/.zshrc)."
}

main "$@"
