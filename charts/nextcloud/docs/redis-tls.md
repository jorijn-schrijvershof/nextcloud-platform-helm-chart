# Redis TLS

Redis TLS is opt-in:

```yaml
redis:
  tls:
    enabled: true
```

When enabled, the chart verifies Redis peers with the Nextcloud image system CA
bundle:

```text
/etc/ssl/certs/ca-certificates.crt
```

Private Redis CA roots should be built into the image system bundle. The chart
does not expose a Redis-specific CA override value.

Redis TLS support requires the PHP Redis extension (`phpredis`) version 5.3.0
or newer. The published image contract check covers this requirement alongside
the system CA bundle contract.

## Configured Clients

The chart configures all Redis clients it owns:

- Nextcloud cache and locking use the `redis.ssl_context` config with
  `cafile`, `verify_peer: true`, and `verify_peer_name: true`.
- PHP sessions use Redis stream options in `session.save_path` with the same
  CA file and peer verification enabled.
- notify_push receives a `rediss://` `REDIS_URL` and `REDIS_TLS_CA` pointing at
  the system bundle.

## Host Scheme Normalization

`redis.secretKeys.host` may contain a bare host such as:

```text
redis.example.internal
```

or a value that already includes one of the supported Redis schemes:

```text
redis://redis.example.internal
rediss://redis.example.internal
tls://redis.example.internal
```

When Redis TLS is enabled, scheme-qualified Redis host Secrets are safe: the
chart strips any existing `redis://`, `rediss://`, or `tls://` prefix before
adding the scheme expected by each client. This prevents double prefixes such
as `tls://rediss://...` while still allowing operators to store
scheme-qualified Redis hosts in Secrets for the TLS-enabled path.

Redis server certificates must include a subject alternative name (SAN) that
matches the configured Redis identity after that scheme stripping. Use a DNS
name for `redis.secretKeys.host` in normal deployments. Use an IP address only
when the Redis server certificate includes an IP SAN that is compatible with
peer-name verification.

When Redis TLS is disabled, use a bare host in `redis.secretKeys.host`. The PHP
session renderer prepends `tcp://` for non-TLS sessions, and notify_push uses
`redis://`.
