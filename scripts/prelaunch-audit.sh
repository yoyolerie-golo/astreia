#!/usr/bin/env bash
# ASTREIA - Pre-Launch Verification & Configuration Audit
# Usage:
#   ./scripts/prelaunch-audit.sh          # Verifies build, remotes, syntax & prints remaining launch TODOs
#   ./scripts/prelaunch-audit.sh --strict # Also exits non-zero if any Robux ID, GroupId or SoundId is still empty

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

STRICT_MODE=0
if [[ "${1:-}" == "--strict" ]]; then
	STRICT_MODE=1
fi

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

HARD_ERRORS=0
LAUNCH_TODOS=0

pass() { printf "${GREEN}[OK]${NC} %s\n" "$1"; }
warn() { printf "${YELLOW}[TODO]${NC} %s\n" "$1"; LAUNCH_TODOS=$((LAUNCH_TODOS + 1)); }
fail() { printf "${RED}[ERREUR]${NC} %s\n" "$1"; HARD_ERRORS=$((HARD_ERRORS + 1)); }
section() { printf "\n${BOLD}${CYAN}=== %s ===${NC}\n" "$1"; }

printf "${BOLD}ASTREIA — Audit Pré-Lancement${NC} (%s)\n" "$PROJECT_ROOT"

# 1. JSON validation
section "1. Validation de default.project.json"
if python3 -m json.tool default.project.json >/dev/null 2>&1; then
	pass "default.project.json est un JSON valide"
else
	fail "default.project.json contient une erreur de syntaxe JSON"
fi

# 2. Rojo build
section "2. Compilation Rojo (build/ASTREIA.rbxl)"
if ./scripts/build.sh >/dev/null 2>&1 && [[ -s "build/ASTREIA.rbxl" ]]; then
	BUILD_SIZE="$(du -h build/ASTREIA.rbxl | cut -f1)"
	pass "Build Rojo réussi (0 erreur) -> build/ASTREIA.rbxl ($BUILD_SIZE)"
else
	fail "Le build Rojo (./scripts/build.sh) a échoué"
fi

# 3. Remotes wiring & NetworkContract coverage
section "3. Audit des Remotes & NetworkContract.md"
REMOTE_REPORT="$(python3 - <<'PY'
import json, pathlib

project = json.loads(pathlib.Path("default.project.json").read_text(encoding="utf-8"))
remotes = project["tree"]["ReplicatedStorage"]["Remotes"]
remote_names = [k for k in remotes.keys() if not k.startswith("$")]
fn_count = sum(1 for k in remote_names if remotes[k].get("$className") == "RemoteFunction")
ev_count = sum(1 for k in remote_names if remotes[k].get("$className") == "RemoteEvent")

server_blob = "\n".join(
    p.read_text(encoding="utf-8", errors="ignore")
    for p in sorted(pathlib.Path("src/server").rglob("*.luau"))
)
client_blob = "\n".join(
    p.read_text(encoding="utf-8", errors="ignore")
    for p in sorted(pathlib.Path("src/client").rglob("*.luau"))
)
contract_blob = pathlib.Path("src/shared/NetworkContract.md").read_text(encoding="utf-8")

missing_server = [r for r in remote_names if f'"{r}"' not in server_blob]
missing_client = [r for r in remote_names if f'"{r}"' not in client_blob]
missing_contract = [r for r in remote_names if r not in contract_blob]

print(f"TOTAL={len(remote_names)} FN={fn_count} EV={ev_count}")
print("MISSING_SERVER=" + ",".join(missing_server))
print("MISSING_CLIENT=" + ",".join(missing_client))
print("MISSING_CONTRACT=" + ",".join(missing_contract))
PY
)"

eval "$REMOTE_REPORT"
pass "$TOTAL remotes déclarés ($FN RemoteFunctions + $EV RemoteEvents)"

if [[ -z "$MISSING_SERVER" ]]; then
	pass "Tous les $TOTAL remotes sont branchés dans src/server/"
else
	fail "Remotes non référencés dans src/server/ : $MISSING_SERVER"
fi

if [[ -z "$MISSING_CLIENT" ]]; then
	pass "Tous les $TOTAL remotes sont branchés dans src/client/"
