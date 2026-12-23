# What the app for Android is built with. Google's own tools come from Google, and whoever builds this image accepts its
# licence for them: https://developer.android.com/studio/terms
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl git openjdk-21-jdk-headless unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*
ENV ANDROID_HOME=/opt/android-sdk
WORKDIR $ANDROID_HOME
# The versions Flutter asks for. The last one only takes the names of functions out of the libraries.
RUN fetch() { \
      curl -fsSL --retry 3 -o /tmp/part.zip "https://dl.google.com/android/repository/$1" \
        && echo "$2  /tmp/part.zip" | sha256sum -c - \
        && unzip -q /tmp/part.zip -d /tmp/part && mkdir -p "$(dirname "$3")" && mv /tmp/part/* "$3" \
        && rm -r /tmp/part /tmp/part.zip; \
    } \
    && fetch platform-36_r02.zip 37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e platforms/android-36 \
    && fetch build-tools_r36_linux.zip 5d9ac77fb6ff43d9da518a337b4fcf8f9097113df531d99ccefe80ef7ce8250b build-tools/36.0.0 \
    && fetch android-ndk-r28c-linux.zip dfb20d396df28ca02a8c708314b814a4d961dc9074f9a161932746f815aa552f ndk/28.2.13676358 \
    && mkdir licenses
