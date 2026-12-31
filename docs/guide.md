# Belgo guide

Detailed documentation; see the [README](../README.md) for an overview.

## Data

The inventory lives in YAML files (`locations.yaml`, `networks.yaml`,
`devices.yaml`, `virtual_ips.yaml`, `plans.yaml`, `denylist.yaml`) in
`BELGO_DATA_PATH`, each mapping identifiers to entries. Nothing else is persisted: the same files
always give the same result. Files can be edited by hand (then use *Reload files* in *Settings*)
and versioned with git. See `examples/inventory` for the format.

## Global settings

`config.yaml`, next to the inventory files (see `examples/inventory/config.yaml`),
holds settings that are not about providers. Every key is optional:

* `theme` (`auto`): `auto` follows the system, `light` and `dark` force a theme
  (applies on the next page load).
* `ping.cache_duration` (`15m`): devices are pinged and shown with a dot (green:
  answers, red: a *critical* device does not answer, grey: another device does not
  answer, yellow: checking) on the device page, the device list and Discovery.
  Mark a device critical in its form or with the bulk edit; the Overview only
  counts the critical devices that do not answer, and the device list has a
  *Critical* filter. Unknown devices are pinged as soon as a provider reports them.
  Results are kept per address, in memory only, and reused this long; clicking the
  dot on a device page pings again right away.
* `ping.timeout` (`2s`): how long to wait for an answer.
* `wake_on_lan.ping_interval` (`5s`) / `wake_on_lan.timeout` (`1m`): the *Wake*
  button of an interface (with a MAC address) sends a wake-on-LAN magic packet (UDP
  broadcast on port 9, to `255.255.255.255` and to the broadcast address of the
  interface network), then pings the device this often until it answers or the
  timeout elapses; a notice tells either way, on whatever page is open. Broadcasts
  do not cross routers: Belgo must be on the device's network (host networking in a
  container) unless the router forwards directed broadcasts. With an OPNsense
  provider, the router sends the packet instead (`os-wol` plugin, OPNsense option
  `wake_on_lan`, `true` by default; `false` hides the *Wake* button), so it works
  from any network, a Kubernetes pod included.
* `port_scan.cache_duration` (`1h`) / `port_scan.timeout` (`1s`): a device page
  lists the TCP ports of its addresses that accept connections, among about forty
  common ones (SSH, HTTP(S), SMB, Proxmox, Home Assistant, Plex…). Each check is a
  plain connection closed right away, nothing is sent, eight at a time: no
  privilege needed and nothing that disturbs the device (its services may log a
  closed connection). Results are kept in memory; *Refresh* checks again.
