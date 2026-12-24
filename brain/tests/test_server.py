import os
import subprocess
import sys
import unittest
import urllib.error
import urllib.request
from types import SimpleNamespace
from unittest.mock import AsyncMock

import anthropic
from fastapi.testclient import TestClient

from murmur.server import create_app

BODY = {"text": "um hello", "app": "Slack"}
AUTH = {"Authorization": "Bearer secret"}


def make_client(create: AsyncMock, retrieve: AsyncMock | None = None) -> TestClient:
    claude = SimpleNamespace(
        messages=SimpleNamespace(create=create), models=SimpleNamespace(retrieve=retrieve)
    )
    return TestClient(create_app(claude, "secret"))


class ServerTests(unittest.TestCase):
    def test_cleans_text(self):
        block = SimpleNamespace(type="text", text="Hello")
        create = AsyncMock(return_value=SimpleNamespace(content=[block], stop_reason="end_turn"))
        response = make_client(create).post("/clean", json=BODY, headers=AUTH)
        self.assertEqual((response.status_code, response.json()), (200, {"text": "Hello"}))

    def test_edits_text(self):
        block = SimpleNamespace(type="text", text="Bye")
        create = AsyncMock(return_value=SimpleNamespace(content=[block], stop_reason="end_turn"))
        body = {"text": "Goodbye", "instruction": "shorter", "app": "Slack"}
        response = make_client(create).post("/edit", json=body, headers=AUTH)
        self.assertEqual((response.status_code, response.json()), (200, {"text": "Bye"}))

    def test_refuses_callers_without_the_token(self):
        create = AsyncMock()
        for headers in ({}, {"Authorization": "Bearer wrong"}):
            for path in ("/clean", "/edit", "/warm"):
                response = make_client(create).post(path, json=BODY, headers=headers)
                self.assertEqual(response.status_code, 401)
        create.assert_not_called()

    def test_passes_on_why_cleanup_failed(self):
        create = AsyncMock(side_effect=anthropic.CredentialsError("expired"))
        response = make_client(create).post("/clean", json=BODY, headers=AUTH)
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {"detail": "Claude sign-in needed"})

    def test_warming_up_says_whether_claude_can_be_used(self):
        response = make_client(AsyncMock(), AsyncMock()).post("/warm", headers=AUTH)
        self.assertEqual(response.status_code, 204)
        for error, reason in (
            (anthropic.CredentialsError("expired"), "Claude sign-in needed"),
            (TypeError("Could not resolve authentication method"), "Claude sign-in needed"),
            (anthropic.APITimeoutError(None), "Claude took too long"),
        ):
            response = make_client(AsyncMock(), AsyncMock(side_effect=error)).post(
                "/warm", headers=AUTH
            )
            self.assertEqual(response.status_code, 503)
            self.assertEqual(response.json(), {"detail": reason})


class ProcessTests(unittest.TestCase):
    def test_serves_until_the_app_goes_away(self):
        process = subprocess.Popen(
            [sys.executable, "-c", "import murmur; murmur.main()"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            env={**os.environ, "MURMUR_TOKEN": "secret"},
        )
        self.addCleanup(process.kill)
        port = int(process.stdout.readline())
        with self.assertRaises(urllib.error.HTTPError) as caught:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/warm", data=b"", timeout=5)
        self.assertEqual(caught.exception.code, 401)
        caught.exception.close()
        process.stdin.close()
        self.assertEqual(process.wait(timeout=5), 0)
        process.stdout.close()
