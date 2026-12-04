# Fleet Nix cache in CI

The designated main-branch workflow in each enrolled repository reaches
the signed Attic cache over Tailscale. Set the `ATTIC_READ_URL` repository
variable to the direct cache URL, including the `/fleet` path. Configure
`ATTIC_TS_CLIENT_ID`, `ATTIC_TS_AUDIENCE`, and `ATTIC_PUBLIC_KEY` before
setting `ATTIC_CI_ENABLED=true`. Scope the workload identity to the
repository, workflow file, and push events on the main branch. The runner
tag needs access only to the cache service.

The cache action verifies that the configured signing key is well formed
before connecting. Required outputs are restored with signature checks
and local builds disabled. Populate the exact locked outputs in Attic
before updating the CI pins. That includes the shared Angr runtime, its
CFFI and protobuf environments, and nanobind.

Only main-branch pushes publish to the fleet cache. Each publishing
repository uses its own scoped `ATTIC_PUSH_TOKEN`.
