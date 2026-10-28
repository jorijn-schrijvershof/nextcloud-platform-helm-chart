# Custom CA Trust

This chart treats general private CA trust as part of the runtime image
contract, not as Helm values.

Build private roots into the Nextcloud image when Nextcloud needs to trust
internal HTTPS services. The image must provide a populated system CA bundle at
`/etc/ssl/certs/ca-certificates.crt`; public roots come from the base operating
system bundle, and private roots should be added during the image build by the
same mechanism the base image uses for trust updates, such as
`update-ca-certificates`.

The chart sets Nextcloud's `default_certificates_bundle_path` to that system
bundle path. Nextcloud outbound HTTPS clients then use the configured
Nextcloud bundle for S3 HTTPS endpoints, Collabora app calls, app integration
APIs, and other server-side HTTPS requests made by Nextcloud or apps that honor
Nextcloud's certificate bundle setting.

Do not model general private CA roots as chart values. That would spread trust
material through rendered Kubernetes manifests and would not consistently reach
every client inside the image. If a different image trust policy is needed,
build a new compliant image and roll the chart workloads onto it.

The metrics exporter is separate from this trust path by chart design. It talks
HTTP to the in-cluster Nextcloud web Service and does not use the Nextcloud
outbound HTTPS certificate bundle.
