# TODO

Findings from `/code-review max .` at commit 1da36af. The run was partial: 2 of
10 review angles completed (Conventions, Reuse); the others were cut off by a
usage limit, and no verifier agents ran. "Checked" means re-verified against
the files or the live cluster after the report; everything else is the review
agent's own finding. `k8s/flux-system/gotk-components.yaml` was ignored as
generated.

## Rotate first

- [X] Rotate the credentials in `.env.local`. An early directory-wide read by the
  review agent printed its contents into the agent transcripts (and into the
  forks that inherited them). The file is gitignored and untracked (checked).
  Treat the transcripts as sensitive; do not share them.

## Security

- [ ] Miniflux trusts every pod. `TRUSTED_REVERSE_PROXY_NETWORKS=10.244.0.0/16`
  (`k8s/apps/miniflux/env.sh:10`, checked) makes Miniflux accept
  `Tailscale-User-Login` from any pod in the cluster; per the agent's reading of
  the Miniflux 2.3.3 source, that header is enough to log in as any existing
  user (exploit not run).
  Fix: NetworkPolicy so only the Tailscale proxy pods can reach the Miniflux
  pods; otherwise narrow the trusted range to the proxy pod addresses. Flannel on
  its own does not enforce NetworkPolicy (not verified for OKE).
