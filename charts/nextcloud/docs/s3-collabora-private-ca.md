# S3 And Collabora Private CAs

Private CA trust for S3 and Collabora comes from the Nextcloud image system
bundle. Add private roots to the image, refresh the image's system CA bundle,
and roll the chart workloads onto the new image.

The chart points Nextcloud at the image system bundle through
`default_certificates_bundle_path`:

```text
/etc/ssl/certs/ca-certificates.crt
```

## S3

S3 primary storage is configured through `objectStore.*`. When the S3 endpoint
uses HTTPS, Nextcloud verifies it through the configured Nextcloud certificate
bundle.

When `objectStore.*` is used as primary storage from the first install, the
private S3 CA must be baked into the Nextcloud image before that initial
installation or rollout. Nextcloud reaches the object-store bucket during
installation and runtime, so adding the CA only after the first install can
leave bootstrap or early runtime traffic unable to verify the S3 endpoint.

The chart also sets the S3 argument:

```php
'use_nextcloud_bundle' => true
```

This makes the S3 object-store client use the same Nextcloud bundle instead of
falling back to a different PHP or operating-system default.

## Collabora

`collabora.url` is the URL Nextcloud uses for app calls to Collabora. If it is
an HTTPS URL, those Nextcloud-to-Collabora requests use the configured
Nextcloud certificate bundle.

`collabora.wopiCallbackUrl` is the internal URL Collabora uses to call back to
Nextcloud. This chart's assumed inter-service model is HTTP-only for that WOPI
callback path: Collabora talks to the in-cluster Nextcloud web Service over
plain HTTP, while TLS terminates at the operator-owned edge.

If you run Collabora with a private CA and expose it to Nextcloud over HTTPS,
put that CA in the Nextcloud image system bundle. If you run a different WOPI
callback topology, configure and secure that Collabora-side trust outside this
chart.

Browser-to-Collabora edge TLS and Collabora-to-Nextcloud TLS/trust are outside
this feature. Manage those certificates and trust relationships in the
operator-owned edge and Collabora deployment. This chart continues to assume
the inter-service WOPI callback path is HTTP-only.
