# Fleet Nix cache in CI

IFRL configures the signed Attic substituter before Nix runs in required
CI, Python and Lean baselines, the Actions audit, and the BuildBuddy image
workflow. Hosted jobs read their credential-free HTTPS endpoint from the
repository's `ATTIC_READ_URL` variable. IFRL sets it to the signed export of
its locked dependency paths from Abraxas Attic. The hosted path needs no
tailnet access or OIDC credential. Other repositories can opt in with
`ATTIC_CI_ENABLED=true`, `ATTIC_PUBLIC_KEY`, and their own `ATTIC_READ_URL`.

Required CI on pushes to IFRL main reads directly from Abraxas over the
existing Tailscale workload identity. Keep this identity restricted to the
main-branch subject, and restrict its tag to TCP port 8080 on Abraxas.
Only pushes to main can publish to Attic with the fleet-scoped
`ATTIC_FLEET_PUSH_TOKEN`. The optional Cachix mirror runs after Attic publication.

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


Main-branch federated jobs use the repository's `ATTIC_FLEET_URL` and
`ATTIC_FLEET_PUBLIC_KEY`. Set the URL to a credential-free tailnet cache
ending in `/fleet` and the key to that cache's signing public key.
Set all three fleet settings before enabling the updated workflow.
The separate HTTPS read path continues to use `ATTIC_READ_URL` and
`ATTIC_PUBLIC_KEY`.
