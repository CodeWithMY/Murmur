# Murmur brain

A small local service that asks Claude to clean up dictated text. The Mac app starts and stops it.

    ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
    uv run python -m unittest discover -s tests   # free, no network
    uv run python evals/cleanup_eval.py           # calls Claude, costs about a cent

Run the eval after any change to the prompt or model in `src/murmur/cleanup.py`.
