# An LG TV on a PC, as far as the app needs one: an ARM processor by qemu, the libraries of Debian for it, and stand-ins for
# LG's own. Those are made from what LG publishes as webOS OSE, under the Apache licence. Nothing of LG's NDK is in here.
FROM debian:trixie-slim
RUN dpkg --add-architecture armel && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl g++-arm-linux-gnueabi gcc libc6-dev libweston-14-dev libwayland-bin libwayland-dev libxkbcommon-dev pkg-config \
    python3 qemu-user-static weston weston-dev xkb-data \
    libc6:armel libegl-mesa0:armel libegl1:armel libfontconfig1:armel libgl1-mesa-dri:armel libgles2:armel \
    libglib2.0-0t64:armel libstdc++6:armel libsystemd0:armel libwayland-client0:armel libwayland-cursor0:armel \
    libwayland-egl1:armel libxkbcommon0:armel \
    && mkdir /glib && cd /tmp && apt-get download libgio-2.0-dev:armel && dpkg -x libgio-2.0-dev_*.deb /glib \
    && rm -rf /tmp/*.deb /var/lib/apt/lists/*
RUN mkdir /open && cd /open && while read -r name commit sum; do \
      curl -fsSL "https://codeload.github.com/webosose/$name/tar.gz/$commit" -o code.tar.gz && echo "$sum  code.tar.gz" | sha256sum -c \
      && mkdir "$name" && tar -xzf code.tar.gz -C "$name" --strip-components=1 && rm code.tar.gz || exit 1; done <<END
luna-service2 5bc38aa348b35f5799f1bf9ed7c6cb513bc5f702 01e8f17ab5c1dba45c45f741976c18c76689d1f2525a716d5d14da04eaf6963c
pmloglib 543c9caf6bd4f4e72e25140bb5821e7829c92eb5 7ee7498a97f102d6a13c50e2ce4fb3197e2edb014fb3451d1249b506a31fa6cc
webos-wayland-extensions 4b243378b451bd139466c242ae1e58753fea0fbf f348d91e20d730d888ad1338cc1bf9a963516fa539c9c9a7451bf8af4fbc70ab
END
# For films that are really played, see webos_on_pc.sh.
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libmpv2:armel \
    && rm -rf /var/lib/apt/lists/*
COPY . /code
RUN bash /code/build.sh
