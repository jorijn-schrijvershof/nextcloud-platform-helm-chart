# Security

Report security issues privately to the maintainer. Do not open public issues
with exploit details.

The chart does not generate Kubernetes Secrets. Credentials are provided through
existing Secrets and `valueFrom.secretKeyRef` references. Do not put plaintext
credentials in values files, examples, templates, rendered manifests, or docs.

When chart-managed routing is enabled, set `trustedProxies` to the specific
proxy addresses allowed to set `X-Forwarded-*` headers. Do not trust broad
private CIDRs by default.

Production images must satisfy the runtime image contract. The public companion
image is a proof-of-concept reference, not the only supported production image
path.
