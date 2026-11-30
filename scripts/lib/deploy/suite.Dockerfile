FROM ubuntu:26.04@sha256:d66b366dac61b575bee2aef07e9c26e8070096fbe84a3d4d3eb0da069b5d76db

# The deploy lib suite, as the container's root; nobody is the app user. /tmp is 755: the lib refuses a dir others write.
# Built only as engineering-standards/deploy-lib-suite:ci by test.sh --container. decision: deploy-lib-suite-runs-in-a-container
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends git gawk jq procps util-linux; \
    rm -rf /var/lib/apt/lists/*; \
    id nobody; \
    chmod 0755 /tmp
