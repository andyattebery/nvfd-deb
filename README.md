# nvfd-deb

[NVFD](https://github.com/Infinirc/nvfd) runs the fans of NVIDIA GPUs on a temperature curve, on Linux, without X. Its releases
carry no binaries. This repo looks for a new one every day and builds it into `.deb` packages for amd64 and arm64.

It is a build recipe, not a fork: nothing here is a copy of NVFD.

## Install

Download the package for your machine from the [latest release](../../releases/latest), then:

```bash
sudo apt install ./nvfd_amd64.deb
```

That installs `/usr/local/bin/nvfd` and NVFD's own systemd unit. It doesn't start anything. To run GPU 0 on a curve, 30% up to
50 °C and then a straight line to 100% at 75 °C:

```bash
echo '{"50": 30, "75": 100}' | sudo tee /etc/nvfd/curve.json
echo '{"gpu0": {"mode": "curve"}}' | sudo tee /etc/nvfd/config.json
sudo systemctl enable --now nvfd
```

- It needs an NVIDIA driver, R520 or newer. The package doesn't depend on one.
- Upgrading the package restarts NVFD if it's running.
- `sudo apt remove nvfd` stops it, which gives the fans back to the driver. `/etc/nvfd` stays.

NVFD's README covers the rest of its configuration.

## How it keeps up with NVFD

The [workflow](.github/workflows/release.yml) runs every day. When NVFD's newest release is newer than the newest one here, it
builds it, tests it, and publishes it under the same tag. The package's version is that tag without the `v`.

- **If the build or the test fails, nothing is published,** and the next day's run tries again.
- **If NVFD's newest release sorts below the newest one here and was never published here, the run fails,** so that somebody
  looks. That would happen with a 1.2 after a 1.2-beta: apt takes the 1.2 for the older one and wouldn't install it.
- **Nobody reads NVFD's changes before they are published here.** Each release links to them.

## What the test checks

[`test/test.sh`](test/test.sh) installs the package on a machine with systemd and starts the real service, with
[`test/nvml-stub.c`](test/nvml-stub.c) in place of NVIDIA's library. It checks that:
- the fan follows a curve, and a changed curve takes effect by itself;
- a fixed speed set with `nvfd 0 100` holds;
- NVFD hands the fan back to the driver when it is killed, stopped or removed;
- NVFD comes back by itself after a crash, and restarts when the package is upgraded;
- NVFD exits when the driver refuses the fan. Whoever installs the package can only see whether it stays up.

It can't check NVFD against a real driver, because GitHub's machines have no GPU.

## Maintaining it

- **A packaging change for a release that is already out:** raise `PACKAGE_REVISION` in the workflow and push. That publishes
  NVFD's tag again with `+r1` added. It can stay raised, because NVFD's next release sorts higher either way.
- **NVFD starts using another NVML function:** the test fails because `nvfd` can't start. Add the function to
  `test/nvml-stub.c`.
- **NVFD publishes a bad release:** deleting it here isn't enough, because the next run publishes it again. Run
  `gh workflow disable release.yml` first, delete it, and enable the workflow again when NVFD has a newer one.
- **The schedule:** GitHub turns it off in a public repo after 60 days without activity. So after 30 quiet days the workflow
  commits `last-check.txt`, which means you need to pull before you push. If the schedule does get turned off,
  `gh workflow enable release.yml` turns it on.

## Building it yourself

The test replaces `libnvidia-ml.so.1` and NVFD's configuration, so run it on a machine you can throw away. With Docker, from this
directory:

```bash
git clone --branch v1.1-20261205-114756 https://github.com/Infinirc/nvfd.git
docker build --tag nvfd-deb-test --file test/Dockerfile test
docker run --detach --rm --name nvfd-deb-test --privileged --tmpfs /run --tmpfs /run/lock \
  --volume "$PWD:/repo" --workdir /repo nvfd-deb-test
docker exec nvfd-deb-test systemctl is-system-running --wait
docker exec nvfd-deb-test scripts/build-deb.sh nvfd 1.1-20261205-114756 dist
docker exec nvfd-deb-test sh -c 'apt-get update && test/test.sh dist/nvfd_*.deb'
docker stop nvfd-deb-test
```

`test/next-release-test.sh` checks how the workflow decides whether there is something to publish. It needs `dpkg`.

## Licence

MIT, like NVFD. NVFD's licence is in the packages, at `/usr/share/doc/nvfd/copyright`.
