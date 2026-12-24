"""Runs eval cases against the real Claude API and reports what failed and how long it took."""

import asyncio
import re
import statistics
import sys
import time

import anthropic

from murmur.claude import ClaudeFailed

REPEATS = 3


async def _attempt(client, case) -> tuple[list[str], str, float]:
    started = time.perf_counter()
    try:
        text = await case.ask(client)
    except ClaudeFailed as error:
        text = f"FAILED: {error}"
    seconds = time.perf_counter() - started
    problems = [f"missing {p!r}" for p in case.must if not re.search(p, text)]
    problems += [f"has {p!r}" for p in case.must_not if re.search(p, text, re.IGNORECASE)]
    if text.startswith("FAILED") and not any("FAILED" in p for p in case.must):
        problems.append("failed")
    return problems, text, seconds


async def _run(cases) -> int:
    client = anthropic.AsyncAnthropic()
    limit = asyncio.Semaphore(6)

    async def limited(case):
        async with limit:
            return case, await _attempt(client, case)

    results = await asyncio.gather(*(limited(c) for c in cases for _ in range(REPEATS)))
    failures = [(case, problems, text) for case, (problems, text, _) in results if problems]
    for case, problems, text in failures:
        print(f"✘ {case.name}: {', '.join(problems)}\n    {text!r}")
    if "--show" in sys.argv:
        for case, (_, text, _) in results[::REPEATS]:
            print(f"· {case.name}\n    {text!r}")
    seconds = sorted(s for _, (_, _, s) in results)
    print(f"{len(results) - len(failures)}/{len(results)} passed · "
          f"median {statistics.median(seconds):.2f}s · "
          f"slowest 1 in 10 {seconds[int(len(seconds) * 0.9)]:.2f}s")
    return 1 if failures else 0


def run(cases) -> None:
    """Each case has a name, `ask(client)`, and patterns the result must and must not contain."""
    sys.exit(asyncio.run(_run(cases)))
