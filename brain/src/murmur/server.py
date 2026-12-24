"""The local service the Mac app talks to. Only this Mac, and only that app, can reach it."""

import hmac
import os
import socket
import sys
import threading

import anthropic
import httpx2
import uvicorn
from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from murmur import cleanup
from murmur.claude import ClaudeFailed, explained
from murmur.cleanup import Style, clean
from murmur.edit import edit


class CleanRequest(BaseModel):
    text: str
    app: str
    words: list[str] = []
    style: Style = "automatic"


class EditRequest(BaseModel):
    text: str
    instruction: str
    app: str
    words: list[str] = []


class TextResponse(BaseModel):
    text: str


def create_app(client: anthropic.AsyncAnthropic, token: str) -> FastAPI:
    # Without the token, any program or web page on this Mac could spend the user's Claude credit.
    def check_token(authorization: str = Header(default="")) -> None:
        if not hmac.compare_digest(authorization.encode(), f"Bearer {token}".encode()):
            raise HTTPException(401)

    app = FastAPI(
        dependencies=[Depends(check_token)], docs_url=None, redoc_url=None, openapi_url=None
    )

    @app.exception_handler(ClaudeFailed)
    async def explain(_: Request, error: ClaudeFailed) -> JSONResponse:
        return JSONResponse({"detail": str(error)}, status_code=503)

    @app.post("/clean")
    async def clean_text(request: CleanRequest) -> TextResponse:
        text = await clean(client, request.text, request.app, request.words, request.style)
        return TextResponse(text=text)

    @app.post("/edit")
    async def edit_text(request: EditRequest) -> TextResponse:
        text = await edit(client, request.text, request.instruction, request.app, request.words)
        return TextResponse(text=text)

    @app.post("/warm", status_code=204)
    async def warm() -> None:
        """Opens the connection to Claude while the user is still speaking. Costs nothing.

        Fails if Claude can't be used, which is how Settings knows.
        """
        with explained():
            # A dead connection gives no answer. Give up on it soon, then retry on a new one.
            await client.models.retrieve(cleanup.SETTINGS["model"], timeout=2)

    return app


def run() -> None:
    """Serves on a free port, prints it, and stops when the Mac app goes away."""
    client = anthropic.AsyncAnthropic(
        max_retries=1,
        http_client=anthropic.DefaultAsyncHttpxClient(
            # The default of 5 seconds would drop the connection during a long dictation.
            limits=httpx2.Limits(max_keepalive_connections=5, keepalive_expiry=300)
        ),
    )
    app = create_app(client, os.environ["MURMUR_TOKEN"])
    server = uvicorn.Server(
        uvicorn.Config(app, log_level="warning", access_log=False, timeout_graceful_shutdown=2)
    )

    listener = socket.create_server(("127.0.0.1", 0))
    print(listener.getsockname()[1], flush=True)

    def stop_with_parent() -> None:
        sys.stdin.read()  # Returns when the app quits or crashes, because its pipe closes.
        server.should_exit = True

    threading.Thread(target=stop_with_parent, daemon=True).start()
    server.run(sockets=[listener])
