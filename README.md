# MuPIF demo infrastructure

All central services of a [MuPIF](https://github.com/mupif/mupif) platform in one Docker container, for
demonstration and training:

* **MuPIF DB**: MongoDB, the REST API with the Entity Data Model (EDM) of Digital Twins, and the workflow scheduler;
* the **Pyro name server** and example model servers;
* the **monitor** of the platform, and the **safe API** it reads;
* **DT Explorer** (Digital Twin Explorer), the browser tool exploring the Digital Twins stored in MuPIF DB;
* an Apache proxy serving all of them on port 80, with a landing page;
* optionally a WireGuard VPN connecting model servers elsewhere ([Wireguard config](#wireguard-config)).

It is intended solely for demonstration and training. For production, a distributed setup secured within a private
VPN is recommended.

## Quick start

```bash
docker build -t mupif/demo_infrastructure .
docker run -d --name mupif-demo -p 8080:80 mupif/demo_infrastructure
```

Open <http://localhost:8080/> (the services take about a minute to start). The browser tools need an account: use
the [demo account](#demo-account) shown on the landing page (`demo@mupif.org`, password `mupif-demo`).

`make` builds and starts it with `docker compose` (`container.yml`, port 80), with the configuration described below.

## Interfaces

The landing page links the interfaces of the platform:

![Landing page](doc/screenshots/landing-page.png)

| Interface | Address | |
|---|---|---|
| Monitor | `/mon/` | Services, schedulers, executions, model servers and the VPN of the platform |
| DT Explorer | `/api/dt_explorer/` | The Digital Twins stored in MuPIF DB: entities, their links, and the workflow executions which produced and used them ([DTExplorer](https://github.com/mupif/DTExplorer)) |
| REST API | `/api/docs` | The documentation of the REST API of MuPIF DB, with requests that can be tried |
| Workflow Editor, Model API Generator, MuPIF Documentation | mupif.org | External tools and the documentation |

The REST API itself is at `/api/api/…` (Apache serves the API server under `/api/`), the safe API at `/safe-api/`;
see [PORTS.md](PORTS.md) for all ports and addresses.

**Monitor**: the state of the platform's services, the schedulers and their executions, and the model servers.

![Monitor](doc/screenshots/monitor.png)

**DT Explorer**: sign in with the demo account; open an entity (File › Open entity…), expand it step by step, follow
the executions which produced it and those which used it, and inspect metadata and data.

![DT Explorer](doc/screenshots/dt-explorer.png)

**REST API**: the endpoints of MuPIF DB (OpenAPI). To try those which need an account, run `POST /api/login` with the
demo account, then *Authorize* with the `access_token` it returns.

![REST API documentation](doc/screenshots/rest-api.png)

## Wireguard config

```
git clone git@github.com:mupif/wireguard-generator.git
pip3 install wireguard-generator/requirements.txt
mkdir -p generated/mp-test-peers
python3 wireguard-generator/easier-wg-quick.py -c mp-test.json
```

## Configuration


### Docker-compose

1. adjust `ARG` variables in `Dockerfile` in the services/central/build/args section of yml file for `docker-compose`:

   * `MUPIF_VPN_NAME` is name fo the VPN interface inside the container, and also name of `[vpn-name].conf` Wireguard configuration inside the persistent directory (see below).
   * `MUPIF_BRANCH` defines which MuPIF branch or tag will be pulled for the container (default: `master`). For a
     deployment that a rebuild does not change, give a release tag (such as `v2.4.0`). The versions of mupif's
     dependencies, Pyro5 included, are those of its `requirements.txt` (the versions it is tested with).
   * `MUPIFDB_BRANCH` and `DTEXPLORER_BRANCH` likewise choose the branch or tag of MuPIF DB and DT Explorer
     (default: `master`). The supervisor configuration of MuPIF DB's services does not depend on them:
     `MUPIFDB_SUPERVISOR_CONF` selects `supervisor-mupifdb-<name>.conf` (default and only one: `master`).

2. Adjust services/central/volumes so that `persistent` points to the presistent storage directory.

### Demo account

The REST API of MuPIF DB requires an account. At every start the container makes sure the **demo account** exists
(`mupif-demo-account`, a supervisor program run once): it registers it through the API, makes it an administrator,
writes it to `persistent/api-credentials.json` (`API_CREDENTIALS_FILE` of the scheduler, which waits for it) and
shows it on the landing page. Sign in with it in the browser tools (DT Explorer at `/api/dt_explorer/`, `/api/docs`).

* `MUPIF_DEMO_USER` (default `demo@mupif.org`) and `MUPIF_DEMO_PASSWORD` (default `mupif-demo`): build arguments,
  and environment variables of the container (`docker run -e MUPIF_DEMO_PASSWORD=…` overrides them).

The password is public: the account is a convenience of a throwaway demonstration, not a protection.

### Persistent storage

The `persistent` directory (which can be mounted from anywhere) *must* be writable to everybody (`chmod a+rw persistent`) so that non-root processes inside the container may modify it, and it must contain the following configuration files:

* `[vpn-name].conf`; this file should *not* contain `iptables` (in `PostUp` and similar) since there is no iptables in the container installed;
* `monitor-vpn.conf`, `monitor-mupif.conf` and `[vpn-name]-peers.json` (exact file name is specified in `monitor-vpn.conf`.

In addition, `mongodb` directory and `nameserver.sqlite` storage will be create by services inside the container automatically.

### Nameserver address

The Pyro nameserver (`start-nameserver`) listens on `MUPIF_NS_LISTEN`:`MUPIF_NS_PORT` (build arguments). By default
`MUPIF_NS_LISTEN` is empty and the nameserver listens on all interfaces of the container (`INADDR_ANY`), as before.
In a VPN deployment, set it to the container's VPN address, so that only the VPN reaches the nameserver, and set
`MUPIF_NS_HOST` to the same address (the processes in the container connect to `MUPIF_NS_HOST`, which is
`127.0.0.1` by default and is not listened on then). The VPN must be up for the nameserver to start; supervisor
retries for about 3.5 minutes.

### Pyro TLS (optional)

The VPN admits computers: every user and process of a computer in the VPN can reach the nameserver, register a model
of its own under the name of a real one, or remove entries. With Pyro TLS, every Pyro connection is encrypted and
both sides present a certificate of the platform's own CA; peers without one cannot connect. It is off by default.
All MuPIF processes of the platform, inside the container and on the nodes, must use it, or none. It needs a mupif
with `mupif-cli ns serve` and `mupif-cli tls`; with an older mupif and `MUPIF_SSL_*` set, the nameserver refuses to
start rather than run without TLS. See *Pyro TLS* in the MuPIF documentation (distributed computing).

1. Create the CA, on the administrator's computer (`ca.key` stays there), and a certificate of the container,
   naming its VPN address and `127.0.0.1` (the addresses its servers are reached at):

   ```
   mupif-cli tls ca ~/mupif-ca
   mupif-cli tls issue ~/mupif-ca central --host 10.0.0.1 --host 127.0.0.1
   mkdir tls && cp ~/mupif-ca/ca.crt ~/mupif-ca/central.crt ~/mupif-ca/central.key tls/
   ```

2. Mount `tls` and set the variables in `container.yml` (commented out there):

   ```
         volumes:
         - ./tls:/etc/mupif/tls:ro
         environment:
         - MUPIF_SSL_CERT=/etc/mupif/tls/central.crt
         - MUPIF_SSL_KEY=/etc/mupif/tls/central.key
         - MUPIF_SSL_CA=/etc/mupif/tls/ca.crt
   ```

   The services run as the container's `mupif` user, which must be able to read the key: give it the key's
   ownership (`docker compose -f container.yml exec central id -u mupif` shows its uid; then
   `sudo chown <uid> tls/central.key && chmod 0400 tls/central.key` on the host). Do not put the key into
   `persistent` (made writable to everybody at every start).

3. Each node of the platform (model servers, execution servers, workflows) gets a certificate of its own
   (`mupif-cli tls issue ~/mupif-ca node1 --host <its VPN address>`) and sets the same three variables.

## Testing

* Run `make` to build the container and bring it up in foreground.
* Run `make refresh` to rebuild the container from scratch (such as to pull new version from git)
* Run `make join` to enter the shell of a running container (name of the container must be adjusted)

## Deployment

Symlink `mupif@.service` to `/etc/systemd/system`, run `systemctl daemon-reload` and `systemctl start mupif@your-vpn`. Use `journalctl -u mupif@your-vpn -f` to see the output.
