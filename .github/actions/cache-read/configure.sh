#!/usr/bin/env bash
set -euo pipefail

url=${CACHE_URL%/}
if [[ ! "$url" =~ ^https?://([A-Za-z0-9-]+\.)+ts\.net(:[0-9]+)?/[A-Za-z0-9_-]+$ ]]; then
  echo '::error::ATTIC_READ_URL must identify one cache on the tailnet.'
  exit 1
fi
if [[ ! "$CACHE_PUBLIC_KEY" =~ ^[A-Za-z0-9._-]+:[A-Za-z0-9+/]{43}=$ ]]; then
  echo '::error::ATTIC_PUBLIC_KEY must contain the trusted signing public key.'
  exit 1
fi
curl --fail --silent --show-error --max-time 30 "$url/nix-cache-info" >/dev/null
{
  printf 'ATTIC_CACHE_URL=%s\n' "$url"
  printf 'NIX_CONFIG<<IFRL_READ_CONFIG\n%s\n' "${NIX_CONFIG:-}"
  printf 'extra-substituters = %s?priority=10\n' "$url"
  printf 'extra-trusted-public-keys = %s\nrequire-sigs = true\nIFRL_READ_CONFIG\n' "$CACHE_PUBLIC_KEY"
} >> "$GITHUB_ENV"
