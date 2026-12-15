# Contributing

Thanks for helping. This project is young, so the most useful contributions are:

- adapters for other coding agents ([ADAPTERS.md](ADAPTERS.md))
- better candidate signals and judge prompts, with a test that shows the case they catch
- notification filters and integrations
- deployment recipes

## Getting started

```bash
bin/setup
bin/rails db:seed
bin/dev
bin/rails test
bin/rubocop
```

You need PostgreSQL with the `vector` extension (`brew install pgvector`, or run the database
from `docker-compose.yml` with `docker compose up -d db`).

## Guidelines

- Add a test for every behaviour change. Tests never call a real LLM: pass a fake client, as
  `FakeLlm` in `test/test_helper.rb` does.
- Keep provider-specific code inside `app/services/llm/client.rb`.
- Privacy is a feature. Nothing may send transcripts, code or unregistered repositories to the
  server, and anything new that the client sends must go through `redact`.
- The app must keep working with no LLM and no embedding provider configured.
- Small pull requests with a clear description of the problem are reviewed fastest.

## Reporting security issues

Please do not open a public issue for a vulnerability. Contact the maintainers privately first.
