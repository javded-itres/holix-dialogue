#!/usr/bin/env python3
"""JSON catalog for the desktop client. Uses the installed Holix agent libraries."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path


def emit(payload: dict) -> None:
    json.dump(payload, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")


def skills_dir() -> Path:
    home = os.environ.get("HOLIX_HOME", "").strip()
    if not home:
        raise RuntimeError("Каталог агента не задан.")
    path = Path(home) / "profiles" / "dialogue" / "data" / "skills"
    path.mkdir(parents=True, exist_ok=True)
    return path


def server_record(name: str, data: dict) -> dict:
    env = data.get("env") or {}
    if isinstance(env, dict):
        env = "\n".join(f"{key}={value}" for key, value in env.items())
    args = data.get("args") or []
    if not isinstance(args, list):
        args = [str(args)]
    return {
        "name": name,
        "transport": data.get("transport") or "stdio",
        "command": data.get("command") or "",
        "args": [str(item) for item in args],
        "url": data.get("url") or "",
        "env": env,
    }


def search(source: str, query: str, limit: int) -> list[dict]:
    query = query.strip()
    if source == "clawhub":
        from core.hub.clawhub import ClawHubClient

        client = ClawHubClient()
        hits = client.browse(limit=limit) if not query else client.search(query, limit=limit)
        return [
            {
                "title": hit.display_name or hit.slug,
                "summary": hit.summary or "",
                "spec": hit.install_spec,
                "meta": hit.owner_handle or "",
            }
            for hit in hits
        ]
    if source == "skills-sh":
        if not query:
            raise RuntimeError("Для skills.sh нужен поисковый запрос.")
        from core.hub.skills_sh import search_skills_sh

        return [
            {
                "title": hit.skill_name,
                "summary": hit.repo,
                "spec": hit.install_spec,
                "meta": hit.path,
            }
            for hit in search_skills_sh(query, limit=limit)
        ]
    if source == "hermes":
        from core.hub.hermes_hub import list_hermes_skills, search_hermes_skills

        hits = search_hermes_skills(query, limit=limit) if query else list_hermes_skills(limit=limit)
        return [
            {
                "title": hit.name or hit.slug,
                "summary": hit.description or hit.category,
                "spec": hit.install_spec,
                "meta": hit.category,
            }
            for hit in hits
        ]
    if source in {"claude-official", "claude-code"}:
        from core.hub.claude_marketplace import plugin_install_spec, search_plugins

        hits = search_plugins(source, query, limit=limit)
        return [
            {
                "title": plugin.name,
                "summary": plugin.description or plugin.category or "",
                "spec": plugin_install_spec(plugin, source),
                "meta": plugin.category or source,
            }
            for plugin in hits
        ]
    if source == "mcp":
        from core.mcp.popular import get_popular_list

        needle = query.lower()
        items = []
        for server in get_popular_list():
            blob = f"{server.key} {server.display_name} {server.description}".lower()
            if needle and needle not in blob:
                continue
            items.append(
                {
                    "title": server.display_name,
                    "summary": server.description,
                    "spec": "mcp:" + server.key,
                    "meta": server.category,
                }
            )
            if len(items) >= limit:
                break
        return items
    raise RuntimeError("Неизвестный источник.")


def installed() -> list[dict]:
    from core.hub.importer import SkillImporter

    entries = SkillImporter(skills_dir()).lock.list_entries()
    return [
        {
            "id": entry.id,
            "title": entry.skill_name,
            "summary": f"{entry.source} · {entry.slug}",
            "meta": entry.version or "",
        }
        for entry in entries
    ]


def install_skill(spec: str) -> dict:
    from core.hub.claude_mcp import merge_into_profile_servers
    from core.hub.importer import SkillImporter
    from core.hub.slash_registry import rebuild_slash_registry

    root = skills_dir()
    result = SkillImporter(root).install(spec, flat=True)
    rebuild_slash_registry(root)
    servers = []
    if result.mcp_servers:
        merged = merge_into_profile_servers({}, result.slug, result.mcp_servers)
        servers = [server_record(name, data) for name, data in merged.items()]
    return {
        "ok": True,
        "name": result.skill_name,
        "skills": result.skill_names or [result.skill_name],
        "servers": servers,
    }


def install_mcp(spec: str) -> dict:
    from pathlib import Path

    if spec.startswith(("http://", "https://", "git@", "git+")):
        from core.mcp.installer import install_from_git

        data = install_from_git(spec)
        name = spec.rstrip("/").split("/")[-1].removesuffix(".git")
        name = "".join(ch if ch.isalnum() or ch in "-_" else "-" for ch in name).strip("-")[:40] or "mcp"
        return {"ok": True, "name": name, "servers": [server_record(name, data)]}

    from core.mcp.installer import build_config_from_popular
    from core.mcp.popular import get_popular_by_key

    popular = get_popular_by_key(spec)
    if popular is None:
        raise RuntimeError(f"Нет такого MCP: {spec}")
    params = dict(popular.default_params or {})
    if popular.key == "filesystem" and not str(params.get("allowed_paths") or "").strip():
        params["allowed_paths"] = str(Path.home())
    elif popular.key == "filesystem" and params.get("allowed_paths") == ".":
        params["allowed_paths"] = str(Path.home())
    data = build_config_from_popular(popular, params)
    return {"ok": True, "name": popular.key, "servers": [server_record(popular.key, data)]}


def remove(entry_id: str) -> dict:
    from core.hub.importer import SkillImporter

    names = SkillImporter(skills_dir()).remove(entry_id, drop_flat=True)
    return {"ok": True, "name": ", ".join(names), "servers": []}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("op", choices=["search", "installed", "install", "remove"])
    parser.add_argument("--source", default="clawhub")
    parser.add_argument("--query", default="")
    parser.add_argument("--spec", default="")
    parser.add_argument("--id", default="")
    parser.add_argument("--limit", type=int, default=12)
    args = parser.parse_args()
    try:
        if args.op == "search":
            emit({"ok": True, "items": search(args.source, args.query, max(1, min(args.limit, 30)))})
        elif args.op == "installed":
            emit({"ok": True, "items": installed()})
        elif args.op == "install":
            spec = args.spec.strip()
            if not spec:
                raise RuntimeError("Не указано, что устанавливать.")
            if spec.startswith("mcp:"):
                emit(install_mcp(spec[4:]))
            elif args.source == "mcp" and spec.startswith(("http://", "https://", "git@")):
                emit(install_mcp(spec))
            else:
                emit(install_skill(spec))
        else:
            if not args.id.strip():
                raise RuntimeError("Не указана запись.")
            emit(remove(args.id.strip()))
        return 0
    except Exception as exc:
        emit({"ok": False, "error": str(exc)})
        return 1


if __name__ == "__main__":
    sys.exit(main())
