# Phase 3: pipelines and traffic, in simple words

## 1. How a request reaches ShopFlow on AKS

**You do not change the ShopFlow Service to `LoadBalancer`.** Keep it `ClusterIP`.
Only **Traefik's** Service is `LoadBalancer`. Azure saw that and already created a load balancer with a public IP,
and the DNS name `shopflow.centralindia.cloudapp.azure.com` points to it.

```
Browser
  |  1. DNS: shopflow.centralindia.cloudapp.azure.com -> public IP
  v
Azure Load Balancer          (created by AKS for Traefik's Service)
  |  2. sends the TCP connection to one of your 2 nodes
  v
AKS node
  |  3. forwards it to the Traefik pod (it may be on the other node)
  v
Traefik pod                  (the Ingress controller; reads the Ingress rules)
  |  4. host and path match -> Service shopflow-blue (or green)
  |     sticky cookie "shopflow_route" -> always the same pod
  v
shopflow-blue-0 or -1 :8080  (Spring Boot; writes the audit log to its own Azure disk)
```

**So the load balancer is before the Ingress.**

| Thing | What it is | Do user packets go through it? |
|---|---|---|
| Azure Load Balancer | Network entrance (only knows IP and port) | Yes, first |
| Traefik pod | Web router (knows host, path, cookies) | Yes, second |
| Ingress | A rule book that Traefik reads | No, it is configuration |
| ShopFlow ClusterIP Service | The list of healthy pods of one colour | Traefik reads the list and calls the pod directly |
| Headless Service | A fixed DNS name for each pod | No |

Why not `--set service.type=LoadBalancer`? You would get a second public IP (extra cost) that skips Traefik:
no sticky cookie (the cart seems to lose items) and no place to switch blue/green.

| Request | What happens |
|---|---|
| `/`, `/electronics`, `/cart` | Load balancer → Traefik → your pod → 200 |
| `/books` (unknown page) | Same route; ShopFlow returns its own 404 page |
| The public IP without the DNS name | No Ingress rule matches → Traefik's 404 |
| `/actuator/prometheus` | 404: Actuator is on port 8081, which the Service does not expose |
| Health probes | The kubelet on the node calls the pod directly. No load balancer |
| Pipeline smoke test before a switch | A tunnel (`kubectl port-forward`) through the Kubernetes API |
| `https://` | Not set up. A real certificate is a later improvement |

Today the public URL returns Traefik's 404, because no ShopFlow Ingress exists yet.

## 2. Your build pipeline

[pipelines/build.yml](../../pipelines/build.yml) is your own draft (Compile, Test, Build, Docker) with two additions:
the Docker job names the run after the image tag, and saves `build-info.json` as a build artifact.

- `fullImage`: a variable with the full image name, used in the file.
- `printf ... > build-info.json`: writes one line of JSON with the image, Git commit and build ID.
- `publish:`: keeps the file with the run, so you can download it from the run's summary page.

Keep the `variables:` block at the top: the Docker steps need `imageTag` and `imageRepo`.

The first step of the Docker job is what connects the build to the release:

```yaml
    - bash: echo "##vso[build.updatebuildnumber]$(imageTag)"
      displayName: 'Name this run after the image tag'
```

It tells Azure DevOps "call this run 1.0.5". `release.yml` reads that name when you keep `latest-build`.

Improvements for later:

| Now | Why change it | Change |
|---|---|---|
| `trigger:` then `- none` | Means "a branch called none" | `trigger: none` |
| No `pr:` line | A pull request on your public repo can start it on your agent VM | `pr: none` |
| Compile, Test, Build stages | Maven repeats the work, and again inside the Dockerfile | One `mvn verify` |
| Test results not published | You cannot see them in Azure DevOps | `PublishTestResults@2` |
| No image scan (required by the plan) | Vulnerable images reach GHCR | Trivy, added later |

**When you add Trivy:** some releases were compromised in March 2026 (0.69.4 to 0.69.6), so check
`trivy --version` against the
[official advisory](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23).

