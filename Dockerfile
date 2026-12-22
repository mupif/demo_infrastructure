FROM debian:bookworm-20230725
LABEL maintainer="vaclav.smilauer@fsv.cvut.cz"
LABEL version="0.3"
LABEL description="MuPIF infrastructure (VPN, Pyro nameserver, MupifDB, web monitor)"
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get -y install python3-pip wireguard-tools iproute2 iputils-ping git libgeoip-dev mc ripgrep vim-nox supervisor sudo wget cron openssh-server rsyslog xtail apache2 munin-node tmux gnupg curl ca-certificates ccze htop libjson-c-dev libwebsockets-dev cmake build-essential && apt-get clean

RUN apt-get install gnupg curl
RUN curl -fsSL https://www.mongodb.org/static/pgp/server-8.0.asc | gpg -o /usr/share/keyrings/mongodb-server-8.0.gpg --dearmor
RUN echo "deb [ signed-by=/usr/share/keyrings/mongodb-server-8.0.gpg ] http://repo.mongodb.org/apt/debian bookworm/mongodb-org/8.0 main" | sudo tee /etc/apt/sources.list.d/mongodb-org-8.0.list
RUN apt-get update
RUN apt-get install -y mongodb-org

## # MongoDB (upstream repo, not packaged for Debian)
#RUN wget http://security.debian.org/debian-security/pool/updates/main/o/openssl/libssl1.1_1.1.1n-0+deb11u5_amd64.deb && dpkg -i libssl1.1_1.1.1n*.deb && wget -qO - https://www.mongodb.org/static/pgp/server-5.0.asc | sudo apt-key add - && echo "deb http://repo.mongodb.org/apt/debian buster/mongodb-org/5.0 main" | sudo tee /etc/apt/sources.list.d/mongodb-org-5.0.list && apt-get update && apt-get -y install mongodb-org && apt-get clean
## build and install ttyd
RUN cd /tmp && git clone https://github.com/tsl0922/ttyd.git && mkdir ttyd/build && cd ttyd/build && cmake .. && make install
## Node
# RUN wget -O - https://deb.nodesource.com/setup_18.x | sudo -E bash - ; apt install -y nodejs npm
RUN mkdir -p /etc/apt/keyrings; curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | sudo gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg; export NODE_MAJOR=18; echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_$NODE_MAJOR.x nodistro main" | sudo tee /etc/apt/sources.list.d/nodesource.list; apt-get -y install nodejs npm && apt-get clean

# build-time configuration (after the big apt-get download so that it is cached across variants)
# MUPIF_BRANCH: a branch or a tag; for a reproducible deployment give a release tag (such as v2.4.0) instead of master
ARG MUPIF_BRANCH=master
ARG MUPIFDB_BRANCH=master
ARG DTEXPLORER_BRANCH=master
ARG MUPIF_VPN_NAME=mp-test
ARG MUPIF_NS_HOST=127.0.0.1
ARG MUPIF_NS_PORT=10000
# set to :: and [::] for ipv6 VPN
ARG INADDR_ANY=0.0.0.0
ARG INADDR_ANY_WITH_PORT=0.0.0.0
# address the nameserver listens on; empty: INADDR_ANY (see start-nameserver); recommended: the VPN address
ARG MUPIF_NS_LISTEN=
# end build-time configuration

