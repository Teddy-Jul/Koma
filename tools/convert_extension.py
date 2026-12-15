#!/usr/bin/env python3
"""Convert index.min.json or selector definitions into a Koma extension pack JSON."""

import argparse
import json
import re
import sys
from pathlib import Path
from urllib.parse import urlparse


def derive_id(base_url: str) -> str:
    host = urlparse(base_url).netloc or "source"
    clean = re.sub(r"[^a-zA-Z0-9]+", "_", host).strip("_")
    return f"ext_{clean}"


def convert_index_min(items: list, repo_base: str = "") -> list[dict]:
    out = []
    seen = set()
    clean_repo = repo_base.rstrip("/")
    for entry in items:
        if not isinstance(entry, dict):
            continue
        pkg = str(entry.get("pkg") or "").strip()
        version = str(entry.get("version") or "1.0.0").strip()
        nsfw = bool(entry.get("nsfw"))
        icon_url = f"{clean_repo}/icon/{pkg}.png" if clean_repo and pkg else None
        for src in entry.get("sources") or []:
            if not isinstance(src, dict):
                continue
            name = str(src.get("name") or "").strip()
            base_url = str(src.get("baseUrl") or src.get("base_url") or "").strip().rstrip("/")
            lang = str(src.get("lang") or entry.get("lang") or "en").strip().lower()
            src_id = str(src.get("id") or "").strip()
            if not name or not base_url:
                continue
            ext_id = f"ext_{src_id}" if src_id else derive_id(base_url)
            if ext_id in seen:
                continue
            seen.add(ext_id)
            item = {
                "id": ext_id,
                "name": name,
                "base_url": base_url,
                "langs": [lang or "en"],
                "version": version,
                "nsfw": nsfw,
                "preset": "generic",
            }
            if icon_url:
                item["icon_url"] = icon_url
            out.append(item)
    return out


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Convert index.min.json into a Koma extension pack JSON."
    )
    parser.add_argument("input", help="Path to input JSON file")
    parser.add_argument("-o", "--output", help="Path to output Koma extension JSON")
    parser.add_argument(
        "--repo-base",
        default="",
        help="Optional repository base URL for icon resolution",
    )
    args = parser.parse_args()

    raw = Path(args.input).read_text(encoding="utf-8")
    data = json.loads(raw)
    if not isinstance(data, list):
        print("Input JSON must be a list of repository entries.", file=sys.stderr)
        return 1

    pack = {"extensions": convert_index_min(data, repo_base=args.repo_base)}
    rendered = json.dumps(pack, indent=2, ensure_ascii=False)
    if args.output:
        Path(args.output).write_text(rendered + "\n", encoding="utf-8")
        print(f"Wrote {len(pack['extensions'])} extensions to {args.output}")
    else:
        print(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
