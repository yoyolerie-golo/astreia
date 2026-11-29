"""
ASTREIA - export every hero model at once (World Phase 3)

    blender --background --factory-startup --python assets/blender/export_all.py

Writes to assets/blender/export/:
    AstreiaNet_T1_Osier.fbx, AstreiaNet_T2_Soie.fbx, AstreiaNet_T3_Aurore.fbx,
    AstreiaLantern.fbx, AstreiaTelescope.fbx, AstreiaCompanion.fbx
and a Workbench preview of each in export/previews/.
"""

import os
import sys
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import celestial_lantern  # noqa: E402
import companion_spirit  # noqa: E402
import net_of_light  # noqa: E402
import observatory_telescope  # noqa: E402

JOBS = [
    ("Filets à Lumière (3 niveaux)", net_of_light.main),
    ("Lanterne Céleste", celestial_lantern.build),
    ("Télescope de l'Observatoire", observatory_telescope.build),
    ("Esprit Compagnon", companion_spirit.build),
]


def main():
    failures = []
    for label, job in JOBS:
        print(f"[ASTREIA] === {label} ===")
        try:
            job()
        except Exception:  # keep exporting the others
            traceback.print_exc()
            failures.append(label)
    if failures:
        print("[ASTREIA] ÉCHECS : " + ", ".join(failures))
        sys.exit(1)
    print("[ASTREIA] Tous les modèles ont été exportés.")


if __name__ == "__main__":
    main()
