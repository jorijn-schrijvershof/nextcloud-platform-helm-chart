# Runtime Image Contract

This chart is image-contract-driven. It is not a generic chart for arbitrary
Nextcloud images.

## Companion Image

The public companion image is a proof of concept and smoke-test reference. It
demonstrates the required runtime contract. Production operators are expected
to build their own image from the image-template workflow and keep that image
compliant with this contract.

## Required Paths

- `/usr/src/nextcloud`
- `/var/www/html`
- `/var/www/html/occ`
- `/var/www/html/cron.php`
- `/var/www/html/custom_apps`
- `/etc/ssl/certs/ca-certificates.crt`
- `/usr/local/bin/nc-upgrade.sh`
- `/usr/local/bin/nc-orchestrate-upgrade.sh`
- `/usr/local/bin/nc-install.sh`
- `/usr/local/bin/nc-lifecycle-state.sh`
- `/usr/local/bin/nc-lifecycle.sh`
- `/usr/local/lib/nc-upgrade-gate.php`
- `/usr/local/bin/kubectl`
- `/usr/local/bin/nc-notify-push`

`/etc/ssl/certs/ca-certificates.crt` must exist and be non-empty. The chart
sets Nextcloud's `default_certificates_bundle_path` to this system bundle so
server-side HTTPS clients can verify public roots from the base OS and private
roots added by the operator's image build.

The shipped Nextcloud CA bundle files at
`/usr/src/nextcloud/resources/config/ca-bundle.crt` and
`/var/www/html/resources/config/ca-bundle.crt` must remain normal non-symlink
files. Do not replace those files with symlinks to the system bundle; the chart
points Nextcloud at the system bundle explicitly.

## Required Runtime Tools

The chart invokes these tools from chart-managed containers at runtime:

- `php`
- `sh`
- `rsync`
- `envsubst`
- `sed`
- `cp`
- `rm`
- `ls`
- `head`
- `kubectl`
- `pg_isready`
- `psql`

`pg_isready` is used by database wait init containers. `psql` is used by the
lifecycle state classifier before Nextcloud bootstrap.

## Required Build And Contract-Check Tools

The chart does not invoke these tools during normal pod runtime, but the
companion image and image-template contract must still provide them for image
builds, contract checks, and operator diagnostics:

- `openssl`
- `update-ca-certificates`

`openssl` is required for TLS diagnostics and contract validation.
`update-ca-certificates` is required by the image build and trust contract so
private roots can be merged into the system bundle.

## Required App Capabilities

The image must include the apps required by enabled chart features. The default
proof-of-concept image includes at least notify_push and previewgenerator.
ClamAV support requires files_antivirus when `clamav` is enabled.

## Required PHP Extensions

The image must include phpredis version 5.3.0 or newer. Redis TLS uses stream
context options that require phpredis 5.3.0 or later.

## notify_push Launcher

The chart calls `/usr/local/bin/nc-notify-push`. The image owns CPU
architecture detection and maps that stable launcher to the app binary for the
current architecture.

## Version Matrix

The chart compatibility matrix records chart version, image contract version,
Nextcloud version, default/example image tag or digest, and app manifest
digest.
