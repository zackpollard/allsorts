# Samsung's build tools. The SDK installer needs Ubuntu 20.04, but the packager
# it installs needs a newer glibc, so it is installed in one image and used in another.
FROM mcr.microsoft.com/dotnet/sdk:6.0-focal AS sdk
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    python3 libpython3.8 curl unzip zip xz-utils file pciutils libncurses5 libglib2.0-0 dbus-x11 \
    gnome-keyring libsecret-tools && rm -rf /var/lib/apt/lists/*
# Whoever runs tool/setup.sh, so that what is built belongs to them.
ARG BUILDER_ID=1000
RUN groupadd --gid $BUILDER_ID builder && useradd --create-home --uid $BUILDER_ID --gid $BUILDER_ID builder
USER builder
ENV TIZEN_SDK=/home/builder/tizen-sdk
RUN curl -fsSL --retry 3 -o /tmp/tizen-sdk.bin \
      https://download.tizen.org/sdk/Installer/tizen-sdk_10.0/web-cli_Tizen_SDK_10.0_ubuntu-64.bin \
    && echo "65d2a569cbf0351dca4b94254f2c642d49195ac4964e08a76b4eaabc9ce4bed0  /tmp/tizen-sdk.bin" | sha256sum -c - \
    && chmod 700 /tmp/tizen-sdk.bin \
    && /tmp/tizen-sdk.bin --accept-license "$TIZEN_SDK" \
    && rm /tmp/tizen-sdk.bin
RUN "$TIZEN_SDK/package-manager/package-manager-cli.bin" install --accept-license \
      NativeToolchain-Gcc-9.2 IOT-Headed-6.0-NativeAppDevelopment-CLI

FROM mcr.microsoft.com/dotnet/sdk:6.0-jammy
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    python3 git curl unzip zip xz-utils file make clang cmake ninja-build pkg-config binutils \
    libncurses5 libglib2.0-0 dbus-x11 gnome-keyring libsecret-tools && rm -rf /var/lib/apt/lists/*
ARG BUILDER_ID=1000
RUN groupadd --gid $BUILDER_ID builder && useradd --create-home --uid $BUILDER_ID --gid $BUILDER_ID builder
COPY --from=sdk --chown=builder:builder /home/builder/tizen-sdk /home/builder/tizen-sdk
COPY --from=sdk --chown=builder:builder /home/builder/.package-manager* /home/builder/
USER builder
ENV HOME=/home/builder TIZEN_SDK=/home/builder/tizen-sdk
WORKDIR /work