* `amt.idle_timeout` (`15m`), `amt.timeout` (`10s`), `amt.ca_file` (none): Intel
  AMT, see [Intel AMT](#intel-amt).
* `git` (absent: disabled, `git:` alone uses the defaults): versions the data directory. Belgo makes it a git
  repository when it is not one yet and commits changes once the files are left
  alone for `git.commit_delay` (`5m`), and before stopping. Commits are authored by
  `git.author_name` / `git.author_email` (`Belgo` / `belgo@localhost`).
  With `git.remote` (a URL or a remote name), new commits are pushed every
  `git.push_interval` (`1h`) to `git.branch` (the current branch by default).
  Belgo never pulls nor forces: when the remote moved on, the push fails and is
  logged until you reconcile it by hand. Credentials never go in the files: SSH
  remotes use your SSH setup (`GIT_SSH_COMMAND="ssh -i … -o UserKnownHostsFile=…"`
  in a container), HTTPS remotes the `BELGO_GIT_TOKEN` secret (and
  `BELGO_GIT_USERNAME`, `x-access-token` by default; both accept `_FILE`).

## Discovery

Providers are optional and configured in `providers.yaml`, next to the inventory files
(see `examples/inventory/providers.yaml`). Each has a `mode`: `disabled` (not used),
`read` (discovery only, the default) or `write` (discovery and push). Belgo pulls them at boot and on demand,
then suggests what they know and the inventory does not: claim a suggestion to save
it, or ignore it (its MAC addresses go to `denylist.yaml`). Differences with records
already in the inventory are shown as divergences, reconciled manually.

DNS names reported by a provider (Unbound host overrides) that resolve to the
address of a known device without belonging to it in Belgo are listed in *DNS
names*: claiming one preselects the interface holding that address (another device
and interface can be chosen) and adds the name to the interface.

A network can declare its DHCP range (dynamic pool). When it does not, the range
reported by OPNsense (first Kea pool of the subnet) is used, without being written.
Unknown devices whose addresses are all outside that range (static or reserved
addresses) are listed apart, in *Out of DHCP*.

| Provider | Reads | Writes | Secrets |
| --- | --- | --- | --- |
| OPNsense | Kea DHCPv4 subnets, reservations and active leases, Unbound host overrides | Kea reservations, Unbound host overrides; wakes devices (`os-wol`) | `BELGO_OPNSENSE_API_KEY`, `BELGO_OPNSENSE_API_SECRET` |
| AdGuard Home | Persistent and automatic clients (joined by MAC / IP), DNS rewrites | Persistent clients | `BELGO_ADGUARD_USERNAME`, `BELGO_ADGUARD_PASSWORD` |
| Omada (Open API) | Devices (gateway, switches, APs and their uplink), connected clients (AP / switch port, Wi-Fi, Lock to AP, type, vendor, model) | Client names; client type, vendor and model (web API); reconnects Wi-Fi clients | `BELGO_OMADA_CLIENT_ID`, `BELGO_OMADA_CLIENT_SECRET`; optional `BELGO_OMADA_USERNAME`, `BELGO_OMADA_PASSWORD` |
| Home Assistant | Floors and areas (suggested as locations) | Nothing (read only) | `BELGO_HOME_ASSISTANT_TOKEN` |
| Prometheus | Kubernetes pods per node (kube-state-metrics), Docker containers per host (cAdvisor) | Nothing (read only) | optional `BELGO_PROMETHEUS_TOKEN` |
| Proxmox VE | VMs and LXC containers per node, with their MAC addresses | Nothing (read only) | `BELGO_PROXMOX_TOKEN_ID`, `BELGO_PROXMOX_TOKEN_SECRET` |

Omada uses its official Open API: create an application in client mode in the
controller (Settings > Platform Integration > Open API) and give Belgo its client ID
and secret, plus the Omada ID shown with it (`omada_id`).

Pushes also set each client's type (from the device kind), vendor (`Brand`
metadata) and model (`Model` metadata); a value Belgo does not have keeps Omada's.
The Open API cannot change them, so Belgo logs into the controller's web API like
its interface does: give it a controller account with `BELGO_OMADA_USERNAME` and
`BELGO_OMADA_PASSWORD`, otherwise these changes are reported as skipped. Claiming a
client Omada recognised prefills its kind, brand and model.

The device page shows how Omada sees the device (Wi-Fi or switch port, type,
vendor, model). Wi-Fi clients have a *Reconnect* button (Omada in `write` mode).

Home Assistant floors become `floor` locations and areas become `room` locations
inside their floor. A claimed location keeps the link in `home_assistant_id`
(`floor/<floor_id>` or `area/<area_id>`), so a rename or a move to another floor in
Home Assistant shows as a divergence. Existing locations with the same name are
recognised without link. The token is a long-lived access token (profile > Security);
a non-administrator user is enough (registries are read over the WebSocket API).

Every provider accepts `interval` (`30s`, `5m`, `1h`…) to be pulled periodically:
new devices show up in Discovery and devices moving between access points are
followed.

Each device becomes an AdGuard Home persistent client named after it and identified
by its MAC and IP addresses. Existing clients (matched by address, else by name) are
updated without touching their other settings (filtering, blocked services,
ClientIDs…). The `device_*` tag follows the device kind and Belgo tags AdGuard
supports (`os_linux`, `user_child`…) are added. DNS rewrites are read, never written.

Every secret can also be given as a file with the `_FILE` suffix (Docker / Kubernetes
secrets). Pulls and pushes log `debug` when they start, `info` on success and `error`
on failure.

### Hosting providers

Prometheus and Proxmox VE show what runs on the hosts right now on the *Hosting*
page; this is never saved to the files.

