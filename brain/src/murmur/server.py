"""The local service the Mac app talks to. Only this Mac, and only that app, can reach it."""

import hmac
import os
import socket
import sys
import threading

import anthropic
import httpx2
import uvicorn
from fastapi import Depends, FastAPI, Header, HTTPException
from pydantic import BaseModel

from murmur.cleanup import MODEL, CleanupFailed, clean


class CleanRequest(BaseModel):
    text: str
    app: str
    words: list[str] = []


class CleanResponse(BaseModel):
    text: str


def create_app(client: anthropic.AsyncAnthropic, token: str) -> FastAPI:
    # Without the token, any program or web page on this Mac could spend the user's Claude credit.
    def check_token(authorization: str = Header(default="")) -> None:
        if not hmac.compare_digest(authorization.encode(), f"Bearer {token}".encode()):
            raise HTTPException(401)

    app = FastAPI(
        dependencies=[Depends(check_token)], docs_url=None, redoc_url=None, openapi_url=None
    )

    @app.post("/clean")
    async def clean_text(request: CleanRequest) -> CleanResponse:
        try:
            text = await clean(client, request.text, request.app, request.words)
        except CleanupFailed as error:
            raise HTTPException(503, str(error)) from error
        return CleanResponse(text=text)

    @app.post("/warm", status_code=204)
    async def warm() -> None:
        """Opens the connection to Claude while the user is still speaking. Costs nothing."""
        try:
            await client.models.retrieve(MODEL)
        except (anthropic.AnthropicError, TypeError):
            pass  # The real request will report it.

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
    server = uvicorn.Server(uvicorn.Config(app, log_level="warning", access_log=False))

    listener = socket.create_server(("127.0.0.1", 0))
    print(listener.getsockname()[1], flush=True)

    def stop_with_parent() -> None:
        sys.stdin.read()  # Returns when the app quits or crashes, because its pipe closes.
        server.should_exit = True

    threading.Thread(target=stop_with_parent, daemon=True).start()
    server.run(sockets=[listener])