# make sure MUPIF_NS_HOST and MUPIF_NS_PORT were specified (their default is empty)
RUN test -n "$MUPIF_NS_HOST"
RUN test -n "$MUPIF_NS_PORT"
ENV MUPIF_HOME_DIR=/var/lib/mupif
ENV MUPIF_MONITOR_OLD_DIR=${MUPIF_HOME_DIR}/monitor-old
ENV MUPIF_MONITOR_DIR=${MUPIF_HOME_DIR}/monitor
ENV MUPIF_DB_DIR=${MUPIF_HOME_DIR}/mupifDB
ENV MUPIF_GIT_DIR=${MUPIF_HOME_DIR}/mupif-git
ENV MUPIF_DTEXPLORER_DIR=${MUPIF_HOME_DIR}/DTExplorer
ENV MUPIF_NS_DIR=${MUPIF_HOME_DIR}/nameserver
ENV MUPIF_PERSIST_DIR=${MUPIF_HOME_DIR}/persistent
ENV MUPIF_NS_HOST=${MUPIF_NS_HOST}
ENV MUPIF_NS_PORT=${MUPIF_NS_PORT}
ENV MUPIF_NS=${MUPIF_NS_HOST}:${MUPIF_NS_PORT}
ENV INADDR_ANY=${INADDR_ANY}
ENV INADDR_ANY_WITH_PORT=${INADDR_ANY_WITH_PORT}
ENV MUPIF_NS_LISTEN=${MUPIF_NS_LISTEN}
# can be mupif or granta (musicode)
ENV MUPIFDB_REST_SERVER_TYPE=mupif
# new for bookworm, see https://veronneau.org/python-311-pip-and-breaking-system-packages.html for explanation
ENV PIP_BREAK_SYSTEM_PACKAGES=1
##
## mupif
##
RUN useradd --create-home --home-dir ${MUPIF_HOME_DIR} --system mupif && echo "mupif:mupif" | chpasswd
RUN mkdir -p ${MUPIF_HOME_DIR} && chown mupif: -R ${MUPIF_HOME_DIR}
# Pyro5 and mupif's other dependencies come with the versions mupif is tested with, from mupif's requirements.txt
# (installed below, after the monitor's and mupifDB's requirements, so that its pins win)
#
# clone mupif monitor from git (master latest)
RUN git clone --branch master https://github.com/mupif/mupif-openvpn-monitor.git ${MUPIF_MONITOR_OLD_DIR}
RUN pip3 install --upgrade -r ${MUPIF_MONITOR_OLD_DIR}/requirements.txt
RUN git clone --branch master https://github.com/mupif/mupif-monitor.git ${MUPIF_MONITOR_DIR}
#RUN #cd ${MUPIF_MONITOR_DIR}; npm install; MUPIF_API_URL="https://${MUPIF_VPN_NAME}.mupif.org/safe-api" npx quasar build
# && (not ;): a failing install or build stops here, not later at the missing dist/
# the safe API of the server the monitor is opened from (relative: any host name and port)
RUN cd ${MUPIF_MONITOR_DIR} && npm install && MUPIF_API_URL="/safe-api" npx quasar build
#
# clone mupif and mupifDB
RUN git clone --branch ${MUPIF_BRANCH} https://github.com/mupif/mupif.git ${MUPIF_GIT_DIR}
RUN git clone --branch ${MUPIFDB_BRANCH} https://github.com/mupif/MupifDB.git ${MUPIF_DB_DIR}
# DT Explorer (Digital Twin Explorer): the REST API serves its Explorer/ (static files, nothing to build) under
# /dt_explorer/, see DT_EXPLORER_PATH in supervisor-mupifdb-*.conf; through the proxy: /api/dt_explorer/
RUN git clone --branch ${DTEXPLORER_BRANCH} https://github.com/mupif/DTExplorer.git ${MUPIF_DTEXPLORER_DIR}
# mupifDB's dependencies (mupifDB is run from the repo directory, no need to install). They include mupif from
# git master: installed first, so that the mupif of MUPIF_BRANCH below replaces it, not the other way round
RUN pip3 install -r ${MUPIF_DB_DIR}/requirements.txt
# install mupif as editable (so that git pull inside container updates mupif automatically), then its dependencies
RUN pip3 install -e ${MUPIF_GIT_DIR}
RUN pip3 install -r ${MUPIF_GIT_DIR}/requirements.txt
# the services import the checkout of MUPIF_BRANCH, not another mupif
RUN cd / && python3 -c "import mupif, os; f = os.path.realpath(mupif.__file__); assert f.startswith(os.path.realpath('${MUPIF_GIT_DIR}')), f; print('mupif', mupif.__version__, f)"
#
# declare all services run
# they all use 0.0.0.0 for interface IP, thus will bind to all interfaces within the container
COPY supervisor-mupif.conf /etc/supervisor/conf.d/mupif.conf
COPY supervisor-monitor.conf /etc/supervisor/conf.d/monitor.conf
COPY supervisor-schedmon.conf /etc/supervisor/conf.d/schedmon.conf
COPY supervisor-proxy.conf /etc/supervisor/conf.d/proxy.conf
# COPY supervisor-monitor.conf /etc/supervisor/conf.d/monitor.conf
# the services of MuPIF DB: supervisor-mupifdb-<MUPIFDB_SUPERVISOR_CONF>.conf (only "master" exists), chosen
# independently of MUPIFDB_BRANCH, which may be any branch or tag
ARG MUPIFDB_SUPERVISOR_CONF=master
COPY supervisor-mupifdb-${MUPIFDB_SUPERVISOR_CONF}.conf /etc/supervisor/conf.d/mupifdb.conf
# make MUPIF_VPN_NAME available to supervisor
ENV MUPIF_VPN_NAME=$MUPIF_VPN_NAME
# the demo account (see mupif-demo-account); docker run -e MUPIF_DEMO_PASSWORD=… overrides it (declared here, late,
# so that changing it does not rebuild the earlier layers)
ARG MUPIF_DEMO_USER=demo@mupif.org
ARG MUPIF_DEMO_PASSWORD=mupif-demo
ENV MUPIF_DEMO_USER=${MUPIF_DEMO_USER}
ENV MUPIF_DEMO_PASSWORD=${MUPIF_DEMO_PASSWORD}
ENV MUPIF_PERSISTENT=${MUPIF_HOME_DIR}/persistent
# a scheduler pidfile left by the previous run of the container is stale (one scheduler per container): the new
# scheduler would get the same PID in the fresh PID namespace, take it for a running one and exit ("Already running")
CMD ["sh", "-c", "mkdir -p /var/lib/mupif/persistent/logs && chmod -R 777 /var/lib/mupif/persistent && rm -f /var/lib/mupif/mupifDB_scheduler_pidfile && /usr/bin/supervisord"]
# allow to run wireguard config from the unprivileged monitor via sudo
# the file under /etc/sudoers.d must NOT contain ., otherwise is ignored (!!) (https://superuser.com/a/869145/121677)
ADD etc/10-wireguard-show /etc/sudoers.d/
# /usr/share/doc/ content removed from the original image, use local version
# RUN wget https://raw.githubusercontent.com/WireGuard/wireguard-tools/master/contrib/json/wg-json -O wg-json && chmod a+x wg-json && mv wg-json /usr/share/doc/wireguard-tools/examples/json/wg-json
COPY wg-json_DOWNLOADED /usr/share/doc/wireguard-tools/examples/json/wg-json
##
## other
##
# make administration easier
COPY etc/tmux.conf /etc/tmux.conf
COPY etc/munin-node.conf /etc/munin/munin-node.conf
COPY update-mupif /usr/local/bin/update-mupif
COPY start-nameserver /usr/local/bin/start-nameserver
COPY mupif-demo-account /usr/local/bin/mupif-demo-account
##
## fix permissions before serving the files through apache
RUN chown mupif: -R ${MUPIF_MONITOR_DIR}/dist
# the proxy configuration and the landing page last: editing them does not rebuild the layers above
COPY --chown=mupif:mupif apache2.conf ${MUPIF_HOME_DIR}/apache2.conf
COPY --chown=mupif:mupif www ${MUPIF_HOME_DIR}/www
EXPOSE 80
