"""Unit tests for KasaMac/Python Files/kasa_cli.py."""

from __future__ import annotations

import importlib.util
import io
import json
import os
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

CLI_PATH = Path(__file__).resolve().parent.parent / "KasaMac" / "Python Files" / "kasa_cli.py"


def load_cli_module():
    spec = importlib.util.spec_from_file_location("kasa_cli", CLI_PATH)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class FakePlug:
    def __init__(self, alias: str, model: str = "EP10", is_on: bool = False, children=None):
        self.alias = alias
        self.model = model
        self.is_on = is_on
        self.children = children or []
        self.updated = False
        self.disconnected = False

    async def update(self):
        self.updated = True

    async def turn_on(self):
        self.is_on = True

    async def turn_off(self):
        self.is_on = False

    async def disconnect(self):
        self.disconnected = True


class AuthFailPlug(FakePlug):
    async def update(self):
        raise RuntimeError("Authentication error: invalid credentials")


class KasaCLITests(unittest.TestCase):
    def setUp(self):
        self.cli = load_cli_module()

    def _run_main(self, argv: list[str], env: dict[str, str] | None = None):
        buf = io.StringIO()
        patch_env = patch.dict(os.environ, env or {}, clear=False)
        with patch_env, redirect_stdout(buf):
            code = self.cli.main(argv)
        return code, json.loads(buf.getvalue())

    def test_discover_single_and_strip_and_auth_error(self):
        lamp = FakePlug("Floor Lamp", model="HS103", is_on=False)
        strip = FakePlug(
            "Desk Strip",
            model="KP303",
            children=[
                FakePlug("Mac Charger", model="KP303", is_on=True),
                FakePlug("Monitor", model="KP303", is_on=False),
            ],
        )
        locked = AuthFailPlug("Bedroom Plug", model="EP25")

        discover_mock = AsyncMock(
            return_value={
                "192.168.1.10": lamp,
                "192.168.1.20": strip,
                "192.168.1.30": locked,
            }
        )

        with patch.object(self.cli.Discover, "discover", discover_mock):
            code, payload = self._run_main(["discover", "--timeout", "3", "--target", "192.168.1.255"])

        self.assertEqual(code, 0)
        self.assertTrue(payload["ok"])
        plugs = payload["plugs"]
        self.assertEqual(len(plugs), 4)
        self.assertEqual([p["name"] for p in plugs], ["Bedroom Plug", "Floor Lamp", "Mac Charger", "Monitor"])

        by_id = {p["id"]: p for p in plugs}
        self.assertTrue(by_id["192.168.1.30"]["auth_error"])
        self.assertFalse(by_id["192.168.1.10"]["is_on"])
        self.assertTrue(by_id["192.168.1.20#0"]["is_on"])
        self.assertEqual(by_id["192.168.1.20#0"]["child_index"], 0)
        self.assertEqual(by_id["192.168.1.20#1"]["child_index"], 1)

        self.assertTrue(lamp.disconnected)
        self.assertTrue(strip.disconnected)
        self.assertTrue(locked.disconnected)
        discover_mock.assert_awaited_once_with(
            discovery_timeout=3,
            timeout=3,
            target="192.168.1.255",
        )

    def test_set_state_on_and_off_with_credentials_env(self):
        plug = FakePlug("Mac Charger", model="EP10", is_on=False)
        single_mock = AsyncMock(return_value=plug)

        with patch.object(self.cli.Discover, "discover_single", single_mock):
            code, payload = self._run_main(
                ["set", "--host", "192.168.1.42", "--state", "on"],
                env={"KASA_USERNAME": "user@example.com", "KASA_PASSWORD": "secret"},
            )

        self.assertEqual(code, 0)
        self.assertTrue(payload["ok"])
        self.assertTrue(payload["plug"]["is_on"])
        self.assertEqual(payload["plug"]["id"], "192.168.1.42")
        self.assertTrue(plug.disconnected)
        single_mock.assert_awaited_once_with(
            "192.168.1.42",
            discovery_timeout=5,
            timeout=5,
            username="user@example.com",
            password="secret",
        )

    def test_set_child_outlet_state(self):
        child0 = FakePlug("Outlet 1", is_on=True)
        child1 = FakePlug("Outlet 2", is_on=True)
        strip = FakePlug("Strip", model="KP303", children=[child0, child1])
        single_mock = AsyncMock(return_value=strip)

        with patch.object(self.cli.Discover, "discover_single", single_mock):
            code, payload = self._run_main(
                ["set", "--host", "192.168.1.20", "--state", "off", "--child-index", "1"]
            )

        self.assertEqual(code, 0)
        self.assertTrue(payload["ok"])
        self.assertFalse(payload["plug"]["is_on"])
        self.assertEqual(payload["plug"]["id"], "192.168.1.20#1")
        self.assertTrue(child0.is_on)
        self.assertFalse(child1.is_on)
        self.assertTrue(strip.disconnected)

    def test_discover_single_returning_none_yields_clean_json_error(self):
        single_mock = AsyncMock(return_value=None)

        with patch.object(self.cli.Discover, "discover_single", single_mock):
            code, payload = self._run_main(["status", "--host", "192.168.1.99"])

        self.assertEqual(code, 1)
        self.assertFalse(payload["ok"])
        self.assertIn("192.168.1.99", payload["error"])


if __name__ == "__main__":
    unittest.main()