else
	fail "Remotes non référencés dans src/client/ : $MISSING_CLIENT"
fi

if [[ -z "$MISSING_CONTRACT" ]]; then
	pass "Tous les $TOTAL remotes sont documentés dans src/shared/NetworkContract.md"
else
	fail "Remotes absents de src/shared/NetworkContract.md : $MISSING_CONTRACT"
fi

# 4. Luau syntax & Gotham glyph safety checks
section "4. Sécurité Luau (casts chaînés & glyphes Gotham)"
LUAU_CHECK="$(python3 - <<'PY'
import pathlib, re

bad_casts = []
bad_glyphs = []
glyph_re = re.compile(r"[✦✧★☆☄✨🔥⭐]")
cast_re = re.compile(r"::[^(),;\n]+::")

def strip_luau_comments(source: str) -> str:
    """Strip Luau line (--...) and block (--[=*[...]=*]) comments while preserving newlines and string literals."""
    out = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        # Quoted / interpolated string literal
        if ch in ('"', "'", "`"):
            quote = ch
            out.append(ch)
            i += 1
            while i < n:
                c = source[i]
                out.append(c)
                i += 1
                if c == "\\" and i < n:
                    out.append(source[i])
                    i += 1
                elif c == quote:
                    break
            continue
        # Long string literal [=*[ ... ]=*]
        if ch == "[":
            m = re.match(r"\[(=*)\[", source[i:])
            if m:
                eqs = m.group(1)
                close_tok = "]" + eqs + "]"
                end_idx = source.find(close_tok, i + len(m.group(0)))
                if end_idx == -1:
                    out.append(source[i:])
                    break
                end_idx += len(close_tok)
                out.append(source[i:end_idx])
                i = end_idx
                continue
        # Comment (block or single-line)
        if ch == "-" and i + 1 < n and source[i + 1] == "-":
            m = re.match(r"--\[(=*)\[", source[i:])
            if m:
                eqs = m.group(1)
                close_tok = "]" + eqs + "]"
                end_idx = source.find(close_tok, i + len(m.group(0)))
                if end_idx == -1:
                    comment_slice = source[i:]
                    out.append("\n" * comment_slice.count("\n"))
                    break
                end_idx += len(close_tok)
                comment_slice = source[i:end_idx]
                out.append("\n" * comment_slice.count("\n"))
                i = end_idx
                continue
            # Single-line comment
            nl = source.find("\n", i + 2)
            if nl == -1:
                break
            out.append("\n")
            i = nl + 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)

for folder in ("src/server", "src/shared", "src/client", "src/world"):
    root = pathlib.Path(folder)
    if not root.exists():
        continue
    for path in sorted(root.rglob("*.luau")):
        cleaned = strip_luau_comments(path.read_text(encoding="utf-8", errors="ignore"))
        for idx, code in enumerate(cleaned.splitlines(), start=1):
            if cast_re.search(code):
                bad_casts.append(f"{path}:{idx}")
            if glyph_re.search(code):
                bad_glyphs.append(f"{path}:{idx}")

print("BAD_CASTS=" + ",".join(bad_casts))
print("BAD_GLYPHS=" + ",".join(bad_glyphs))
PY
)"

eval "$LUAU_CHECK"
if [[ -z "$BAD_CASTS" ]]; then
	pass "0 cast chaîné non parenthésé (:: ... ::) dans src/"
else
	fail "Casts chaînés non parenthésés détectés : $BAD_CASTS"
fi

if [[ -z "$BAD_GLYPHS" ]]; then
	pass "0 glyphe Unicode exotique (boîtes Gotham) hors commentaires dans tout src/ (server, shared, client, world)"
else
	fail "Glyphes Unicode exotiques détectés : $BAD_GLYPHS"
fi

# 5. Pre-launch IDs & Assets Audit
section "5. IDs & Assets à remplir avant publication"
python3 - <<'PY' > /tmp/astreia_prelaunch_items.txt
import pathlib, re

config_text = pathlib.Path("src/shared/Config.luau").read_text(encoding="utf-8")

# Gamepasses with AssetId = 0
for m in re.finditer(r'Key\s*=\s*"([^"]+)"\s*,\s*\n\s*AssetId\s*=\s*(\d+)', config_text):
    key, asset_id = m.group(1), int(m.group(2))
    if asset_id == 0:
        print(f"TODO|Gamepass non configuré (AssetId = 0) : Config.Gamepasses.{key}")

