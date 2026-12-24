# Murmur brain

**The Mac app no longer uses this.** Every request here is billed to a Claude Console account, and
Murmur now works without that (see [the Mac app's README](../mac/README.md)).

A small local service that asks Claude to clean up dictated text (Haiku 5.5) and to edit selected
text (Sonnet 5.6).

    ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
    uv run python -m unittest discover -s tests   # free, no network
    uv run python evals/cleanup_eval.py           # calls Claude, costs about a cent
    uv run python evals/edit_eval.py              # calls Claude, costs about 20 cents

Run the matching eval after any change to a prompt or model in `src/murmur/cleanup.py` or
`src/murmur/edit.py`.
