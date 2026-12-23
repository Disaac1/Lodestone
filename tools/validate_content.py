#!/usr/bin/env python3
"""
Wayfinder / Lodestone Content Validator
=======================================
Validates game manifests (launch.json, guided_setup.json, icon.png),
tool definitions, roms.json, and custom_worlds_registry.json.

Usage:
    py tools/validate_content.py
    py tools/validate_content.py --strict   # Treat warnings as errors
"""

import argparse
import json
import sys
from pathlib import Path

WORKSPACE_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = WORKSPACE_ROOT / "backend" / "data"
GAMES_DIR = DATA_DIR / "games"
TOOLS_DIR = DATA_DIR / "tools"
ROMS_JSON = DATA_DIR / "roms.json"
REGISTRY_JSON = DATA_DIR / "custom_worlds_registry.json"

VALID_LAUNCH_MODES = {"ap_client", "direct", "mod_injector", "patch_rom", "native_cli"}


def load_json(path: Path, errors: list[str]):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        errors.append(f"{path.relative_to(WORKSPACE_ROOT)}: Invalid JSON ({exc})")
        return None


def validate_games(errors: list[str], warnings: list[str]) -> int:
    if not GAMES_DIR.is_dir():
        errors.append("Missing backend/data/games directory")
        return 0

    count = 0
    for game_dir in sorted(p for p in GAMES_DIR.iterdir() if p.is_dir()):
        count += 1
        slug = game_dir.name
        launch_path = game_dir / "launch.json"
        guided_path = game_dir / "guided_setup.json"
        icon_exists = any((game_dir / f"icon.{ext}").exists() for ext in ("png", "jpg", "webp"))

        if not launch_path.exists():
            errors.append(f"games/{slug}: missing launch.json")
        else:
            launch = load_json(launch_path, errors)
            if isinstance(launch, dict):
                if not launch.get("game_name"):
                    errors.append(f"games/{slug}/launch.json: missing 'game_name'")
                mode = launch.get("launch_mode")
                if mode not in VALID_LAUNCH_MODES:
                    warnings.append(f"games/{slug}/launch.json: unexpected launch_mode '{mode}'")
                for i, pkg in enumerate(launch.get("packages", [])):
                    if isinstance(pkg, dict) and not pkg.get("download_url"):
                        warnings.append(f"games/{slug}/launch.json: packages[{i}] missing download_url")

        if not icon_exists:
            warnings.append(f"games/{slug}: missing icon.png/jpg/webp")

        if not guided_path.exists():
            warnings.append(f"games/{slug}: missing guided_setup.json")
        else:
            guided = load_json(guided_path, errors)
            if isinstance(guided, dict):
                if not guided.get("game_title"):
                    errors.append(f"games/{slug}/guided_setup.json: missing 'game_title'")
                defaults = guided.get("default_config", {})
                if not isinstance(defaults, dict):
                    errors.append(f"games/{slug}/guided_setup.json: 'default_config' must be an object")
                    defaults = {}
                steps = guided.get("steps", [])
                if not isinstance(steps, list) or not steps:
                    errors.append(f"games/{slug}/guided_setup.json: 'steps' must be a non-empty list")
                else:
                    for step in steps:
                        if not isinstance(step, dict):
                            continue
                        for ctrl in step.get("controls", []):
                            if not isinstance(ctrl, dict):
                                continue
                            c_type = ctrl.get("type", "")
                            if c_type in ("separator", "preset_grid"):
                                continue
                            if ctrl.get("ui_only") is True:
                                continue
                            opt_key = ctrl.get("option_key", "")
                            if not opt_key:
                                warnings.append(f"games/{slug}/guided_setup.json: step {step.get('num')} {c_type} missing option_key")
                            elif defaults and opt_key not in defaults:
                                warnings.append(
                                    f"games/{slug}/guided_setup.json: option_key '{opt_key}' not in default_config (mark ui_only: true if helper control)"
                                )
    return count


def validate_tools(errors: list[str], warnings: list[str]) -> int:
    if not TOOLS_DIR.is_dir():
        warnings.append("Missing backend/data/tools directory")
        return 0
    count = 0
    for tool_path in sorted(TOOLS_DIR.glob("*.json")):
        count += 1
        data = load_json(tool_path, errors)
        if isinstance(data, dict):
            for req in ("name", "executable"):
                if not data.get(req):
                    errors.append(f"tools/{tool_path.name}: missing '{req}'")
    return count


def validate_catalogs(errors: list[str], warnings: list[str]) -> None:
    if ROMS_JSON.exists():
        data = load_json(ROMS_JSON, errors)
        if not isinstance(data, dict):
            errors.append("roms.json: root must be an object")
    else:
        warnings.append("Missing backend/data/roms.json")

    if REGISTRY_JSON.exists():
        data = load_json(REGISTRY_JSON, errors)
        if isinstance(data, dict):
            for key, item in data.items():
                if not isinstance(item, dict):
                    errors.append(f"custom_worlds_registry.json: entry '{key}' must be an object")
                    continue
                for req in ("game", "filename", "download_url"):
                    if not item.get(req):
                        errors.append(f"custom_worlds_registry.json: entry '{key}' missing '{req}'")
        else:
            errors.append("custom_worlds_registry.json: root must be an object")


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Wayfinder/Lodestone content manifests")
    parser.add_argument("--strict", action="store_true", help="Fail on warnings as well as errors")
    args = parser.parse_args()

    errors: list[str] = []
    warnings: list[str] = []

    games_count = validate_games(errors, warnings)
    tools_count = validate_tools(errors, warnings)
    validate_catalogs(errors, warnings)

    print(f"Validated {games_count} game(s), {tools_count} tool(s), and catalog registries.")
    if warnings:
        print(f"\nWarnings ({len(warnings)}):")
        for w in warnings:
            print(f"  [WARN] {w}")
    if errors:
        print(f"\nErrors ({len(errors)}):")
        for e in errors:
            print(f"  [ERR]  {e}")
        return 1
    if args.strict and warnings:
        return 1
    print("\nContent validation OK.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