# DevProducts with ProductId = 0
for m in re.finditer(r'Key\s*=\s*"([^"]+)"\s*,\s*\n\s*ProductId\s*=\s*(\d+)', config_text):
    key, prod_id = m.group(1), int(m.group(2))
    if prod_id == 0:
        print(f"TODO|DevProduct non configuré (ProductId = 0) : Config.DevProducts.{key}")

# Badges with BadgeId = 0
for m in re.finditer(r'Key\s*=\s*"([^"]+)"\s*,\s*\n\s*BadgeId\s*=\s*(\d+)', config_text):
    key, badge_id = m.group(1), int(m.group(2))
    if badge_id == 0:
        print(f"TODO|Badge Roblox non configuré (BadgeId = 0) : Config.Badges.{key}")

# GroupId
m_group = re.search(r'RobloxGroupId\s*=\s*(\d+)', config_text)
if m_group and int(m_group.group(1)) == 0:
    print("TODO|Groupe Roblox non configuré : Config.Launch.RobloxGroupId = 0")
else:
    print(f"OK|Groupe Roblox configuré : {m_group.group(1) if m_group else 'N/A'}")

# AdminUserIds
m_admins = re.search(r'^local\s+AdminUserIds\s*:\s*\{\s*number\s*\}\s*=\s*\{([^}]*)\}', config_text, re.MULTILINE)
if m_admins and m_admins.group(1).strip() == "":
    print("INFO|Config.AdminUserIds = {} (Studio + game.CreatorId sont déjà autorisés automatiquement)")
else:
    print("OK|Config.AdminUserIds contient des UserIds supplémentaires")

# SoundIds.luau (read-only audit)
sound_path = pathlib.Path("src/client/Modules/SoundIds.luau")
if sound_path.exists():
    sound_text = sound_path.read_text(encoding="utf-8")
    current_group = ""
    empty_sounds = []
    for line in sound_text.splitlines():
        gm = re.match(r'^\s*(\w+)\s*=\s*\{\s*$', line)
        if gm and gm.group(1) != "SoundIds":
            current_group = gm.group(1)
            continue
        sm = re.match(r'^\s*(\w+)\s*=\s*""', line)
        if sm and current_group:
            empty_sounds.append(f"{current_group}.{sm.group(1)}")
    if empty_sounds:
        print(f"TODO|{len(empty_sounds)} slots audio vides dans src/client/Modules/SoundIds.luau : {', '.join(empty_sounds)}")
    else:
        print("OK|Tous les slots audio de SoundIds.luau sont remplis")

# Blender FBX count
fbx_files = sorted(pathlib.Path("assets/blender/export").glob("*.fbx"))
print(f"INFO|{len(fbx_files)} modèles Blender .fbx prêts pour Bulk Import : {', '.join(p.name for p in fbx_files)}")
PY

while IFS='|' read -r level msg; do
	case "$level" in
		OK) pass "$msg" ;;
		TODO) warn "$msg" ;;
		INFO) printf "${CYAN}[INFO]${NC} %s\n" "$msg" ;;
	esac
done < /tmp/astreia_prelaunch_items.txt
rm -f /tmp/astreia_prelaunch_items.txt

# 6. Summary
section "Résumé Final"
if [[ "$HARD_ERRORS" -gt 0 ]]; then
	printf "${RED}${BOLD}ECHEC : %d erreur(s) bloquante(s) détectée(s).${NC}\n" "$HARD_ERRORS"
	exit 1
fi

if [[ "$STRICT_MODE" -eq 1 && "$LAUNCH_TODOS" -gt 0 ]]; then
	printf "${YELLOW}${BOLD}MODE STRICT : 0 erreur technique, mais %d élément(s) de configuration reste(nt) à remplir avant publication.${NC}\n" "$LAUNCH_TODOS"
	exit 2
fi

printf "${GREEN}${BOLD}PRET POUR STUDIO / BUILD : 0 erreur technique${NC} (%d point(s) de configuration IDs/Audio listés ci-dessus avant publication finale).\n" "$LAUNCH_TODOS"
exit 0
