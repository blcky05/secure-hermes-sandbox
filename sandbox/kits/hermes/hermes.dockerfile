# syntax=docker/dockerfile:1
# Overlay for the hermes mixin: static Hermes config + tools under
# /home/agent (owned by uid 1000), and the image-level environment.
FROM alpine:3 AS build
COPY files/home/ /out/home/agent/
RUN chmod 0755 /out/home/agent/.local/bin/hermes-sync /out/home/agent/.local/bin/hermes-bank-config \
 && chmod 0700 /out/home/agent/.ssh && chmod 0600 /out/home/agent/.ssh/config \
 && chown -R 1000:1000 /out/home/agent \
 && chown 0:0 /out/home

FROM scratch
COPY --from=build /out /
ENV TIRITH_BASH_MODE=enter \
    API_SERVER_ENABLED=true \
    API_SERVER_HOST=0.0.0.0