## 3. Release pipeline

### 3.1 What the plan requires

| Requirement | Where |
|---|---|
| Separate from the build | `release.yml` |
| Image from GHCR, chart from GHCR | `release.yml` |
| AKS overlay: root `values-aks.yaml` (replaces `deployment/values.yaml`) | `release.sh deploy` |
| Deploy only to the inactive colour | `release.sh pick-slot` |
| Wait for the StatefulSet; check PVCs and probes | `release.sh verify` |
| Smoke test before any user traffic | `smoke-test.sh` |
| Record colour, tag, sequence and time | `release.sh record` |
| Never delete the live StatefulSet or its PVCs | Only the inactive release is upgraded |
| Traffic moves only when you run a switch | 3 switch pipelines |
| Rollback to previous or a chosen version | Designed in 3.6, **not written yet** |
| Maintenance page | Designed in 3.7, **not written yet** |
| HPA: 2 to 5 pods at 60% CPU | `values-aks.yaml` |

### 3.2 Order of values (the later one wins)

1. The chart's `values.yaml` (defaults)
2. Your root `values-aks.yaml`
3. `--set` in the pipeline: image repository, tag, colour, `ingress.enabled=false`

Lists are replaced, not merged. The chart's own `values-aks.yaml` is no longer used by the pipeline.

### 3.3 The steps of `release.yml`

