# An Ubuntu machine with systemd, for running the build and test/test.sh in a container (README.md, "Building it yourself").
FROM ubuntu:24.04
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
        build-essential dbus libjansson-dev libncursesw5-dev systemd systemd-sysv \
    && rm -rf /var/lib/apt/lists/*
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
