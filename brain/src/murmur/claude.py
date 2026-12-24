"""One quick question to Claude, with failures turned into messages short enough to show the user."""

import asyncio
from collections.abc import Awaitable, Callable, Iterator
from contextlib import contextmanager

import anthropic
from anthropic.types import Message


class ClaudeFailed(Exception):
    """Claude didn't help. The message is short enough to show the user."""


async def ask(
    client: anthropic.AsyncAnthropic, system: str, content: str, *, seconds: float, **settings
) -> str:
    """Returns Claude's whole answer, or "" if it didn't finish one."""

    def send() -> Awaitable[Message]:
        return client.messages.create(
            max_tokens=8000,
            system=system,
            messages=[{"role": "user", "content": content}],
            **settings,
        )

    with explained():
        async with asyncio.timeout(seconds):
            response = await _with_backup(send, patience=seconds / 3)

    if response.stop_reason != "end_turn":
        return ""
    return "".join(block.text for block in response.content if block.type == "text").strip()


@contextmanager
def explained() -> Iterator[None]:
    """Turns whatever goes wrong with Claude into a short reason."""
    try:
        yield
    except (TimeoutError, anthropic.APITimeoutError) as error:
        raise ClaudeFailed("Claude took too long") from error
    except anthropic.APIConnectionError as error:
        raise ClaudeFailed("Can't reach Claude") from error
    except TypeError as error:
        # How the SDK reports that nobody has ever signed in on this Mac.
        if "authentication method" not in str(error):
            raise
        raise ClaudeFailed("Claude sign-in needed") from error
    except (
        anthropic.CredentialsError,
        anthropic.AuthenticationError,
        anthropic.PermissionDeniedError,
    ) as error:
        raise ClaudeFailed("Claude sign-in needed") from error
    except (anthropic.RateLimitError, anthropic.OverloadedError) as error:
        raise ClaudeFailed("Claude is busy") from error
    except anthropic.APIStatusError as error:
        out_of_credit = "credit balance" in error.message.lower()
        raise ClaudeFailed("Out of Claude credit" if out_of_credit else "Claude error") from error


async def _with_backup(send: Callable[[], Awaitable[Message]], patience: float) -> Message:
    """Sends a second request if the first is slow, and returns whichever answers first.

    After the Mac sleeps or changes network, open connections are often dead without anyone
    knowing. A request on one never gets an answer, but the backup opens a new connection.
    """
    tasks = {asyncio.ensure_future(send())}
    try:
        await asyncio.wait(tasks, timeout=patience)
        if not any(task.done() for task in tasks):
            tasks.add(asyncio.ensure_future(send()))
        while True:
            done, waiting = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                if task.exception() is None or not waiting:
                    return task.result()
            tasks = waiting
    finally:
        for task in tasks:
            task.cancel()