```yaml
providers:
  prometheus:
    url: http://grafana.home.lan:3000   # or Prometheus itself: http://monitor.home.lan:9090
    datasource_uid: afw2akionwj5se      # through Grafana's data source proxy; omit for Prometheus
    namespaces: [homelab, monitor]      # pods followed, all when absent
    instances:
      "cadvisor:8080": monitor          # scrape targets whose host name is no device name
  proxmox:
    url: https://hal.home.lan:8006
    verify_tls: false
```

- **Prometheus** reads metrics already scraped: `kube_pod_info` (pods per node,
  joined to devices by the node's internal IP, else its name) and cAdvisor's
  `container_last_seen` (containers per scrape target, joined by host name, IP, or
  `instances`). Through Grafana, use a service account (role *Viewer*) token as
  `BELGO_PROMETHEUS_TOKEN`. Pods are grouped by application: the
  `app.kubernetes.io/instance` label when kube-state-metrics exports it
  (`metricLabelsAllowlist: ["pods=[app.kubernetes.io/instance]"]` in its Helm values),
  else their Deployment / StatefulSet / DaemonSet; containers by Compose project.
  Each Kubernetes / Docker host (one per row) nests its pods / containers under
  collapsible groups (with their count; bare pods and containers outside Compose stay
  at the top), lists its first 10 entries and expands; the *Application* filter keeps
  one application, its groups open. cAdvisor must see the
  Docker engine: with Docker's containerd image store, pass
  `--containerd=/var/run/docker/containerd/containerd.sock` (otherwise containers have
  no `name`). Scrape targets matching no device are listed as unknown hosts.
- **Proxmox VE** reads `/cluster/status`, `/cluster/resources` and each guest's
  configuration, joining guests to devices by MAC address. A guest running on another
  node than its device's host is a divergence; the device page and the Hosting page
  show where it runs with a *Set host* button (never applied automatically). Create a
  read-only token on any node:

  ```sh
  pveum user add belgo@pve --comment "Belgo (read only)"
  pveum acl modify / --users belgo@pve --roles PVEAuditor
  pveum user token add belgo@pve belgo --privsep 0
  ```

  then set `BELGO_PROXMOX_TOKEN_ID=belgo@pve!belgo` and `BELGO_PROXMOX_TOKEN_SECRET`
  to the secret shown once. With `--privsep 1`, also run `pveum acl modify /
  --tokens 'belgo@pve!belgo' --roles PVEAuditor`.

### Pushing

Saving a device (or its *Push* button) pushes its DHCP reservations and DNS names to
the providers in `write` mode: missing entries are created, differing ones updated
and other devices are left untouched. The last push of each provider is shown in
*Discovery*.

The only deletion is opt-in: with `delete_reservation: interface_deletion` in the
OPNsense options (default `never`), when a device is deleted, or loses an interface
or a MAC address, the Kea reservations of the MAC addresses the inventory no longer
has are deleted from OPNsense (`write` mode only; a MAC address moved to another
device meanwhile is kept). Unbound host overrides, AdGuard Home clients and Omada names are never
deleted.

DNS names belong to an interface address: a short name gets the network domain
(`plex` → `plex.home.lan`), a name with a dot is used as is. The device hostname only
names DHCP reservations, it never creates a DNS record. Names duplicated in Unbound
are shown in *Overview* and never written until fixed in OPNsense.

## Intel AMT

The port scan also checks the Intel AMT ports (16992 to 16995, 623, 664). When the
WS-Management port answers with AMT's `Server` header (`Intel(R) Active Management
Technology 11.8.55.3510`, `Intel(R) Standard Manageability 9.1.45` or `AMT`), the
device page shows an *Intel AMT* card. Nothing is stored: the card comes back with
the next scan. AMT shares the host's address, so the host may look reachable while
its system is off.

Every action asks the AMT account (`admin` by default) and its password, used for
that action only: never stored, never logged, never on a command line.

* *Open the console*: serial over LAN with `amtterm`, in a terminal on
  `/devices/<id>/console`. The console belongs to you and keeps running when you
  leave the page (come back from the card's *Back to the console*); it closes with
  *Close the console*, or after `amt.idle_timeout` without typing (output does not
  count). The host must send its console to AMT's serial port (BIOS redirection,
  kernel `console=ttyS<n>,115200`). Consoles live in memory: restarting Belgo
  closes them.
* *Read status*: power state, firmware, machine, BIOS, processor and memory.
* *Power on*, *Power off*, *Reset*, *Power cycle*: hard actions, confirmed in the
  dialog; a critical device needs an extra checkbox.

Firmware older than the fix of CVE-2017-5689 (login without password, AMT 6 to
11.6) gets a warning. Plain ports are used when open; when only the TLS ports are
(16993 / 16995), set `amt.ca_file` to the PEM certificate of the CA that signed the
AMT certificates (amtterm verifies it, TLS 1.2, host name not checked). Not verified
on real hardware: TLS, power actions, the information fields; the detection and the
Digest challenge were checked on the owner's machines, the rest against a fake AMT.

## Logical ranges

A network can name parts of itself (`.1`–`.5` routing, `.10`–`.20` servers, `.70`–`.110`
IoT…) in its form. A range tied to device kinds (one or several, e.g. *Media* and
*Gaming*) suggests addresses: choosing one of those kinds for a device (or adding an
interface to it) fills its interfaces without address, or outside the range (a new
device without interface gets one), with the first address of the range nothing uses
(inventory, virtual IPs, gateways, and every address providers report). The hint
under the field tells where it comes from; edit it freely.

A DHCP reservation on an address OPNsense already reserves for another MAC address
is refused by the device form (the push would fail).

## Virtual IPs

Addresses that are not machines (a MetalLB or kube-vip load balancer address, a
keepalived floating address) live in `virtual_ips.yaml`: name, IP, network, kind,
owner device (the cluster or host answering for it) and DNS names. Their DNS names
are pushed as Unbound host overrides like device ones; they never get a DHCP
reservation nor a client name. Discovery recognises them: the MAC address a client
table reports with a virtual IP (whichever node answers right now) never ties it to
that node, DNS names pointing to it can be claimed for it, and an unknown address
can be claimed as a virtual IP. Load balancer addresses often ignore pings: one
accepting TCP connections counts as answering.

## Routing

Network devices (`kind: network`) have a role: gateway, switch or access point. They
form the *Routing* tree, with the devices connected to each. A device is connected
where its interface's *Switch* says, or where Omada sees it right now (live, never
written to the files). Unmanaged switches are devices without interface: their
"Plugged into" field links them to the upstream switch and port. Each device page shows its network path up to the gateway. OPNsense
announces itself as the gateway of its Kea subnets.

## Home plan

*Plan* draws the home level by level (rooms made of rectangles on a centimetre grid,
doors and openings on walls, levels stacked or half a level up, each with its own
heights) and places devices in rooms: on the floor, on a wall at a height, or
floating, as a point or a box (width, depth, height). Rooms can be anchored to each
other so they follow their parent. The plan is stored in `plans.yaml`; nothing else
refers to it. The 3D view filters devices by kind, can hide the exterior walls, the
device labels and the room names, remembers the camera in the browser, and a click
on a device draws its network path. Hosted devices (VMs, containers) are where
their host is and are not placed.

## Languages

The interface is in English and French and follows the browser language. The
*Settings* page (the user button at the bottom of the menu) forces a language for
this browser (kept in its local storage).

## API

GraphQL endpoint: `POST /graphql` (JSON body `{"query": …, "variables": …}`).
It is a thin entry point: the logic lives in `Belgo.Api`, which another transport
could reuse.

**API keys** are generated on the *Settings* page (*API keys*): a name (lowercase
letters, digits, `-`, `_`) gives a secret shown **once**; only its SHA-256 hash goes
into `api.yaml`, next to the inventory files (committed by the git versioning).
`api.yaml` is read at start and by *Reload files* (Settings), never watched.

```yaml
# api.yaml
api_keys:
  app_one: "<sha-256 of the key, lowercase hex>"
  second_app: "<sha-256 of the key, lowercase hex>"
```

A key can also be added by hand: `printf '%s' "$KEY" | sha256sum`. Requests send
`Authorization: Bearer <key>`; without a known key the answer is `401`. Each request
logs the key name (`info`: `[api] [app_one] POST /graphql`; refused ones: `warning`).
`/graphql` is not behind the Authelia headers: the proxy must let it through
(Authelia bypass rule) since callers authenticate with their key.

```graphql
query { devices(search: "burns") { id name hostname kind interfaces { mac ip } } }

mutation { wakeOnLan(deviceId: "burns-node") { status device { id name } } }
```

* `devices(search: String)`: devices matching the global search (name, hostname,
  MAC, IP, DNS names, tags…, best matches first); every device without `search`.
* `wakeOnLan(deviceId: String!)`: sends the magic packet to the first interface of
  the device with a MAC address, the way the device page does (OPNsense when it
  handles wake-on-LAN, else a broadcast). `status`: `WATCHING`, `ALREADY_WATCHING`
  or `NOT_WATCHED`. It answers once the packet is sent, **without waiting** for the
  device to boot; errors carry `extensions.code` (`DEVICE_NOT_FOUND`,
  `NO_MAC_ADDRESS`, `DISABLED`…).

## Configuration

| Variable | Default | |
| --- | --- | --- |
| `BELGO_DATA_PATH` | – | Directory of the inventory files (`/data` in the image) |
| `BELGO_AUTHENTICATION` | `trusted_headers` | `trusted_headers` (Authelia) or `static` |
| `BELGO_STATIC_USERNAME` / `BELGO_STATIC_NAME` | `admin` / `Administrator` | User of the `static` mode |
| `SECRET_KEY_BASE`, `LIVE_VIEW_SALT` | – | Phoenix secrets |
| `APP_HOST`, `PORT` | `http://localhost:4000`, `4000` | Public URL and listening port |
| `BELGO_LOG_LEVEL` | `info` | `debug`, `info`, `warning` or `error` (release only) |
| `BELGO_GIT_REMOTE` / `BELGO_GIT_BRANCH` | – | Override `git.remote` / `git.branch` of `config.yaml` (one branch per instance sharing the data repository) |
| `BELGO_EXTRA_CA_FILE` | – | PEM file of extra CA certificates trusted by the providers, see [Private CA](#private-ca) |

### Private CA

Providers served with a certificate from a private CA (a homelab root CA, step-ca,
an OPNsense trust authority…) are verified without `verify_tls: false`: point
`BELGO_EXTRA_CA_FILE` at a PEM file holding the CA certificate(s) (one or more,
other PEM entries ignored). They are trusted **in addition** to the system CAs, by
every provider verifying its certificate (OPNsense, AdGuard Home, Omada, Home
Assistant, Prometheus / Grafana, Proxmox); the hostname is still checked, so the
provider `url` must match a name of its certificate. `verify_tls: false` still
skips verification entirely.

The file is read on the first request and again whenever it changes (modification
time or size). A missing, unreadable or certificate-less file is logged (`error`,
`[tls]`) and the system CAs are used alone: Belgo keeps running, and providers
behind the private CA fail until it is fixed.

```sh
docker run … -v /srv/belgo/homelab-ca.pem:/etc/belgo/ca/ca.crt:ro \
  -e BELGO_EXTRA_CA_FILE=/etc/belgo/ca/ca.crt nboisvert/belgo
```

On Kubernetes, see the chart's `extraCaCertificates`. git (data repository
versioning, the chart's clone) keeps the image's bundle: a remote behind the private
CA needs `GIT_SSL_CAINFO` (it **replaces** git's bundle) set to a file holding the
system and private CAs.

### Authentication

Belgo does not handle credentials. Put it behind Authelia's forward auth: the
`Remote-User`, `Remote-Name`, `Remote-Email` and `Remote-Groups` headers are
trusted. Belgo is meant for the internal network only, reached through the proxy.
`/health` is not authenticated, for probes.

## Deployment details

The image runs as `nobody` (65534) and expects a writable volume on `/data`.

Belgo pings devices (iputils `ping`, `BELGO_PING_PATH`). As `nobody`, this
needs unprivileged ICMP: on Kubernetes, allow it with the safe sysctl
`net.ipv4.ping_group_range: "0 2147483647"` in the pod `securityContext.sysctls`
(or grant `CAP_NET_RAW`). Most systemd hosts already allow it.

## Docker

Released images are on Docker Hub as `nboisvert/belgo`, tagged with their version
(`0.1.0`) and `latest`. Generate the Phoenix secrets once and keep them (changing
them signs everyone out):

```sh
openssl rand -base64 64   # SECRET_KEY_BASE
openssl rand -base64 24   # LIVE_VIEW_SALT
```

The image runs as `nobody` (65534): the data directory must be writable by it.

```sh
mkdir -p /srv/belgo && sudo chown 65534:65534 /srv/belgo

docker run -d --name belgo --restart unless-stopped \
  -p 4000:4000 \
  -v /srv/belgo:/data \
  -e SECRET_KEY_BASE=… \
  -e LIVE_VIEW_SALT=… \
  -e APP_HOST=https://belgo.home.lan \
  --sysctl net.ipv4.ping_group_range="0 2147483647" \
  nboisvert/belgo:latest
```

* The `sysctl` lets `nobody` ping devices (unprivileged ICMP); without it, every
  device shows as not answering. Recent Docker versions (20.10+) already set it,
  stating it keeps older engines and other runtimes working.
* Wake-on-LAN broadcasts do not leave a bridged container: use `--network host`
  (then `-p` is ignored and Belgo listens on `PORT`), or let OPNsense send them
  (`wake_on_lan` option of the provider).
* Provider secrets are environment variables (`-e BELGO_OPNSENSE_API_KEY=…`), or
  files with the `_FILE` suffix (Docker secrets).
* `-e BELGO_AUTHENTICATION=static` skips Authelia to try Belgo out: anyone reaching
  the port is then the static user.
* An empty `/data` starts an empty inventory; `examples/inventory` shows the format.

The same with Docker Compose:

```yaml
services:
  belgo:
    image: nboisvert/belgo:latest
    restart: unless-stopped
    ports:
      - "4000:4000"
    volumes:
      - /srv/belgo:/data
    environment:
      SECRET_KEY_BASE: …
      LIVE_VIEW_SALT: …
      APP_HOST: https://belgo.home.lan
    sysctls:
      net.ipv4.ping_group_range: "0 2147483647"
```

To build the image locally instead: `just docker-build` (`nix build .#dockerImage`,
then `docker load`; the image is `belgo:<version>`).

## Kubernetes

The Helm chart lives in `charts/belgo` (its own `version`, its `appVersion`
follows `VERSION`; `just chart-check` lints it, runs its unit tests in `charts/belgo/tests`
and validates the examples of `charts/belgo/ci` against the Kubernetes schemas).
CI publishes each chart version once to `oci://ghcr.io/nicklayb/charts/belgo`. It does not depend on a GitOps tool: install it with `helm`,
kustomize `helmCharts` (`repo: oci://ghcr.io/nicklayb/charts`), Flux or Argo CD.
Every namespaced resource sets `metadata.namespace` to the release namespace
(kustomize does not apply its `namespace` to rendered charts otherwise).

```sh
kubectl create namespace belgo
kubectl --namespace belgo create secret generic belgo \
  --from-literal=SECRET_KEY_BASE="$(openssl rand -base64 64)" \
  --from-literal=LIVE_VIEW_SALT="$(openssl rand -base64 24)" \
  --from-literal=BELGO_GIT_TOKEN=…
helm install belgo oci://ghcr.io/nicklayb/charts/belgo --version <version> \
  --namespace belgo --values my-values.yaml
```

What the chart does, and why:

* **One replica, `Recreate`.** The files are the state, owned by one process: the
  chart never scales Belgo nor runs two pods on the volume.
* **`/data` on a PersistentVolumeClaim** (default StorageClass, `ReadWriteOnce`,
  kept by `helm uninstall`), or `persistence.existingClaim`.
* **Secrets never in the values:** `existingSecret` (required) is loaded as
  environment variables; it holds `SECRET_KEY_BASE`, `LIVE_VIEW_SALT`, provider
  secrets and `BELGO_GIT_TOKEN`. Create it by hand or with any secret tool (SOPS,
  Sealed Secrets, External Secrets).
* **Data repository:** `git.remote` / `git.branch` set `BELGO_GIT_REMOTE` /
  `BELGO_GIT_BRANCH` (git itself is enabled by `config.yaml`). With
  `git.clone.enabled`, an init container clones the repository into an empty
  volume on the first start, from `git.clone.sourceBranch` (e.g. `main`) onto
  `git.branch` (e.g. `cluster`); an existing repository is never touched, and
  Belgo never pulls. SSH remotes: mount a key with `extraVolumes` /
  `extraVolumeMounts` and set `GIT_SSH_COMMAND` in `extraEnv`.
* **Hardened:** runs as 65534 with `fsGroup` (writable volume), read-only root
  filesystem (an `emptyDir` on `/tmp`, also `HOME`), no capability, no service
  account token; the safe sysctl `net.ipv4.ping_group_range` lets it ping.
* **Probes** on `/health` (not authenticated).
* **Private CA:** `extraCaCertificates.configMap` or `.secret` (not both) names the
  object and `extraCaCertificates.key` (default `ca.crt`) the key holding the PEM;
  it is mounted read-only at `/etc/belgo/ca/ca.crt` and passed as
  `BELGO_EXTRA_CA_FILE` (see [Private CA](#private-ca)). An updated ConfigMap /
  Secret reaches the pod after kubelet's sync and is picked up without restart.
* **Exposure is yours:** a standard `Ingress` (`ingress.className`, free
  `annotations`, templated) for any controller, or a Gateway API `HTTPRoute`
  (`httpRoute.parentRefs`), both off by default. `extraObjects` renders any other
  manifest with the release (a Traefik `Middleware`, a `NetworkPolicy`…).
  `apiIngress.enabled` adds a second `Ingress` for `/graphql` (`apiIngress.path`)
  with its own `annotations`, so the API can skip the forward auth of the main one
  (API keys authenticate it); class, hosts and TLS default to those of `ingress`.
  `hostNetwork: true` lets Wake-on-LAN broadcasts reach the LAN (not needed when
  OPNsense sends them, see its `wake_on_lan` option).
* `values.schema.json` rejects unknown keys and invalid values at install time.

Traefik with Authelia (`charts/belgo/ci/traefik-authelia-values.yaml`): the
chart's `Middleware` forwards each request to Authelia and passes its `Remote-*`
headers on, the Ingress annotation attaches it.

```yaml
existingSecret: belgo
ingress:
  enabled: true
  className: traefik
  annotations:
    traefik.ingress.kubernetes.io/router.middlewares: '{{ .Release.Namespace }}-belgo-authelia@kubernetescrd'
  hosts:
    - host: belgo.home.lan
      paths:
        - path: /
          pathType: Prefix
extraObjects:
  - apiVersion: traefik.io/v1alpha1
    kind: Middleware
    metadata:
      name: belgo-authelia
    spec:
      forwardAuth:
        address: http://authelia.authelia.svc.cluster.local/api/authz/forward-auth
        trustForwardHeader: true
        authResponseHeaders: [Remote-User, Remote-Groups, Remote-Email, Remote-Name]
```

Belgo trusts those headers from anyone who reaches it: keep the Service internal
(`ClusterIP`), and restrict it to the ingress controller with a `NetworkPolicy`
if other workloads share the cluster.

## Releasing

The version lives in `VERSION` (read by `mix.exs`, `flake.nix`, the Justfile and CI).
To release, bump it and merge into `main`. `just bump patch | minor | major` follows
semver (`1.4.3` → minor → `1.5.0`, `1.6.3` → major → `2.0.0`) and bumps the chart's
`appVersion` and `version` with it; `just bump-chart <level>` bumps the chart alone.

* Pull requests to `main` run `just check` (format, warnings, Credo, tests) in the
  Nix dev shell (`.github/workflows/test.yml`).
* Every push to `main` runs the same checks, then, only when no GitHub release exists
  for `VERSION`, builds the image with Nix, pushes it to Docker Hub
  (`<version>` and `latest`) and creates the release `<version>` with generated
  notes (`.github/workflows/release.yml`). A push without version bump releases
  nothing.
* The Helm chart is versioned on its own (`charts/belgo/Chart.yaml` `version`).
  After the image job, every push to `main` publishes it to
  `oci://ghcr.io/nicklayb/charts` (`just release-chart`, `GITHUB_TOKEN` with
  `packages: write`) only when the tag `chart-<version>` does not exist, then
  creates that tag. Pull requests changing `charts/belgo` must bump its version
  (`just chart-version-bumped`); `just chart-check` requires `appVersion` to equal
  `VERSION`, so a new app version is also a new chart version.
* The repository needs the `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` secrets (a
  Docker Hub access token with write access to `nboisvert/belgo`).

By hand: `docker login`, then `just release-docker` builds, tags and pushes the
current version (`BELGO_DOCKER_REPOSITORY` overrides `nboisvert/belgo`).