| Step | What it does | Why |
|---|---|---|
| Log in to AKS, check | Uses the `aks-shopflow` connection, then checks the node names start with `aks-` | Never deploy to the wrong cluster by mistake |
| Log in to GHCR | Uses `ghcr-pull` | To read the image and the chart |
| Choose the tag | The tag you type, or the newest build (read from the build run's name) | Fail early |
| Download the chart | `helm pull oci://...` | The same packaged chart every time |
| Namespace and pull secret | Creates `ghcr-pull-secret` | AKS nodes also need to log in to GHCR |
| Find the inactive slot | Reads `shopflow.io/active-slot` on the Ingress | No Ingress yet means blue |
| Deploy | `helm upgrade --install shopflow-<slot>` with `--wait` | Blue and green are two separate Helm releases |
| Verify | All pods Ready, PVCs Bound, no restarts | Restarts mean a probe or the app failed |
| Smoke test | Version on the page, two health URLs, `/books` = 404 | Proves the right version really answers |
| Record | Adds annotations to the StatefulSet | Only verified colours get them |

`$(name)` in the YAML is filled in by Azure DevOps before bash runs. In the scripts, the same variables arrive
as `$NAME` (uppercase). `$(kubectl ...)` in a script is normal bash: run a command and use its output.

### 3.4 Blue-green in one picture

```
                 Ingress "shopflow"  (one, shared, changed only by switch pipelines)
                     |
          +----------+-----------+
          v                      x (no traffic)
  Release shopflow-blue    Release shopflow-green
  StatefulSet, 2 Services,  StatefulSet, 2 Services,
  HPA, 1 disk per pod       HPA, 1 disk per pod
```

- **PVCs stay** when a colour is redeployed or even uninstalled, and the next deployment reuses them.
  `Retain` also keeps the Azure disk, which keeps costing money until you delete it.
- **StatefulSet rolling update alone is not blue-green:** pods are replaced one by one, old and new versions mix,
  and a broken pod can block the update. With blue-green the old version stays untouched.
- **If the inactive slot gets stuck** after a bad release, delete its **pods** (never its PVCs) and run the release again.
- **Cost:** both colours run all the time (at least 4 pods, 4 disks).
- **Carts and orders are lost at a switch**, because they live in pod memory.

### 3.5 The three switch pipelines

`latest`, `blue` and `green` share [switch-steps.yml](../../pipelines/switch-steps.yml).

1. Choose the colour (`latest` = the highest `deployment-sequence`).
2. Check it: verified, right image tag, all pods Ready, Service selects only its own pods, smoke test.
3. Apply the Ingress with the new backend: `service.name: shopflow-blue` becomes `shopflow-green`.
4. Smoke test the public URL. If it fails, switch back automatically.
5. Record the live version and the previous one on the Ingress.

No StatefulSet is ever changed or deleted. To require an approval, add it to the `shopflow-live` environment.

### 3.6 Rollback (next, after the first release works)

- `rollback-shopflow`, parameter `version`, default `previous`.
- `previous` is read from the Ingress annotation `shopflow.io/previous-version`. If it is empty, the pipeline
  fails; it never guesses.
- It then runs the same steps as a release (inactive slot). Traffic moves only when you run `switch-latest`.
- A dropdown with all old versions is not possible: Azure DevOps YAML parameter lists are fixed text and cannot
  be filled from GHCR. A typed version, checked against GHCR, is the practical choice.
- Until it exists, running `release.yml` with an older tag does the same job.

### 3.7 Maintenance (next)

- A small separate web server (Deployment + Service `shopflow-maintenance`) that shows
  "ShopFlow is currently undergoing scheduled maintenance. Please check back soon." on every path.
- Check it is Ready, point the Ingress at it, keep the `active-slot` annotation, leave blue and green running.
- Return with `switch-latest`. Unknown pages show the maintenance text during maintenance and 404 again after.

### 3.8 HPA

- AKS already runs metrics-server, so install nothing. Prometheus is not needed for CPU scaling.
- 60% is measured against the CPU **request** (250m), averaged over the pods of one colour.
- Each new pod gets its own new disk. Scaling down keeps the disks.
- Watch it with `kubectl get hpa -n shopflow` and `kubectl top pods -n shopflow`.

## 4. What you set up once

1. In [pipelines/variables.yml](../../pipelines/variables.yml), check the chart name and version against your
   GitHub Packages page. Your local chart is still called `shopflow-test-helm-chart` 0.4.0.
2. In [pipelines/release.yml](../../pipelines/release.yml), set `source:` to the name of your build pipeline.
3. Service connections: `ghcr-pull` (your build also pushes with it, so it holds a write token) and `aks-shopflow`.
   The agent `agent-1` is an Ubuntu 24.04 VM in Azure and needs: JDK 21 and Maven (build stages), Docker that the
   agent user may run, and `kubectl`, `helm` and `curl` (release and switch; tested with Helm 4.3).
4. Copy `build.yml` into your `azure-pipelines.yml`. Commit and push `pipelines/` and `values-aks.yaml`:
   the agent only sees what is on GitHub.
5. In Azure DevOps create one pipeline for each YAML file ("Existing Azure Pipelines YAML file").
   Click **Permit** when the first run asks for access.
6. Run in this order: **build → release → switch-latest**.

Your repo is public, so committing `variables.yml` also publishes your demo URL.

## 5. What is tested and what is not

Tested on 2026-12-27 on a temporary kind cluster (deleted afterwards), with Traefik and local images:
`release.sh`, `smoke-test.sh` and `switch-ingress.sh`: first release, switch, second release, switch both ways,
automatic switch-back, redeploy of a slot with the same PVCs, unverified slot ignored, and the failure cases
(wrong cluster, missing tag, unreachable cluster, no release yet). `mvn verify`: 93 tests passed.

**Not tested:** anything that only exists in Azure DevOps or GHCR: the tasks (`Docker@2`, `Kubernetes@1`,
`KubernetesManifest@1`), `helm pull` from GHCR, the pull secret, the YAML templates and variables, Azure disks and the real load balancer route. Expect to fix small things on the first run.

For production you would also give the pipeline a limited Kubernetes identity instead of the cluster admin
kubeconfig (it needs rights to create a StorageClass), and add TLS.

## 6. Interview lines

- "The load balancer brings traffic to Traefik; the Ingress only tells Traefik where to send it."
- "Blue and green are two Helm releases. Releasing never moves traffic; a switch changes one line in the Ingress."
- "A slot is marked verified only after its smoke test, so 'switch to latest' cannot pick a broken deployment."
- "Images and charts are versioned and immutable, so rollback is deploying an older tag."
