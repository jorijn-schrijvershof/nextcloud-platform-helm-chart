# GitOps: Argo CD and Flux drift caveats

This chart's upgrade orchestration depends on **imperative changes** to
running resources that persist until the release apply phase restores them to
the rendered desired state. Continuous-reconcile controllers need explicit
ordering so the lifecycle Job can run after its ConfigMaps/RBAC exist and
before web/cron/notify_push workloads roll forward.

For Argo CD, enable the chart's Argo mode. For Flux, keep Helm hook behavior
and configure drift handling for the fields the orchestrator patches.

## The fields involved

| Resource | Field | Imperatively set to | Restored by Helm to |
|---|---|---|---|
| `Deployment/nextcloud-web` | `spec.replicas` | `0` | `{{ .Values.web.replicas }}` |
| `Deployment/nextcloud-notify-push` | `spec.replicas` | `0` | `{{ .Values.notifyPush.replicas }}` |
| `CronJob/nextcloud-cron` | `spec.suspend` | `true` | `false` |
| `CronJob/nextcloud-preview` | `spec.suspend` | `true` | `false` |

The orchestrator only touches `spec.replicas` and `spec.suspend`. No
other fields. The `ignoreDifferences` configuration below scopes
narrowly to exactly these. The `nextcloud-preview` CronJob row applies
only when `previews.generator.mode=dedicatedCronJob`.

## Argo CD

Set this chart value in the Argo-managed Helm source:

```yaml
gitops:
  argocd:
    enabled: true
```

This switches lifecycle-related resources from Helm hooks to Argo annotations:

| Resource group | Argo phase/wave |
|---|---|
| ConfigMaps, regular ServiceAccount, lifecycle ServiceAccount/RBAC | `Sync`, wave `-20` |
| Lifecycle Job | `Sync`, wave `-10` |
| App reconciliation Job | `Sync`, wave `-5` |
| Post-upgrade repair Job | `Sync`, wave `-4` |
| Web, cron, notify_push, preview workloads | default wave `0` |

Argo does not distinguish Helm install from upgrade. Do not rely on Helm
`pre-install`/`pre-upgrade` semantics under Argo for this chart; use
`gitops.argocd.enabled=true`.

Externally managed Secrets referenced by chart values must already exist, or be
reconciled before sync wave `-10`, because the lifecycle Job consumes DB,
admin, instance, Redis, object-store, and optional serverinfo Secret keys before
default-wave workloads roll.

Recommended `Application` shape:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: nextcloud
spec:
  source:
    repoURL: <your-helm-repo>
    chart: nextcloud
    targetRevision: <chart-version>
    helm:
      values: |
        gitops:
          argocd:
            enabled: true
  destination:
    namespace: nextcloud
    server: https://kubernetes.default.svc
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

### Restore and resync behavior

After restoring the database to an older snapshot while the desired image
remains newer, trigger an Argo sync. The lifecycle hook reruns, classifies the
database as installed, delegates to the DB-aware upgrade orchestrator, and only
then allows the default-wave workloads to roll.

### Verifying

Render in Argo mode and confirm the waves:

```sh
helm template nextcloud charts/nextcloud \
  -f my-nextcloud-values.yaml \
  --set gitops.argocd.enabled=true \
  >/tmp/nextcloud-argo.yaml
```

Check for:

- ConfigMaps and ServiceAccounts/RBAC at sync wave `-20`.
- Lifecycle Job at sync wave `-10`.
- App reconciliation Job at sync wave `-5`.
- Post-upgrade repair Job at sync wave `-4`.
- No `helm.sh/hook` annotations on those Argo hook resources.

## Flux (kustomize-controller)

Flux's `Kustomization` doesn't have a built-in `ignoreDifferences`
equivalent. Because this chart does not ship a Flux-specific lifecycle mode,
keep Helm hook behavior and use one of these approaches:

### Approach 1: server-side apply with field manager scoping

```yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: nextcloud
spec:
  interval: 5m
  sourceRef:
    kind: HelmRelease
    name: nextcloud
  prune: true
  # Server-side apply: each field has a "manager"; if a manager other
  # than flux-controller owns the field, flux defers.
  serverSideApply: true
  patches:
    - target:
        kind: Deployment
        name: nextcloud-(web|notify-push)
        annotationSelector: app.kubernetes.io/instance=nextcloud
      patch: |
        - op: remove
          path: /spec/replicas
    - target:
        kind: CronJob
        name: nextcloud-cron
      patch: |
        - op: remove
          path: /spec/suspend
    # dedicated preview mode only:
    - target:
        kind: CronJob
        name: nextcloud-preview
      patch: |
        - op: remove
          path: /spec/suspend
```

By removing `spec.replicas` and `spec.suspend` from the manifest Flux
applies, Flux's field manager doesn't own those fields. Helm (the
helm-controller) becomes the field manager when it writes them.
During orchestration, the imperative kubectl patches set new values
without Flux fighting back.

This approach has a downside: the values from `values.yaml` no longer
flow through to the live Deployment spec for those fields. The
Deployment is created without `spec.replicas` (defaults to 1) or
`spec.suspend` (defaults to false) until Helm patches them in.

### Approach 2: `decryption` / `postBuild` substitutions

Less clean; use the patch approach above unless you have a specific
reason to combine it with kustomize substitution.

### Approach 3: temporary disable during upgrade window

```sh
# Before helm upgrade:
flux suspend kustomization nextcloud -n flux-system
# Run helm upgrade ...
# After verification:
flux resume kustomization nextcloud -n flux-system
```

This is fine for manual operations. For automation you want Approach 1.

## Why not just let GitOps own everything?

GitOps controllers fundamentally model the cluster as **eventual
consistency with declared state**. The orchestration model is
**imperative state transition during a controlled window**. These two
philosophies don't share an interface, and trying to encode the
transition in declarative YAML produces fragile setups (e.g., a
GitOps-managed "upgrading" annotation that the chart reads).

The chart's Argo mode and Flux field-manager scoping are escape hatches for
exactly this case: declare most state in git, but let the lifecycle hook own
its short runtime transition.

## The HPA trap (same root cause)

If anyone adds a HorizontalPodAutoscaler targeting the chart's
Deployments, the HPA also writes `spec.replicas` and will fight the
orchestration.

The chart does not ship an HPA. If you add one externally:
- Either suspend the HPA before `helm upgrade` and resume after, OR
- Use controller-specific field ignoring on the Deployment's `spec.replicas`
  so the HPA still owns the field but does not fight the chart's manifest.

Document the HPA's `behavior.scaleDown.stabilizationWindowSeconds` —
even when the HPA is "off" during orchestration, it may try to scale
back up the moment the lifecycle Job releases.

## What about reconcile-on-resource-deletion?

Helm-mode lifecycle and post-upgrade Jobs use
`hook-delete-policy: before-hook-creation`; Argo-mode lifecycle and
post-upgrade Jobs use `BeforeHookCreation`. Successful and failed hook Jobs
remain inspectable until the next run replaces them.

If you want to clean failed Jobs up, do it manually or via a separate
Kustomize prune rule. Helm mode uses revision-suffixed names; Argo mode
recreates fixed-name hooks before each sync.
