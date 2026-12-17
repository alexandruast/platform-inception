FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update -qq \
&& apt-get install -qq --no-install-recommends curl ca-certificates

ARG FABIO_VERSION=1.8.0

RUN curl -LSsf https://github.com/fabiolb/fabio/releases/download/v${FABIO_VERSION}/fabio-${FABIO_VERSION}-linux_amd64 -o /usr/local/bin/fabio \
&& chmod +x /usr/local/bin/fabio

RUN useradd --no-create-home --no-log-init --system fabio

USER fabio

CMD ["fabio"]
