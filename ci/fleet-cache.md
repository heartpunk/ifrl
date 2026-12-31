# Fleet Nix cache in CI

Set `ATTIC_CI_ENABLED=true`, `ATTIC_PUBLIC_KEY` and a credential-free
`ATTIC_READ_URL` to read a signed HTTPS export before Nix runs. Pull
requests and merge groups skip this step if no HTTPS endpoint is configured.
They never receive the main-push workload identity.

When enabled, required CI on pushes to IFRL main reads from Abraxas over the
existing Tailscale workload identity. Keep this identity restricted to the
main-branch subject, and restrict its tag to TCP port 8080 on Abraxas.
Set `ATTIC_TS_CLIENT_ID`, `ATTIC_TS_AUDIENCE`, the credential-free
`ATTIC_URL` ending in `/cache`, and the verified `ATTIC_PUBLIC_KEY`.
Only enabled pushes to main can publish to Attic with `ATTIC_PUSH_TOKEN`.

Cachix is read-only. Remove both `cachix-name` and `cachix-token` from
calls to the publication action when upgrading. Older pins still contain
the optional mirror. Omit both inputs there as well. The separate Lean
baseline's `cachix-name` selects a public read cache for IZOM or TMVM.

Jobs consuming IFRL's shared Angr environment require its exact locked
output in Attic or the hosted export and restore the closure with builders
disabled. Other configured substituters can supply ordinary dependencies.
When changing the locked Angr output, first populate Attic, then publish a
new release with the approved paths and their signed narinfo files. Keep
each original signature and use a flat NAR URL matching its release asset.
Export the versioned cache paths before changing the pin used by CI.
The Angr Bazel shell also requires its CFFI environment, its protobuf
generator environment (which references grpcio and grpcio-tools), and
nanobind. The worker image requires both Python environments. Restore
these exact outputs before realizing the shell or building the image.
