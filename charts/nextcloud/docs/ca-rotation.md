# CA Rotation

CA rotation is an image and workload rollout process.

## General Private CA Rotation

For private roots used by general Nextcloud outbound HTTPS trust:

1. Build a new compliant Nextcloud image that contains both the old and new CA
   roots in `/etc/ssl/certs/ca-certificates.crt`.
2. Update the chart image tag or digest and roll all chart workloads.
3. Rotate the dependent services so their certificates chain to the new CA.
4. After every dependency has moved, build a later image that removes the old
   CA root.
5. Update the chart image tag or digest again and roll workloads onto the final
   image.

Keeping both roots during the transition lets old and new server certificates
verify while pods roll and dependencies are updated.

PostgreSQL-specific TLS root overrides are not a chart feature for Nextcloud
32. See `postgresql-tls.md` for the current known issue and scope boundary.
