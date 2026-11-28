#!/usr/bin/env python3
"""JSON CLI bridge for controlling TP-Link Kasa/Tapo smart plugs via python-kasa.

Credentials are read from the KASA_USERNAME and KASA_PASSWORD environment
variables (optional; only required for newer KLAP/Tapo firmware).
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import sys
from typing import Any

try:
    from kasa import Discover
except ImportError as exc:
    print(
        json.dumps(
            {
                "ok": False,
                "error": (
                    "python-kasa is not installed in this Python environment. "
                    "Run ./scripts/setup_python.sh or `pip install python-kasa`."
                ),
                "code": "missing_dependency",
                "details": str(exc),
            }
        )
    )
    sys.exit(2)


def _auth_kwargs() -> dict[str, Any]:
    username = os.environ.get("KASA_USERNAME", "").strip()
    password = os.environ.get("KASA_PASSWORD", "")
    if username and password:
        return {"username": username, "password": password}
    return {}


def _serialize_device(
    host: str,
    dev: Any,
    *,
    auth_error: bool = False,
    error_message: str | None = None,
) -> list[dict[str, Any]]:
    """Serialize a discovered kasa Device (expanding multi-outlet strips)."""
    model = getattr(dev, "model", None)
    children = list(getattr(dev, "children", None) or [])

    if children and not auth_error:
        plugs: list[dict[str, Any]] = []
        parent_alias = getattr(dev, "alias", None) or host
        for idx, child in enumerate(children):
            child_alias = getattr(child, "alias", None) or f"{parent_alias} #{idx + 1}"
            plugs.append(
                {
                    "id": f"{host}#{idx}",
                    "name": child_alias,
                    "address": host,
                    "model": model,
                    "is_on": bool(getattr(child, "is_on", False)),
                    "child_index": idx,
                    "auth_error": False,
                    "error": None,
                }
            )
        return plugs

    alias = getattr(dev, "alias", None) or host
    is_on = False
    if not auth_error:
        try:
            is_on = bool(getattr(dev, "is_on", False))
        except Exception:
            is_on = False

    return [
        {
            "id": host,
            "name": alias,
            "address": host,
            "model": model,
            "is_on": is_on,
            "child_index": None,
            "auth_error": auth_error,
            "error": error_message,
        }
    ]


async def _safe_disconnect(dev: Any) -> None:
    disconnect = getattr(dev, "disconnect", None)
    if callable(disconnect):
        try:
            await disconnect()
        except Exception:
            pass


async def _update_single_discovered(host: str, dev: Any) -> list[dict[str, Any]]:
    try:
        await dev.update()
        return _serialize_device(host, dev)
    except Exception as exc:
        exc_name = type(exc).__name__
        is_auth = "Auth" in exc_name or "credential" in str(exc).lower()
        return _serialize_device(
            host,
            dev,
            auth_error=is_auth,
            error_message=str(exc),
        )
    finally:
        await _safe_disconnect(dev)


async def cmd_discover(timeout: int, target: str | None) -> dict[str, Any]:
    kwargs: dict[str, Any] = {
        "discovery_timeout": timeout,
        "timeout": timeout,
        **_auth_kwargs(),
    }
    if target:
        kwargs["target"] = target

    found = await Discover.discover(**kwargs)
    if not found:
        return {"ok": True, "plugs": []}

    tasks = [_update_single_discovered(host, dev) for host, dev in found.items()]
    nested = await asyncio.gather(*tasks)
    plugs = [plug for group in nested for plug in group]
    plugs.sort(key=lambda p: (p["name"].lower(), p["address"], p["child_index"] or 0))
    return {"ok": True, "plugs": plugs}


async def _connect_target(
    host: str,
    timeout: int,
    child_index: int | None,
) -> tuple[Any, Any]:
    kwargs: dict[str, Any] = {
        "discovery_timeout": timeout,
        "timeout": timeout,
        **_auth_kwargs(),
    }
    dev = await Discover.discover_single(host, **kwargs)
    if dev is None:
        raise RuntimeError(f"Could not find or connect to Kasa device at {host}")
    await dev.update()

    target_dev = dev
    if child_index is not None:
        children = list(getattr(dev, "children", None) or [])
        if child_index < 0 or child_index >= len(children):
            await _safe_disconnect(dev)
            raise ValueError(
                f"Child outlet index {child_index} out of range for device {host}"
            )
        target_dev = children[child_index]

    return dev, target_dev


def _serialize_single_target(
    host: str,
    root_dev: Any,
    target_dev: Any,
    child_index: int | None,
) -> dict[str, Any]:
    model = getattr(root_dev, "model", None)
    if child_index is not None:
        parent_alias = getattr(root_dev, "alias", None) or host
        name = getattr(target_dev, "alias", None) or f"{parent_alias} #{child_index + 1}"
        plug_id = f"{host}#{child_index}"
    else:
        name = getattr(target_dev, "alias", None) or host
        plug_id = host

    return {
        "id": plug_id,
        "name": name,
        "address": host,
        "model": model,
        "is_on": bool(getattr(target_dev, "is_on", False)),
        "child_index": child_index,
        "auth_error": False,
        "error": None,
    }


async def cmd_set(
    host: str,
    state: str,
    timeout: int,
    child_index: int | None,
) -> dict[str, Any]:
    root_dev, target_dev = await _connect_target(host, timeout, child_index)
    try:
        if state == "on":
            await target_dev.turn_on()
        else:
            await target_dev.turn_off()
        await root_dev.update()
        if child_index is not None:
            target_dev = root_dev.children[child_index]
        return {
            "ok": True,
            "plug": _serialize_single_target(host, root_dev, target_dev, child_index),
        }
    finally:
        await _safe_disconnect(root_dev)


async def cmd_status(
    host: str,
    timeout: int,
    child_index: int | None,
) -> dict[str, Any]:
    root_dev, target_dev = await _connect_target(host, timeout, child_index)
    try:
        return {
            "ok": True,
            "plug": _serialize_single_target(host, root_dev, target_dev, child_index),
        }
    finally:
        await _safe_disconnect(root_dev)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="KasaMac python-kasa CLI bridge")
    subparsers = parser.add_subparsers(dest="command", required=True)

    discover_p = subparsers.add_parser("discover", help="Discover plugs on LAN")
    discover_p.add_argument("--timeout", type=int, default=4)
    discover_p.add_argument("--target", type=str, default=None)

    set_p = subparsers.add_parser("set", help="Turn a plug on or off")
    set_p.add_argument("--host", required=True)
    set_p.add_argument("--state", choices=["on", "off"], required=True)
    set_p.add_argument("--timeout", type=int, default=5)
    set_p.add_argument("--child-index", type=int, default=None)

    status_p = subparsers.add_parser("status", help="Query a single plug's state")
    status_p.add_argument("--host", required=True)
    status_p.add_argument("--timeout", type=int, default=5)
    status_p.add_argument("--child-index", type=int, default=None)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    try:
        if args.command == "discover":
            result = asyncio.run(cmd_discover(args.timeout, args.target))
        elif args.command == "set":
            result = asyncio.run(
                cmd_set(args.host, args.state, args.timeout, args.child_index)
            )
        elif args.command == "status":
            result = asyncio.run(
                cmd_status(args.host, args.timeout, args.child_index)
            )
        else:
            raise ValueError(f"Unknown command: {args.command}")
    except Exception as exc:
        print(
            json.dumps(
                {
                    "ok": False,
                    "error": str(exc) or type(exc).__name__,
                    "code": type(exc).__name__,
                }
            )
        )
        return 1

    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
