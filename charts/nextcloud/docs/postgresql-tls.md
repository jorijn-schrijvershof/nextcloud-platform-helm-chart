# PostgreSQL TLS Known Issue

PostgreSQL TLS is intentionally out of scope for this chart on Nextcloud 32.
The chart does not expose `database.tls`, does not render Nextcloud's
`pgsql_ssl` config, does not add libpq `PGSSL*` environment variables, and does
not append SQLx TLS query parameters to notify_push `DATABASE_URL`.

## Why

Nextcloud 32 documents `pgsql_ssl` as the official PostgreSQL SSL system
configuration key. In the stable32 implementation, however, once `pgsql_ssl` is
an array, Nextcloud maps all five SSL fields into Doctrine DBAL connection
parameters:

```php
'pgsql_ssl' => [
  'mode' => 'verify-ca',
  'rootcert' => '/path/to/ca.crt',
],
```

is passed to DBAL as if the missing client-certificate fields were explicitly
empty:

```text
sslmode=verify-ca;sslrootcert=/path/to/ca.crt;sslcert=;sslkey=;sslcrl=;
```

Doctrine DBAL's pdo_pgsql driver includes parameters when they are present; it
does not remove empty strings. In a CA-only server-verification setup this can
break connection handling. The chart therefore avoids pretending that CA-only
PostgreSQL TLS is supported.

## What Still Works

Custom CA certificates built into the runtime image still update the image's
system trust bundle at:

```text
/etc/ssl/certs/ca-certificates.crt
```

That image-level trust remains useful for Nextcloud outbound HTTPS clients such
as S3, Collabora, app-store requests, and other consumers of the system CA
bundle. It does not make the chart configure PostgreSQL TLS by itself.

If PostgreSQL TLS is required, configure and validate it outside the chart until
Nextcloud 32 has a clean CA-only `pgsql_ssl` behavior or the chart has a tested
officially supported path.