- [ ] Unscoped vault read. `rbac.tf:14` grants `read secret-family in tenancy`
  with no vault condition (checked), so the vault-scoped statement above it
  limits nothing; the dynamic group matches every instance in the compartment.
  Fix: scope the statement to the vault (`where target.vault.id = '...'`; check
  condition support for secret bundles in Oracle's policy reference), or remove
  OCI Vault from the design (see Secrets management below).
- [X] State backend skips TLS verification. `providers.tf:7` sets
  `insecure = true` (checked); the review read OpenTofu 1.13.1 source and says it
  maps to InsecureSkipVerify. The state holds the tailnet auth key, the Tailscale
  OAuth client key and an SSH private key.
  Fix: remove it, and use a valid certificate or `custom_ca_bundle`.
- [X] Object-storage quota is 30 TiB. `always_free_quotas.tf:11` computes
  `30 * pow(1024, 4)` (checked); Always Free allows about 20 GB (per the review,
  citing Oracle's Always Free page).
  Fix: use `pow(1024, 3)` and a value at or below the Oracle limit.

## Correctness

- [X] UDP DNS rule is TCP. `node_udp_to_inet` (`node.tf:130`) uses the TCP
  protocol with `tcp_options` (checked), so it duplicates the TCP rule and UDP/53
  egress stays blocked (undoes commit 1a8265b).
  Fix: UDP protocol with `udp_options`.
- [ ] `local-path-provisioner` values are ignored. Per the review (`helm template`
  against v0.0.37), `storageClass.default` and `storageClass.nodePathMap` are not
  chart keys; they are `storageClass.defaultClass` and a top-level
  `nodePathMap`. This fits the live HelmRelease failure on the immutable
  `volumeBindingMode` field.
  Fix: correct the keys; keep `volumeBindingMode` equal to the live StorageClass
  (`Immediate`).
- [ ] Alertmanager Secret `discord` is not created from git. Nothing in the repo
  creates it (checked); it exists in the live `monitoring` namespace (checked), so
  only a cluster rebuild is affected.
  Fix: create it the same way as other secrets (see Secrets management).
- [ ] `apiserver.tf:30` builds `for_each` from NSG ids that are unknown until
  apply, so the first apply in a new tenancy fails with "known only after apply".
  Fix: use a static-key map such as `{ vm = ..., node = ... }`.
- [ ] Kubelet-only NSG rules (`apiserver.tf:110`, `node.tf:44`) allow TCP 10250
  only. The review (plausible, not verified) says Oracle documents TCP/ALL for
  flannel between the API endpoint and workers. Metrics-server works live, so
  there is no known breakage today.
  Fix: compare with Oracle's flannel rule table.
- [X] `renovate.json:8` uses `matchDatasources: ["terraform"]`, which matches
  nothing; the automerge rule never applies (branch `renovate/oci-9.x` unmerged
  since 2026-10-01).
  Fix: use `terraform-provider` / `terraform-module`, and drop `ignoreTests`
  before enabling automerge.
- [X] `vault.tf` heredocs lack the leading `---` that `.yamlfmt` expects, so
  formatting and `tofu apply` rewrite the generated manifests against each other.
  Fix: add `---` to the templates.
- [ ] `kubernetes.tf` repeats `v1.36.1` at lines 14, 31 and 78.
  Fix: one variable or local.

## Decisions to revisit

- [ ] No HelmRelease remediation retries (deliberate: "stop at one try"). A
  transient first-install failure of kube-prometheus-stack would block
  cloudnative-pg, longhorn, metrics-server, miniflux and descheduler until a manual
  `flux reconcile hr --force`.
- [ ] `.mcp.json` runs `kubernetes-mcp-server@latest` (unpinned) with mutating
  tools in `directTools` (`pods_exec`, `resources_create_or_update`,
  `resources_scale`).
  Fix: pin the version; drop the mutating tools if not needed (see the RBAC
  discussion on a read-only agent identity).

## Smaller items

- [ ] `AGENTS.md` lines 52 and 62 contain em dashes (checked); the global rule asks
  for ASCII punctuation in user-edited files.
- [ ] Untracked and not gitignored: `pi-session-*.html` (about 1.7 MB, contain the
  tenancy OCID), `.claude/`, `.pi/`. Add them to `.gitignore`.
- [ ] `README.md` still describes alpine and k3s/ansible; `ansible.cfg` and
  `requirements.yml` are leftovers.
- [ ] Dead code: `data.cloudinit_config.worker` (`kubernetes.tf:17-27`), `ICMPSIX`
  (`locals.tf:11`), `pod_subnet` (`locals.tf:22`; the same CIDR is hard-coded in
  `env.sh`).
- [ ] `all-lhr-services-in-oracle-services-network` is typed five times
  (`vcn.tf:40`, `apiserver.tf:7` and `:98`, `node.tf:14` and `:144`);
  `data.oci_core_services.svcs` already resolves it.
- [ ] Possible missing ICMPv6 "packet too big" rule on the dual-stack vm NSG
  (unverified).
- [ ] NSG rules are hand-copied across `apiserver.tf`, `node.tf` and `vm.tf`
  (24 rules, per the Reuse angle, tested in scratch builds) and the copies have
  drifted: `worker_to_node_ssh` lacks the `stateless = false` that its egress twin
  sets, and `node_mtu4_*` / `vm_mtu4_*` are identical apart from the NSG.
  Fix: a shared module or `for_each` over a rule table.
- [ ] Four of the five `defaultRules.rules` switches in the kube-prometheus-stack
  HelmRelease (`etcd`, `kubeControllerManager`, `kubeSchedulerAlerting`,
  `kubeSchedulerRecording`) duplicate what the chart derives from the
  `kube*.enabled: false` flags; renders with and without them are identical.
  Fix: drop them (keep `kubeApiserverAvailability`, which is not derived).
- [ ] The root patches in `k8s/kustomization.yaml` centralise only the Flux
  Kustomization fields; HelmRelease, source and Kustomization-CR fields are still
  copied across about 25 files and have drifted.
  Fix: extend the patches to HelmRelease `interval`/`timeout` and source
  `interval` (a scratch build with extra patches matched the current output).

## Not covered by the review

- Footprint of Longhorn, kube-prometheus-stack, Flux, ESO, CNPG, Tailscale and
  descheduler on the two 1 OCPU / 4 GB workers.
- Removed-behaviour audit beyond the NSG/UDP regression (de1c8bc, 1a8265b).
- Anything needing live access: OCI behaviour on duplicate NSG rules, tailnet ACL
  tags (`tag:oci`, `tag:k8s-operator`, `tag:k8s`; policy is outside this repo).
- Ansible playbook, `flake.nix`, Renovate behaviour beyond the checks above.

## Remove the oci-nfs VM and the Tailscale provider

Goal: delete `nfs.tf` (a subnet router and backup kubectl host; its bandwidth is
too low for anything else), reach the private API endpoint through OCI Bastion,
and then drop the Tailscale provider from this module. Checked against the files
unless marked otherwise.

### Why the VM matters

- The API endpoint is private (`kubernetes.tf:9`). The VM advertises
  `var.subnet` and the VCN IPv6 prefix to the tailnet (`nfs.tf:17`), so it is
  the only route from the tailnet into the VCN defined in this repo.
- Nothing under `k8s/` references `oci-nfs1` (grep). Not checked: whether
  `playbooks/` or the `Justfile` use the VM as a jump host.

### Steps, in order

- [X] Create the Bastion first and test a session end to end before destroying
  the VM. Per Oracle's "Setting Up a Bastion for Cluster Access": a bastion in a
  private subnet of the same VCN; TCP/6443 egress from the bastion subnet to the
  API subnet; TCP/6443 ingress on the API subnet from the bastion subnet CIDR;
  an SSH port-forwarding session to the API private IP on 6443; the kubeconfig
  `server` set to `https://127.0.0.1:6443`.
  The existing `api_api` rule (`apiserver.tf:31`) is sourced from the `vm` and
  `node` NSGs, so a CIDR-sourced rule is needed for Bastion traffic.
  Unverified: whether the existing public `vm` subnet is acceptable as the
  target subnet (Oracle's doc recommends a private one); IPv6 support; the
  default session time-to-live (settable per session); whether the API
  certificate covers 127.0.0.1 (a `--tls-server-name` may be needed); the
  `oci_bastion_bastion` arguments. Bastions have service limits but no cost
  (Oracle's Bastion overview).
- [X] Delete `nfs.tf` (instance, image data source, cloud-init module, auth key)
  and `output "nfs_instance_id"` (`outputs.tf:5`). Apply this with the
  Tailscale provider and credentials still configured: destroying
  `tailscale_tailnet_key.nfs` calls the API.
- [X] Remove the `oci-nfs1` device in the Tailscale admin console. The key is
  non-ephemeral (`nfs.tf:3`), so the record is not removed automatically
  (ephemeral-node behaviour from Tailscale's docs, not re-checked); removing it
  also drops the advertised routes. `tag:oci` is then unused in the tailnet ACL
  (policy is outside this repo).
- [ ] Prune `vm.tf` unless the Bastion reuses the subnet: the `vm` NSG and its
  rules, `vm_to_node_ssh`, the `vm`-sourced ingress at `node.tf:92` and the `vm`
  entry in `apiserver.tf:31`. This also moots the vm-NSG ICMPv6 item and part
  of the NSG-duplication item under Smaller items, and changes the static-key
  `for_each` fix under Correctness.
- [ ] `tls_private_key.oci` is then used only by `ssh.tf`'s local file. Reuse it
  as the Bastion session key or remove it.
- [ ] `hashicorp/cloudinit` stays while `data.cloudinit_config.worker`
  (`kubernetes.tf:17`) exists; it can go with that dead code.

### Dropping the provider (after the VM is gone)

- Checked: `tailscale_oauth_client` has no expiry argument. Per Tailscale's
  OAuth clients doc, client secrets do not expire and access tokens last one
  hour; the doc does not say a client expires. The secret cannot be read back,
  so the vault secret (and state) holds the only copy.
- [X] `tofu state rm tailscale_oauth_client.operator` before removing the block.
  A `removed` block with `destroy = false` should also work (OpenTofu version
  support not checked). Deleting the block outright destroys the client in
  Tailscale (the provider's Delete calls the keys API) and the operator loses
  auth.
- [X] `oci_vault_secret.tailscale_operator` (`vault.tf:41`) builds its content
  from the client's `.id` and `.key`. Give it placeholder content and
  `lifecycle { ignore_changes = [secret_content] }`, or remove it from state too
  and replace `oci_vault_secret.tailscale_operator.secret_name` at `vault.tf:74`
  with the literal `tailscale_operator`. `tofu plan` must show no change to the
  secret before the apply; otherwise a new version overwrites the working
  credential.
- [X] Remove `tailscale` from `providers.tf` and its entry in
  `.terraform.lock.hcl`.
- Trade-off: the client's scopes and tags become unmanaged (no drift shown in
  plans) and there is no apply path to rotate or recreate it. In return, no
  Tailscale credential is needed at plan time.
- If the provider is kept instead: the provisioning credential needs `auth_keys`
  and `oauth_keys` (write), with tags covering `tag:k8s-operator` (and `tag:oci`
  while `nfs.tf` exists). Unverified: that `oauth_keys` is required to create a
  client (the scope list shows only GET and DELETE under it), and whether the
  `services` scope string used at `vault.tf:37` is valid (it is absent from the
  trust-credentials scope list; the operator install doc calls it
  "General/Services").
- Update the Secrets management section if this goes ahead: the
  provider-credential list, the Tailscale row of the table, the "State backend
  skips TLS verification" item (the state holds the tailnet auth key and OAuth
  client key) and the Fallback section's "provider is already in use" line.

## State backend: Terraform `oci` vs OpenTofu `s3`

Decision to make. Current state: OpenTofu 1.13.1 with `backend "s3"` against
OCI's S3-compatible endpoint (`providers.tf:2-14`).

### What the native backend would buy

- [ ] Auth: the `oci` backend uses the same OCI API key as the provider, so the
  customer secret key goes away. That breaks the "state bucket's S3 keys unlock
  the state that records them" loop under Secrets management, and the
  `insecure`, `use_path_style` and `skip_*` settings (see also the TLS item
  under Security) go with it.
- [ ] Locking: the current block has no `use_lockfile`, so there is no locking
  today (checked). The `oci` backend locks with `If-None-Match: *`. Whether
  OCI's S3-compatible API supports conditional writes for `use_lockfile` is
  unverified; oracle/terraform-provider-oci#2323 is an open request.

### What it would cost

- Needs Terraform 1.12 or later (latest stable seen: 1.16.5, 2026-10-02).
  OpenTofu has no OCI Object Storage backend; opentofu/opentofu#1011 has been
  `pending-decision` since December 2023.
- Terraform's licence is BSL 1.1 (internal use permitted). Whether nixpkgs'
  `terraform` is unfree was not checked (`nix eval` was disabled); `flake.nix`
  currently provides `opentofu`.
- Terraform has no state encryption, so the OpenTofu state-encryption idea
  under Secrets management would be replaced by bucket-side encryption
  (`kms_key_id` or the `sse_customer_*` arguments). The config uses no
  `encryption` block today (grep).
- Not checked: whether the state bucket has versioning enabled. The `oci`
  backend docs strongly recommend it.

### If both tools must work

- [ ] Split the backend block out of `providers.tf`: `backend "oci"` in
  `backend.tf` and `backend "s3"` in `backend.tofu`, both pointing at the same
  bucket and key. OpenTofu 1.13.1 loads `x.tofu` instead of `x.tf` (tested in a
  scratch directory); Terraform ignoring `.tofu` is standard behaviour but was
  not tested (Terraform is not installed). Unverified: that the S3-compatible
  and native APIs address the same object. The lock objects probably differ
  (`.lock` for `oci`, `.tflock` for S3, the latter from memory), so concurrent
  use of both tools is not protected.
- [ ] Give each tool its own data directory (`TF_DATA_DIR=.terraform-tofu` and
  `.terraform-tf`, set in Justfile recipes, both gitignored) so that switching
  does not need `init -reconfigure`. OpenTofu honours `TF_DATA_DIR` (tested).
- [ ] Pin one provider registry. State records fully qualified provider
  addresses and `.terraform.lock.hcl` shows `registry.opentofu.org`, while
  Terraform resolves `oracle/oci` to `registry.terraform.io`; without a pin,
  every switch needs `state replace-provider` for each provider. Fix: full
  sources in `required_providers`, for example
  `registry.opentofu.org/oracle/oci`. Unverified: that Terraform accepts that
  host; try it in a scratch directory first. State contents were not read
  (needs backend credentials).
- [ ] Version stamps: OpenTofu writes its own version into the state
  (`terraform_version` 1.13.1 in a scratch test). A scratch state edited to say
  1.16.5, as if Terraform had written it, still planned cleanly in OpenTofu. The
  other direction was not tested; Terraform is known to reject state stamped
  newer than itself (HashiCorp Discuss threads), so use Terraform 1.13.1 or
  later.
- [ ] Keep the config portable: no OpenTofu-only features such as an
  `encryption` block.

### Recommendation

- For one user, supporting both tools has a standing cost (two data
  directories, a registry pin, two lock behaviours). If the S3 key is the pain,
  switch fully to Terraform and `backend "oci"`, and use the dual setup only
  as a transition. If it is not, stay on OpenTofu and fix the S3 block: remove
  `insecure` and test `use_lockfile`.

### References

- Backend Type: oci: https://developer.hashicorp.com/terraform/language/backend/oci
- Backend with Oracle Cloud Infrastructure Object Storage (opentofu/opentofu
  issue 1011): https://github.com/opentofu/opentofu/issues/1011
- Please support OCI S3 based Locking via newly supported use_lockfile s3
  backend flag (oracle/terraform-provider-oci issue 2323):
  https://github.com/oracle/terraform-provider-oci/issues/2323
- Terraform releases: https://github.com/hashicorp/terraform/releases
- Terraform licence: https://raw.githubusercontent.com/hashicorp/terraform/main/LICENSE

## Secrets management

Goal: no dependency on OCI authentication, and one mechanism for secrets from
Tailscale, object storage, GitHub and Grafana.

### Why the current design loops

- Terraform provider credentials (OCI, Tailscale, GitHub, Grafana) must exist
  before the first apply, so they cannot come from anything Terraform builds.
- The state bucket's S3 keys are created by Terraform and unlock the state that
  records them.
- External Secrets Operator (ESO) depends on an OCI dynamic group, a policy and a
  Vault, all created by Terraform.

### Recommended: SOPS + age

- [ ] The only bootstrap secret is one age private key. Flux decrypts with it
  (`sops-age` Secret in `flux-system`, plus a `decryption: {provider: sops,
  secretRef: {name: sops-age}}` block on the Kustomization). Encryption needs only
  the public key, so Terraform and the user can encrypt without the private key.
- [ ] Secrets are committed as encrypted manifests, so a rebuild needs only git
  plus the age key. This removes OCI Vault, the instance-principal dynamic group
  and ESO (about 140Mi across three pods in an earlier snapshot), and with them
  the unscoped `secret-family` policy finding above.
- [ ] Terraform provider credentials: one SOPS-encrypted env file, used as
  `sops exec-env bootstrap.enc.env 'tofu plan'` (a Justfile recipe). The state
  backend S3 keys come from the same file, which breaks the state-bucket loop.
- [ ] Terraform-generated secrets: write them out as SOPS-encrypted files.
  `josh/terraform-provider-sops` is described as having a managed `sops_file`
  resource with a write-only `content_wo` attribute that never lands in state
  (seen in a search summary only; write-only attribute support in OpenTofu
  1.13.1 not checked). `carlpett/terraform-provider-sops` is the read-side
  alternative.

| Source | Bootstrap secret (made once by hand) | Terraform-generated secret | Consumed as |
|---|---|---|---|
| OCI | API key for the provider | none | env file |
| Object storage | one S3 key made with local state, then migrate the state | later keys from `oci_identity_customer_secret_key` | env file or encrypted Secret |
| Tailscale | OAuth client for the provider | operator OAuth client (`tailscale_oauth_client`) | encrypted Secret |
| GitHub | provider token | Flux deploy key (`github_repository_deploy_key`) | encrypted Secret |
| Grafana | Cloud access policy token (portal only) | stack and remote-write tokens | encrypted Secret |

### Caveats to plan for

- Provider-returned secrets are in Terraform state unless written via a
  write-only attribute. The state sits in object storage with TLS verification
  disabled (see Security). OpenTofu native state encryption may help (from memory,
  not checked).
- Secret zero is the age private key. Keep it on a hardware-backed or
  passphrase-protected key plus an offline backup, and use several recipients (age
  allows this) so that losing one key is recoverable.
- Git history keeps every past ciphertext. If the age key leaks, all past secrets
  are readable, so rotate on leak. Repository visibility on GitHub not checked.
- No automatic rotation or audit trail; a change is a commit.
- In-cluster the secrets are ordinary Kubernetes Secrets.

### Alternatives (only if rotation, audit or dynamic credentials are required)

- Hosted manager (1Password, Bitwarden Secrets Manager): ESO has providers for
  both and Terraform providers exist (per search results). Secret zero becomes a
  machine token in the cluster. Costs: SaaS dependency and possibly money (free
  tier terms not checked).
- OpenBao: reachable from ESO through its Vault provider. Unsealing and extra pods
  make it a poor fit for two small nodes.

### Migration order

- [ ] Create the age key and `.sops.yaml` (several recipients, offline backup).
- [ ] Create the `sops-age` Secret in `flux-system` by hand.
- [ ] Add `decryption` to the Kustomizations that carry secrets.
- [ ] Move `operator-oauth`, `discord` and the future Grafana remote-write secret
  to encrypted manifests.
- [ ] Replace `.env.local` and plain provider credentials with the `sops exec-env`
  flow (Justfile recipe).
- [ ] Remove ESO, the `ClusterSecretStore`, `vault.tf` and the dynamic group
  and policy in `rbac.tf`.
- [ ] Fresh-tenancy order: make the OCI API key and a state bucket with local
  state, then `tofu init -migrate-state` to the S3 backend.

### References

- Manage Kubernetes secrets with SOPS: https://fluxcd.io/flux/guides/mozilla-sops/
- https://github.com/josh/terraform-provider-sops
- https://github.com/carlpett/terraform-provider-sops
- Terraform Provider (Bitwarden): https://bitwarden.com/help/terraform-provider/
- OpenBao - External Secrets Operator: https://external-secrets.io/v1.1.0/provider/openbao/

## Observability: Grafana Cloud and Terraform

Goal: alerts that keep working without a second Prometheus to run, with the
in-cluster Prometheus no longer starving the two small nodes of CPU.

### Measurements (promtool inside the Prometheus pod, 2026-10-05)

- `prometheus_tsdb_head_series` was 66,433; series with a recent sample summed to
  about 61.6k, so only about 7% are stale and garbage collection cannot get near
  10k.
- By job: apiserver 35,465; kubelet 11,809; kube-state-metrics 4,439;
  node-exporter 3,143; Prometheus itself 2,060; kube-proxy 1,714; coredns 858;
  Alertmanager 789; no job label 758; operator 564.
- `_bucket` histogram series total 31,712 (about 48%); 25,753 of them are
  apiserver. The top families are `apiserver_request_duration_seconds_bucket`
  (4,600) and `etcd_request_duration_seconds_bucket` (3,980).
- kube-proxy targets are up (both nodes, port 10249). The scheduler and
  controller-manager have no targets (managed control plane).

### Decide: where alert evaluation lives

- [ ] Option A: Grafana Cloud free tier with a strict allow-list. Free tier is 10k
  active series and 14 days retention. Needs a hand-curated keep-list
  (`write_relabel_configs` on remote write) and rules rewritten to match; new
  series from added targets push the count back up. Plausible but high upkeep.
- [ ] Option B: stay in cluster and fix Prometheus (see "Outstanding in-cluster
  tuning" below). Route the Watchdog alert to an external dead-man's-switch.
- [ ] Option C (recommended earlier): hybrid. Keep in-cluster Prometheus and
  Alertmanager; send only the Watchdog or a handful of `up` series to Grafana
  Cloud for no-data alerting. Stays well under 10k series by construction and
  detects whole-stack failure, which no in-cluster alerting can.
- Prometheus agent mode and vmagent cannot evaluate rules, so they only fit with a
  remote rules engine (Option A). vmsingle + vmalert would be the self-contained
  alternative if in-cluster alerting must stay; VictoriaMetrics resource claims
  were not tested.

### Grafana Cloud facts to carry

- New Grafana Cloud stacks use Grafana-managed alerting; data source-managed
  (Mimir ruler) alerting is not provisioned in new stacks. kube-prometheus-stack
  `PrometheusRule` objects would need importing as Grafana-managed rules
  (`mimirtool` or the import path); not tested.
- Rule count and evaluation limits on the free tier were not found. Unverified.
- Grafana-managed rules can alert on no data (general knowledge of Grafana
  alerting; not verified in the docs), which gives the dead-man's-switch.

### If agent mode is used (Option A only)

- [ ] chart 91.9.0 supports `prometheus.agentMode: true` (renders a
  `PrometheusAgent`). In agent mode: no rule evaluation, no alerts to Alertmanager
  (set `alertmanager.enabled: false` and `defaultRules.create: false`), no local
  query API or UI (the `promtool query instant` approach used for measuring stops
  working), only a short WAL kept locally, and `remoteWrite` is required.
- Sketch (the Secret would come from the SOPS design, not ESO):

      prometheus:
        agentMode: true
        prometheusSpec:
          remoteWrite:
            - url: https://<grafana-cloud-prometheus-endpoint>/api/prom/push
              basicAuth:
                username: {name: grafana-cloud, key: username}
                password: {name: grafana-cloud, key: password}
              writeRelabelConfigs: []   # keep-list to stay under the series cap
      alertmanager:
        enabled: false
      defaultRules:
        create: false

- Switching kinds deletes the `Prometheus` object and its `emptyDir` TSDB.

### OCI Monitoring metrics in Grafana

- OCI Monitoring is an API, not a Prometheus endpoint, so there is nothing to
  scrape. Use Oracle's `oci-metrics-datasource` plugin in Grafana: queries run on
  demand, nothing is ingested, and none of it counts toward the series cap. It is
  said to be installable on Grafana Cloud.
- Grafana Cloud is outside OCI, so instance principals do not work: use a
  dedicated IAM user with an API key and a read-only metrics policy (for example
  `allow group <g> to read metrics in tenancy`; exact syntax not checked). Keep the
  private key in the SOPS design, and expect it in Terraform state.
- `oci_oke` namespace metrics (`apiserver_request_count`,
  `apiserver_response_count`, `kubernetes_node_condition`, `node_state`) cover the
  managed control plane that in-cluster scrapes cannot see. Compute namespaces
  (for example `oci_computeagent`) cover node CPU and memory; exact names not
  checked.
- Not verified: whether Grafana-managed alert rules can query this data source.

### Terraform automation (grafana/grafana provider)

- Provider coverage per Grafana's docs: cloud level (`cloud_access_policy_token`)
  has `grafana_cloud_stack`, `grafana_cloud_stack_service_account` and its token,
  `grafana_cloud_access_policy`; stack level (second provider alias using the
  service account token) has `grafana_data_source`, `grafana_contact_point`,
  `grafana_rule_group`; plugins via `grafana_cloud_plugin_installation`.
- Whether the free plan allows stack creation or service accounts through the API
  is unverified; the docs mention no free-tier restriction.
- [ ] Bootstrap by hand: create the free stack in the portal, and one Cloud Access
  Policy token (scopes `stacks:read`, `stack-service-accounts:write`,
  `accesspolicies:read|write|delete`, `stack-plugins:*`). Pass it in via the
  `sops exec-env` flow; Terraform cannot create it.
- [ ] Look the stack up with a data source rather than creating it, to avoid the
  stack-creation question (a `grafana_cloud_stack` data source is believed to
  exist; check the registry).
- [ ] Quick feasibility test before building anything: create a service account
  token by hand and run `terraform plan` with one `grafana_contact_point`. If the
  stack-level API is reachable on the free plan, the rest works; if not, use the
  fallback below.
- [ ] Remote-write credential: `grafana_cloud_access_policy` (scope `metrics:write`,
  stack realm) plus `grafana_cloud_access_policy_token`, written out as a
  SOPS-encrypted Secret. The stack's remote-write URL and user id attribute names
  were not checked; read them from the provider docs.
- [ ] OCI data source: `grafana_cloud_plugin_installation` (slug
  `oci-metrics-datasource`), the IAM user, group and policy plus
  `oci_identity_api_key` (the repo already has the `tls` provider), then a
  `grafana_data_source`. The plugin's provisioning field names were not checked.
- [ ] Alerting: `grafana_contact_point` (Discord), `grafana_notification_policy`,
  and a small `grafana_rule_group` set (Watchdog no-data, a few OCI `node_state`
  or API rules). Converting the whole kube-prometheus-stack ruleset to
  `grafana_rule_group` is heavy; import with `mimirtool` instead if wanted. The
  Discord webhook URL becomes a Terraform variable (SOPS-backed).

### Fallback: separate cluster over Tailscale

- Only if the provider cannot be used on the free plan. Push (remote write from
  the in-cluster scraper to Prometheus or Mimir on the other cluster via a
  Tailscale egress Service) is simpler than pull, which needs an ingress proxy for
  every scrape target.
- The tailnet ACL tags are the control point; the `tailscale/tailscale` provider
  is already in use.
- That cluster must run outside this tenancy's Always Free allocation, and it
  brings back a second Prometheus and Alertmanager; its own downtime silently
  stops alerts unless a dead-man's-switch watches it.

### Outstanding in-cluster tuning (kube-prometheus-stack HelmRelease)

Already done: dead control-plane scrapers and rules disabled; all
`*NilUsesHelmValues` selectors set to false. Not yet in the HelmRelease:

- [ ] `prometheus.prometheusSpec.resources`: requests cpu 100m, memory 512Mi;
  memory limit 1Gi; no CPU limit. Observed usage was 30m CPU and 340Mi. Check that
  a 100m request still schedules: `KubeCPUOvercommit` was firing and node CPU
  requests were near full.
- [ ] `scrapeInterval` and `evaluationInterval` 60s (default 30s).
- [ ] Storage: the TSDB is an `emptyDir`. The two nodes are in different
  availability domains (AD-1 and AD-3), so an `oci-bv` block volume is pinned to
  one AD and does not survive losing that node unless the replacement lands in the
  same AD; `local-path` is node-pinned; Longhorn replicates across both nodes but
  adds CPU load. `emptyDir` is the only option that recovers from node loss
  without manual steps (at the cost of losing history).
- [ ] Optional Tier 3 (series count): drop `.+_bucket` on the apiserver
  ServiceMonitor (this replaces the chart's default drop list), and disable the
  `kubeApiserverBurnrate`, `kubeApiserverHistogram` and `kubeApiserverSlos` rule
  groups that depend on those histograms.
- [ ] Alert on `prometheus_tsdb_head_series > 10000` as a guard rail if staying
  in-cluster. Prometheus has no setting that caps head series; per-scrape
  `sample_limit` fails the whole scrape instead of trimming it.
- [ ] Route the `Watchdog` alert to an external dead-man's-switch via an
  Alertmanager receiver and route (the current config has only `discord` and
  `null`).

### References

- Create and manage a Grafana Cloud stack using Terraform:
  https://grafana.com/docs/grafana/latest/as-code/infrastructure-as-code/terraform/terraform-cloud-stack/
- Install plugins in Grafana Cloud using Terraform:
  https://grafana.com/docs/grafana-cloud/as-code/infrastructure-as-code/terraform/terraform-plugins/
- Use Terraform to provision alerting resources:
  https://grafana.com/docs/grafana/latest/alerting/set-up/provision-alerting-resources/terraform-provisioning/
- Configure data source-managed alert rules:
  https://grafana.com/docs/grafana/latest/alerting/alerting-rules/create-data-source-managed-rule/
- Import data source-managed rules to Grafana-managed rules:
  https://grafana.com/docs/grafana/latest/alerting/alerting-rules/alerting-migration/
- Oracle Cloud Infrastructure Metrics plugin for Grafana:
  https://grafana.com/grafana/plugins/oci-metrics-datasource/
- Kubernetes Engine (OKE) Metrics:
  https://docs.oracle.com/en-us/iaas/Content/ContEng/Reference/contengmetrics.htm
- Is Grafana Cloud Free? Free Plan Limits & Upgrade Triggers (2026):
  https://costbench.com/software/observability/grafana-cloud/free-plan/
- Prometheus Agent (prometheus-operator docs):
  https://github.com/prometheus-operator/prometheus-operator/blob/main/Documentation/platform/prometheus-agent.md
