# Nix cache in CI

Set four repository Actions variables: `ATTIC_READ_URL` (the full tailnet
URL including the cache name), `ATTIC_PUBLIC_KEY` (the signing public key),
`ATTIC_TS_CLIENT_ID`, and `ATTIC_TS_AUDIENCE`. The trusted publisher uses
the repository's `ATTIC_PUSH_TOKEN` secret. Keep endpoint values in settings.

Callers of `suite-baselines.yml` grant the calling job `contents: read` and
`id-token: write`. Forward the named `ATTIC_PUSH_TOKEN` secret to enable
publication. With the URL unset the shared baselines run without Attic.

For a standalone Nix job, install Nix and invoke `.github/actions/cache-read`
from a pinned IFRL revision before the first build. Pass the four variables
as `url`, `public-key`, `client-id`, and `audience`. To publish, invoke
`.github/actions/cache-publish` immediately afterwards with the scoped secret
as `token`. See [the checks job](../.github/workflows/ci.yml).

The reader verifies connectivity and configures signed substitution. A cache
miss builds normally. On a trusted GitHub-hosted job, Nix's post-build hook
publishes completed outputs and their dependencies before Nix proceeds.
An upload failure is visible in the job. Earlier uploads survive job
cancellation. The action removes its temporary client credentials at job
cleanup. This uses the Nix installer's trusted runner user and its job-local
Nix store. A separate remote builder needs the hook on the builder that owns
the outputs.

The tailnet identity must admit the repository, workflow and event. GitHub
withholds the repository publisher secret from outside-fork jobs even after
workflow approval. Those jobs need an independently trusted publisher for the
approved revision. Keep their write credential outside contributor-controlled
code.
